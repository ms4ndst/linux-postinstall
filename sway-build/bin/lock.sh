#!/usr/bin/env bash
# Sway rice lock screen, modelled on Omarchy's: blurred wallpaper, the
# screensaver's logo and a password field (lock-screen.qml, run by Quickshell).
# After 10 s without input (seconds in ~/.config/rice/lock-saver-timeout, 0 = no)
# the lock screen itself plays the screensaver; any input brings the password
# field back. The displays go off at the display-off timeout. Without Quickshell - or should it ever fail - swaylock takes over: Catppuccin Mocha
# scheme (~/.config/swaylock/config) over a blurred screenshot with a fortune.
# Ways in:
#   lock.sh                Mod+l, App Menu, power menu: close the screensaver
#                          if it is up and lock NOW.
#   lock.sh --now          swayidle's before-sleep: the same. Returns only once
#                          the session really is locked, so swayidle -w holds
#                          suspend until then.
#   lock.sh --idle         swayidle's lock timeout: the same.
#   lock.sh --screensaver  Mod+Escape, App Menu and swayidle's screensaver
#                          timeout: start the screensaver on every monitor,
#                          unless already locked or already up. It is NOT a
#                          lock: dismissing it (any input) before the lock
#                          timeout simply returns to the desktop, and the idle
#                          lock timer restarts with the activity.
# No other window can be drawn over a real lock, so locking closes this
# screensaver and the lock screen carries on with its own. Any other argument locks immediately.
RUN="${XDG_RUNTIME_DIR:-/tmp}"
LOCKCFG="$HOME/.config/swaylock/config"
QML="$HOME/.local/bin/lock-screen.qml"
READY="$RUN/rice-lock.ready" DONE="$RUN/rice-lock.done" PIDFILE="$RUN/rice-lock.pid"
qs_locked() {  # our Quickshell lock is up and has confirmed the lock
  local p; p="$(cat "$PIDFILE" 2>/dev/null)"
  [ -n "$p" ] && [ -e "$READY" ] && grep -qz 'lock-screen\.qml' "/proc/$p/cmdline" 2>/dev/null
}
locked() { qs_locked || pgrep -x swaylock >/dev/null 2>&1; }
SAVER='[-]-(app-id|class)[= ]Screensaver'   # kitty turns --class into --app-id; [-]: not itself

