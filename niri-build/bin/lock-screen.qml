// Lock screen in the style of Omarchy's (shell/plugins/lock/LockView.qml in
// github.com/basecamp/omarchy, MIT): blurred wallpaper and one rectangular
// password field in the middle - plus the screensaver's logo above the field.
// No clock. Run by lock.sh with Quickshell; never start it by hand without
// lock.sh, which also replaces it with swaylock should it ever crash (the
// compositor keeps the session locked in between).
//
// Settings come in by environment, all set by lock.sh:
//   RICE_LOCK_READY / RICE_LOCK_DONE  files created once locked / unlocked
//   RICE_LOCK_LOGO                    block-art logo (█ ▀ ▄ ▌ ▐)
//   RICE_LOCK_WALLPAPERS              "output<TAB>path" lines ("*" = any output)
//   RICE_LOCK_BASE/TEXT/ACCENT/ERROR  colours, #rrggbb
//   RICE_LOCK_PAM                     PAM service
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Pam

ShellRoot {
  id: root
  settings.watchFiles: false

  function env(name, fallback) { return Quickshell.env(name) || fallback }
  readonly property color base: env("RICE_LOCK_BASE", "#1e1e2e")
  readonly property color text: env("RICE_LOCK_TEXT", "#cdd6f4")
  readonly property color accent: env("RICE_LOCK_ACCENT", "#cba6f7")
  readonly property color error: env("RICE_LOCK_ERROR", "#f38ba8")
  readonly property string fontFamily: "JetBrainsMono Nerd Font"

  property string password: ""
  property string pending: ""
  property string failure: ""
  property bool checking: false
  signal shake()

  function wallpaperFor(output) {
    var any = ""
    var lines = env("RICE_LOCK_WALLPAPERS", "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var tab = lines[i].indexOf("\t")
      if (tab < 0) continue
      var path = lines[i].slice(tab + 1)
      if (lines[i].slice(0, tab) === output) return path
      if (any === "" || lines[i].slice(0, tab) === "*") any = path
    }
    return any
  }

  // --- password check ---------------------------------------------------------
  function submit() {
    if (checking || password.length === 0) return
    pending = password
    password = ""
    failure = ""
    checking = true
    if (!pam.start()) failed("Could not check the password")
  }
  function failed(message) {
    if (!checking) return
    checking = false
    pending = ""
    failure = message
    shake()
  }
  PamContext {
    id: pam
    config: root.env("RICE_LOCK_PAM", "swaylock")
    onPamMessage: if (responseRequired) respond(root.pending)
    onError: root.failed("Could not check the password")
    onCompleted: function(result) {
      if (result === PamResult.Success) {
        root.pending = ""
        lock.locked = false
        doneProcess.running = true
      } else {
        root.failed(result === PamResult.MaxTries ? "Too many attempts" : "Wrong password")
      }
    }
  }

  // --- tell lock.sh where we are ------------------------------------------------
  Process { id: readyProcess; command: ["touch", root.env("RICE_LOCK_READY", "/dev/null")] }
  Process {
    id: doneProcess
    command: ["touch", root.env("RICE_LOCK_DONE", "/dev/null")]
    onExited: Qt.quit()
  }

  FileView { id: logoFile; path: root.env("RICE_LOCK_LOGO", ""); blockLoading: true }
  readonly property var logoLines: {
    var lines = (logoFile.text() || "").replace(/\s+$/, "").split("\n")
    return lines.length === 1 && lines[0] === "" ? [] : lines
  }
  readonly property int logoColumns: logoLines.reduce(function(m, l) { return Math.max(m, l.length) }, 0)

  WlSessionLock {
    id: lock
    locked: true
    onSecureStateChanged: if (secure) readyProcess.running = true

    WlSessionLockSurface {
      id: surface
      color: root.base

      Image {
        id: wallpaper
        anchors.fill: parent
        source: {
          var p = root.wallpaperFor(surface.screen ? surface.screen.name : "")
          return p === "" ? "" : "file://" + p.split("/").map(encodeURIComponent).join("/")
        }
        sourceSize.width: 1920
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        visible: false
      }
      MultiEffect {
        anchors.fill: wallpaper
        source: wallpaper
        visible: wallpaper.status === Image.Ready
        autoPaddingEnabled: false
        blurEnabled: true
        blur: 1.0
        blurMax: 64
        blurMultiplier: 2
      }
      // Keeps the logo readable on any wallpaper.
      Rectangle { anchors.fill: parent; color: root.base; opacity: 0.45 }

      MouseArea { anchors.fill: parent; onClicked: input.forceActiveFocus() }

      // The logo as rectangles, so the blocks join without font gaps.
      Canvas {
        id: logo
        readonly property real cell: root.logoColumns > 0
          ? Math.max(2, Math.floor(Math.min(parent.width * 0.5 / root.logoColumns, parent.height * 0.22 / Math.max(1, root.logoLines.length * 2))))
          : 0
        width: root.logoColumns * cell
        height: root.logoLines.length * cell * 2
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: field.top
        anchors.bottomMargin: 64
        onCellChanged: requestPaint()
        onPaint: {
          var c = getContext("2d")
          c.reset()
          c.fillStyle = root.text
          for (var y = 0; y < root.logoLines.length; y++) {
            var line = root.logoLines[y]
            for (var x = 0; x < line.length; x++) {
              var top = line[x] === "█" || line[x] === "▀", low = line[x] === "█" || line[x] === "▄"
              if (top) c.fillRect(x * cell, y * cell * 2, cell, cell)
              if (low) c.fillRect(x * cell, y * cell * 2 + cell, cell, cell)
              if (line[x] === "▌") c.fillRect(x * cell, y * cell * 2, cell / 2, cell * 2)
              if (line[x] === "▐") c.fillRect(x * cell + cell / 2, y * cell * 2, cell / 2, cell * 2)
            }
          }
        }
      }

      Rectangle {
        id: field
        width: 381
        height: 67
        anchors.centerIn: parent
        color: Qt.rgba(root.base.r, root.base.g, root.base.b, 0.8)
        border.width: 3
        border.color: root.failure !== "" ? root.error : root.accent
        transform: Translate {
          id: shift
          SequentialAnimation on x {
            id: shakeAnimation
            running: false
            NumberAnimation { to: -14; duration: 45; easing.type: Easing.OutQuad }
            NumberAnimation { to: 12; duration: 65; easing.type: Easing.InOutSine }
            NumberAnimation { to: -8; duration: 55; easing.type: Easing.InOutSine }
            NumberAnimation { to: 4; duration: 45; easing.type: Easing.InOutSine }
            NumberAnimation { to: 0; duration: 40; easing.type: Easing.OutQuad }
          }
        }
        Connections {
          target: root
          function onShake() { shakeAnimation.restart() }
          function onPasswordChanged() { if (input.text !== root.password) input.text = root.password }
          function onCheckingChanged() { if (!root.checking) Qt.callLater(input.forceActiveFocus) }
        }

        TextInput {
          id: input
          anchors.fill: parent
          anchors.leftMargin: 21
          anchors.rightMargin: 21
          verticalAlignment: TextInput.AlignVCenter
          horizontalAlignment: TextInput.AlignHCenter
          clip: true
          focus: true
          readOnly: root.checking
          echoMode: TextInput.Password
          passwordCharacter: "\u25CF"
          passwordMaskDelay: 0
          color: root.text
          selectionColor: "transparent"
          selectedTextColor: root.text
          font.family: root.fontFamily
          // Shrink the dots so a long password still shows every key press.
          font.pixelSize: text.length > 18 ? Math.max(6, Math.floor(21 * 18 / text.length)) : 21
          font.letterSpacing: 3
          cursorDelegate: Rectangle {
            width: 2
            color: root.text
            visible: input.activeFocus && input.text.length > 0
          }
          onTextChanged: {
            root.password = text
            if (text.length > 0) root.failure = ""
          }
          onAccepted: root.submit()
          Keys.onPressed: function(event) {
            // A held key (a slow display wake delays its release) must not
            // type; only deleting repeats.
            if (event.isAutoRepeat && event.key !== Qt.Key_Backspace && event.key !== Qt.Key_Delete) {
              event.accepted = true
            } else if (event.key === Qt.Key_Escape
                       || (event.key === Qt.Key_U && event.modifiers & Qt.ControlModifier)) {
              root.password = ""
              event.accepted = true
            }
          }
          Component.onCompleted: forceActiveFocus()
          Window.onActiveChanged: if (Window.active) forceActiveFocus()
        }
        Text {
          anchors.centerIn: parent
          visible: input.text.length === 0
          text: root.checking ? "Checking…" : (root.failure !== "" ? root.failure : "Enter Password")
          color: root.failure !== "" ? root.error : root.text
          opacity: root.failure !== "" || root.checking ? 1 : 0.66
          font.family: root.fontFamily
          font.pixelSize: 18
          font.italic: root.failure !== ""
        }
      }
    }
  }
}
