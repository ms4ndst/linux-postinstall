#!/usr/bin/env bash
# Niri rice lock screen: Catppuccin Mocha scheme (~/.config/swaylock/config,
# seeded from github.com/catppuccin/swaylock) over a blurred live screenshot,
# with a random fortune quote baked in below the indicator - and, when the
# binary is swaylock-effects, a live clock at center. swaylock works under niri.
# Ways in:
#   lock.sh                Mod+Alt+L, App Menu, power menu: close the screensaver
#                          if it is up, lock NOW, then turn the displays off -
#                          any input wakes them straight into the password
#                          prompt (Omarchy's model).
#   lock.sh --now          swayidle's before-sleep: lock NOW, displays untouched.
#                          swaylock -f returns only once the session is locked,
#                          so swayidle -w holds suspend until it really is.
#   lock.sh --idle         swayidle's lock timeout: close the screensaver, lock.
#   lock.sh --screensaver  swayidle's screensaver timeout: start the block-art
#                          screensaver unless already locked or already up. It
#                          is NOT a lock: dismissing it (any input) before the
#                          lock timeout simply returns to the desktop, and the
#                          idle lock timer restarts with the activity.
# Nothing can draw on top of a real lock, so the screensaver only ever runs
# BEFORE it, never behind it. Any other argument (e.g. the old
# --with-screensaver) locks immediately.
RUN="${XDG_RUNTIME_DIR:-/tmp}"
LOCKCFG="$HOME/.config/swaylock/config"
locked() { pgrep -x swaylock >/dev/null 2>&1; }
SAVER='kitty --class Screensaver'

if [ "${1:-}" = "--screensaver" ]; then
  locked && exit 0
  pgrep -f "$SAVER" >/dev/null 2>&1 && exit 0
  exec $SAVER -e "$HOME/.local/bin/screensaver.sh"
fi

locked && exit 0
# Close the screensaver first, so the blurred background below is the desktop.
if pkill -f "$SAVER" 2>/dev/null; then
  for _ in 1 2 3 4 5 6 7 8; do pgrep -f "$SAVER" >/dev/null 2>&1 || break; sleep 0.1; done
fi

# A random short geek quote under the ring, composited into the lock background
# itself (fortune -s: short one-liner fortunes only, folded by caption:).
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
  [ -n "$name" ] || continue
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
done < <(niri msg --json outputs 2>/dev/null | \
         jq -r 'to_entries[] | .value | select(.logical) |
                "\(.name) \(.logical.width) \(.logical.height)"')


# Serialize the actual locking: a concurrent call (the idle deadline racing
# before-sleep or the keybind) waits here, then finds swaylock running.
exec 9>"$RUN/lock.sh.lock"
# A timeout must still lock (fail secure), never give up unlocked.
flock -w 30 9 || :
locked && exit 0

# swaylock-effects (the fork with the live --clock) takes priority when the
# binary supports it; plain swaylock uses the same backgrounds, just without
# the clock.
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

# Explicit lock: displays off once the lock is up. niri powers them back on
# by itself at the first key press or mouse movement.
if [ -z "${1:-}" ] && locked; then
  niri msg action power-off-monitors >/dev/null 2>&1
fi
