#!/usr/bin/env bash
# Screensaver like Omarchy's: the distro name in block letters (Delta Corps
# Priest 1, the font of Omarchy's own logo), run through random effects by
# Terminal Text Effects (`tte`, pipx-installed) on black, on every monitor.
# Any key, click, scroll or mouse movement closes it on all of them.
#   screensaver.sh            run it in this terminal (normally started by
#                             lock.sh --screensaver, one per monitor)
#   screensaver.sh --logo     only create the logo if there is none
#   screensaver.sh --reset    write the default logo (set-screensaver-text.sh)
# The lock screen (lock-screen.qml) shows the same logo above the password.
# tte is pipx-installed into ~/.local/bin - which the swayidle context's PATH
# (the compositor's login-time snapshot) does NOT include.
export PATH="$HOME/.local/bin:$PATH"
LOGO="$HOME/.config/screensaver/logo.txt"
write_logo() {
  mkdir -p "$(dirname "$LOGO")"
  cat > "$LOGO" <<'LOGO_EOF'
   ▄████████    ▄████████ ████████▄   ▄██████▄     ▄████████    ▄████████
  ███    ███   ███    ███ ███   ▀███ ███    ███   ███    ███   ███    ███
  ███    █▀    ███    █▀  ███    ███ ███    ███   ███    ███   ███    ███
 ▄███▄▄▄      ▄███▄▄▄     ███    ███ ███    ███  ▄███▄▄▄▄██▀   ███    ███
▀▀███▀▀▀     ▀▀███▀▀▀     ███    ███ ███    ███ ▀▀███▀▀▀▀▀   ▀███████████
  ███          ███    █▄  ███    ███ ███    ███ ▀███████████   ███    ███
  ███          ███    ███ ███   ▄███ ███    ███   ███    ███   ███    ███
  ███          ██████████ ████████▀   ▀██████▀    ███    ███   ███    █▀
                                                  ███    ███
LOGO_EOF
}
case "${1:-}" in
  --reset) write_logo; exit ;;
  --logo)  [ -s "$LOGO" ] || write_logo; exit ;;
esac
[ -s "$LOGO" ] || write_logo

# Mouse movement: turn on the terminal's any-motion mouse reporting (1003,
# SGR encoding 1006), so kitty writes an escape sequence to stdin whenever
# the pointer moves over the fullscreen window - and the keypress `read`
# below catches it like a key. This is what works on Wayland (sway/niri),
# where xdotool can't see the pointer. Reporting is switched off again on
# exit. The xdotool poll stays as a fallback for X11 terminals.
if [ -t 0 ] && [ -t 1 ]; then
  printf '\033[?1003h\033[?1006h'
  trap 'printf "\033[?1003l\033[?1006l"' EXIT
fi
# The xdotool poll is X11-only: under Wayland it reads XWayland's idea of the
# pointer, which only updates over X11 windows and can jump on its own.
if [ -n "${WAYLAND_DISPLAY:-}" ]; then
  mouse_pos() { :; }
else
  mouse_pos() { xdotool getmouselocation --shell 2>/dev/null | awk -F= '/^X=/{x=$2} /^Y=/{y=$2} END{print x, y}'; }
fi
LAST_POS="$(mouse_pos)"

# Opening (and going fullscreen) under a still pointer makes the terminal
# report a motion event - "\e[<35;col;rowM" - with no real movement, which
# closed the screensaver ~2 s after Mod+Escape. So motion reports only dismiss
# it once SETTLE_MS have passed AND the pointer cell differs from the last one
# seen; keys, clicks and scrolling dismiss immediately.
SETTLE_MS=1500
START_MS=$(( $(date +%s%N) / 1000000 ))
LAST_CELL=""
dismisses() {  # $1 = the bytes just read from stdin
  if [[ $1 =~ ^$'\e'\[\<([0-9]+)\;([0-9]+)\;([0-9]+)[Mm] ]]; then
    local b=${BASH_REMATCH[1]} cell="${BASH_REMATCH[2]};${BASH_REMATCH[3]}"
    if (( (b & 32) && (b & 3) == 3 )); then   # motion, no button held
      local now=$(( $(date +%s%N) / 1000000 ))
      if (( now - START_MS < SETTLE_MS )) || [ -z "$LAST_CELL" ] || [ "$cell" = "$LAST_CELL" ]; then
        LAST_CELL=$cell
        return 1
      fi
    fi
  fi
  return 0
}

# Closing one closes the screensaver on every monitor.
leave() {
  kill "$TTE_PID" 2>/dev/null
  pkill -f '[-]-(app-id|class)[= ]Screensaver' 2>/dev/null
  exit 0
}

# Omarchy's settings: black background, whole-screen canvas with the logo in
# the middle, 120 fps, every effect but dev_worm.
printf '\033]11;rgb:00/00/00\007\033[?25l'
while true; do
  # In the background, so input closes it at once instead of after the effect.
  tte --input-file "$LOGO" --frame-rate 120 \
    --canvas-width 0 --canvas-height 0 --reuse-canvas \
    --anchor-canvas c --anchor-text c \
    --random-effect --exclude-effects dev_worm \
    --no-eol --no-restore-cursor &
  TTE_PID=$!

  while kill -0 "$TTE_PID" 2>/dev/null; do
    if read -t 0.2 -n 1 -s KEY; then
      REST=""
      # An escape sequence (mouse report, arrow key...) arrives all at once.
      [ "$KEY" = $'\e' ] && read -t 0.05 -s REST
      if dismisses "$KEY$REST"; then leave; fi
    fi
    CUR_POS="$(mouse_pos)"
    if [ -n "$CUR_POS" ] && [ "$CUR_POS" != "$LAST_POS" ]; then leave; fi
  done
done