if [ "${1:-}" = "--screensaver" ]; then
  locked && exit 0
  pgrep -f "$SAVER" >/dev/null 2>&1 && exit 0
  opts=(--class Screensaver -o font_size=18 -o background_opacity=1
        -o background=#000000 -o window_padding_width=0 -o cursor_trail=0)
  started=0
  # One full-screen overlay per monitor (above the bar, no window rules needed).
  if command -v kitten >/dev/null 2>&1 && kitten panel --help 2>/dev/null | grep -q -- '--focus-policy'; then
    while read -r out; do
      [ -n "$out" ] || continue
      kitten panel --edge=center --layer=overlay --focus-policy=exclusive \
        --output-name="$out" "${opts[@]}" "$HOME/.local/bin/screensaver.sh" >/dev/null 2>&1 &
      started=1
    done < <(swaymsg -t get_outputs 2>/dev/null | jq -r '.[] | select(.active) | .name')
  fi
  # Older kitty: a full-screen window on the focused monitor.
  [ "$started" = 1 ] || exec kitty "${opts[@]}" -e "$HOME/.local/bin/screensaver.sh"
  exit 0
fi

locked && exit 0
# One lock at a time: a concurrent call (the idle deadline racing before-sleep
# or the keybind) waits here, then finds the session locked.
exec 9>"$RUN/lock.sh.lock"
# A timeout must still lock (fail secure), never give up unlocked.
flock -w 30 9 || :
locked && exit 0

close_saver() {
  if pkill -f "$SAVER" 2>/dev/null; then
    for _ in 1 2 3 4 5 6 7 8; do pgrep -f "$SAVER" >/dev/null 2>&1 || break; sleep 0.1; done
  fi
}

# --- Quickshell lock -----------------------------------------------------------
colour() {  # colour NAME FALLBACK: from the active desktop theme
  local c; c="$(sed -n "s/^ *$1: *\(#[0-9a-fA-F]\{6\}\).*/\1/p" "$HOME/.config/rofi/current.rasi" 2>/dev/null | head -1)"
  printf '%s' "${c:-$2}"
}
wallpapers() {  # "output<TAB>image" lines of the running swaybg
  local pid out='*' a prev=''
  for pid in $(pgrep -x swaybg); do
    while IFS= read -r -d '' a; do
      case "$prev" in
        -o|--output) out="$a" ;;
        -i|--image)  printf '%s\t%s\n' "$out" "$a" ;;
      esac
      prev="$a"
    done < "/proc/$pid/cmdline"
  done
}
rice_number() {  # rice_number FILE DEFAULT: a setting from ~/.config/rice
  local v; v="$(cat "${XDG_CONFIG_HOME:-$HOME/.config}/rice/$1" 2>/dev/null | tr -dc '0-9' | head -c 5)"
  if [ -n "$v" ]; then echo $((10#$v)); else echo "$2"; fi
}
# The lock screen's screensaver: needs tte (run by the Python it is installed
# in); none when the screensaver is switched off (screensaver-timeout 0).
SAVER_PY="" SAVER_NOW=""
ss_min="$(rice_number screensaver-timeout 20)"
SAVER_AFTER="$(rice_number lock-saver-timeout 10)"
tte="$(PATH="$HOME/.local/bin:/usr/local/bin:$PATH" command -v tte)"
if [ -n "$tte" ] && [ "$ss_min" -gt 0 ] && [ "$SAVER_AFTER" -gt 0 ] && [ -f "$HOME/.local/bin/lock-saver.py" ]; then
  SAVER_PY="$(sed -n '1s/^#! *\([^ ]*python[^ ]*\).*/\1/p' "$tte" 2>/dev/null)"
fi
[ -x "$SAVER_PY" ] || SAVER_PY=""
[ "${1:-}" = "--idle" ] && pgrep -f "$SAVER" >/dev/null 2>&1 && SAVER_NOW=1
# Displays off: the display-off timeout (same default as swayidle-launch.sh),
# or 5 s when there is no screensaver to look at.
OFF_AFTER=5
if [ -n "$SAVER_PY" ]; then OFF_AFTER=$(( $(rice_number display-off-timeout $((ss_min + 30))) * 60 )); fi

quickshell_lock() {
  local qs pam=swaylock
  qs="$(command -v quickshell || command -v qs)" || return 1
  [ -f "$QML" ] || return 1
  # Never lock with a PAM service that doesn't exist: no password would work.
  [ -f /etc/pam.d/swaylock ] || pam=login
  "$HOME/.local/bin/screensaver.sh" --logo
  rm -f "$READY" "$DONE" "$PIDFILE"
  (
    export RICE_LOCK_READY="$READY" RICE_LOCK_DONE="$DONE" RICE_LOCK_PAM="$pam"
    export RICE_LOCK_LOGO="$HOME/.config/screensaver/logo.txt"
    RICE_LOCK_WALLPAPERS="$(wallpapers)"; RICE_LOCK_BASE="$(colour base '#1e1e2e')"
    RICE_LOCK_TEXT="$(colour text '#cdd6f4')"; RICE_LOCK_ACCENT="$(colour accent '#cba6f7')"
    export RICE_LOCK_WALLPAPERS RICE_LOCK_BASE RICE_LOCK_TEXT RICE_LOCK_ACCENT
    export RICE_LOCK_SAVER="$SAVER_PY" RICE_LOCK_SAVER_AFTER="$SAVER_AFTER"
    export RICE_LOCK_SAVER_NOW="$SAVER_NOW" RICE_LOCK_OFF_AFTER="$OFF_AFTER"
    env -u LD_LIBRARY_PATH QT_QPA_PLATFORM=wayland "$qs" -p "$QML" &
    qpid=$!
    echo "$qpid" > "$PIDFILE"
    wait "$qpid"
    # Gone without an unlock (crash, kill): the compositor keeps the session
    # locked but shows no prompt. Give the user swaylock to get back in.
    if [ -e "$READY" ] && [ ! -e "$DONE" ]; then
      swaylock -f -c 1e1e2e -C "$LOCKCFG" || swaylock -f -c 1e1e2e
    fi
    rm -f "$READY" "$DONE" "$PIDFILE"
  ) </dev/null >"$RUN/rice-lock.log" 2>&1 9>&- &
  # Locked within 4 s, or hand over to swaylock (logind waits ~5 s for sleep).
  for _ in $(seq 40); do
    qs_locked && return 0
    sleep 0.1
    kill -0 $! 2>/dev/null || return 1
  done
  kill "$(cat "$PIDFILE" 2>/dev/null)" 2>/dev/null
  return 1
}
# Displays off after OFF_AFTER seconds without input (0 = never), back on at the next input, for as long
# as the session is locked: a second, short-lived swayidle (sway has no
# wake-on-input of its own after a power-off).
blank_while_locked() {
  [ "$OFF_AFTER" -gt 0 ] && command -v swayidle >/dev/null 2>&1 || return 0
  (
    swayidle timeout "$OFF_AFTER" 'swaymsg "output * power off"' \
             resume 'swaymsg "output * power on"' &
    si=$!
    while locked; do sleep 1; done
    kill "$si" 2>/dev/null
    swaymsg "output * power on"
  ) </dev/null >/dev/null 2>&1 9>&- &
}

if quickshell_lock; then
  blank_while_locked
  close_saver   # after the lock, so the desktop never shows in between
  exit 0
fi

# --- swaylock fallback ----------------------------------------------------------
OFF_AFTER=5
# Close the screensaver first, so the blurred background below is the desktop.
close_saver

# NOTE: do NOT blank the displays with an explicit sway power-off:
# `swaymsg "output * power off"` has NO wake-on-input (only swayidle's
# resume hook re-powers displays, and it only fires for swayidle's own
# 50-min display timeout) - locking would leave a black screen with no
# way back in. swayidle's 50-min timeout (with its resume hook) handles
# display power-off; swaylock itself covers the visual lock.

# A random short geek quote under the ring. The i3 rice showed these via
# i3lock-color's --greeter flag; the sway engine has no greeter text option
# at all, so the quote is composited into the lock background itself
# (fortune -s: short one-liner fortunes only, folded by caption:).
FORTUNE=""
if command -v fortune >/dev/null 2>&1; then
  FORTUNE="$(fortune -s 2>/dev/null | tr '\t\n' '  ' | tr -s ' ' \
             | sed 's/ *$//' | cut -c1-140)"
fi

# Build the per-output lock backgrounds: a live screenshot of each output,
# blurred + darkened (the fast downscale/upscale blur), with the quote
# centered below the indicator/clock block.
LOCKDIR="$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/lock.XXXXXX")"
trap 'rm -rf "$LOCKDIR"' EXIT
FONT="$(fc-match -f '%{file}' 'JetBrainsMono Nerd Font' 2>/dev/null || true)"
IMAGES=()
while read -r name w h; do
  img="$LOCKDIR/$name.png"
  if ! env -u LD_LIBRARY_PATH grim -o "$name" "$img" 2>/dev/null; then
    continue
  fi
  if [ -n "$FORTUNE" ]; then
    magick "$img" \
      \( -clone 0 -resize 6% -resize 1700% -fill '#1e1e2e' -colorize 60 \) \
      -delete 0 \
      \( -size "$((w * 7 / 12))x" -background none -font "$FONT" \
         -pointsize "$((h / 32))" -fill '#a6adc8' caption:"$FORTUNE" \) \
      -gravity center -geometry "+0+$((h / 5))" -composite \
      "$img" 2>/dev/null && IMAGES+=(-i "$name:$img")
  else
    magick "$img" -resize 6% -resize 1700% \
      -fill '#1e1e2e' -colorize 60 "$img" 2>/dev/null \
      && IMAGES+=(-i "$name:$img")
  fi
done < <(swaymsg -t get_outputs 2>/dev/null | \
         jq -r '.[] | select(.active) | "\(.name) \(.current_mode.width) \(.current_mode.height)"')

# swaylock-effects (the fork with the live --clock) takes priority when the
# binary supports it; plain swaylock uses the same backgrounds, just without
# the clock. NOTE: this fork (jirutka v1.7.0.0) has no --time-color/
# --date-color - the clock renders in the config's text-color (Catppuccin
# cdd6f4) instead of the preview's lavender.
if swaylock --help 2>&1 | grep -q -- "--effect-blur"; then
  swaylock -f -C "$LOCKCFG" "${IMAGES[@]}" \
    --indicator-idle-visible \
    --clock \
    --timestr '%H:%M:%S' \
    --datestr '%a, %d/%m/%Y' 9>&- \
    || swaylock -f -C "$LOCKCFG" 9>&- || swaylock -f 9>&-
elif command -v swaylock >/dev/null 2>&1; then
  if [ "${#IMAGES[@]}" -gt 0 ]; then
    swaylock -f -C "$LOCKCFG" "${IMAGES[@]}" 9>&- || swaylock -f -C "$LOCKCFG" 9>&- || swaylock -f 9>&-
  else
    # no fortune-possible backgrounds (grim/magick failed): flat Mocha lock
    swaylock -f -C "$LOCKCFG" 9>&- || swaylock -f 9>&-
  fi
else
  echo "lock.sh: swaylock is not installed" >&2
  exit 1
fi

locked && blank_while_locked
exit 0
