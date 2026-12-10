#!/usr/bin/env bash
# Niri rice lock screen: Catppuccin Mocha scheme (~/.config/swaylock/config,
# seeded from github.com/catppuccin/swaylock) over a blurred live screenshot,
# with a random fortune quote baked in below the indicator - and, when the
# binary is swaylock-effects, a live clock at center. swaylock works under niri.
# Two ways in:
#   lock.sh         lock NOW (Mod+Alt+L, App Menu, power menu, swayidle's
#                   before-sleep). swaylock -f returns only once the session
#                   is locked, so swayidle -w holds suspend until it really is.
#   lock.sh --idle  swayidle's idle timeout: show the block-art screensaver as
#                   a pre-lock stage, then lock when it is dismissed or after
#                   IDLE_GRACE seconds, whichever comes first.
# The screensaver is an ordinary window - compositor keybinds still work under
# it and nothing can draw on top of a real lock - so it must never stand in
# for the lock itself. Any other argument (e.g. the old --with-screensaver)
# locks immediately.
RUN="${XDG_RUNTIME_DIR:-/tmp}"
STAMP="$RUN/lock.sh.locked"   # when the last lock started (ns since epoch)
IDLE_GRACE=60
LOCKCFG="$HOME/.config/swaylock/config"
locked() { pgrep -x swaylock >/dev/null 2>&1; }
locked && exit 0
START="$(date +%s%N)"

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

# --idle: the screensaver first. The backgrounds above were captured before it
# opened (the blurred desktop, not the screensaver), so the lock below starts
# the moment it ends.
if [ "${1:-}" = "--idle" ]; then
  kitty --class Screensaver -e ~/.local/bin/screensaver.sh &
  ss=$!
  for _ in $(seq $((IDLE_GRACE * 4))); do
    kill -0 "$ss" 2>/dev/null || break
    # Locked by another path meanwhile (before-sleep, the keybind) - and maybe
    # already unlocked again: this idle cycle is over, don't lock twice.
    if locked || [ "$(cat "$STAMP" 2>/dev/null || echo 0)" -gt "$START" ]; then
      kill "$ss" 2>/dev/null
      exit 0
    fi
    sleep 0.25
  done
  kill "$ss" 2>/dev/null
fi

# Serialize the actual locking: a concurrent call (the idle deadline racing
# before-sleep or the keybind) waits here, then finds swaylock running.
exec 9>"$RUN/lock.sh.lock"
# A timeout must still lock (fail secure), never give up unlocked.
flock -w 30 9 || :
locked && exit 0
date +%s%N > "$STAMP"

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
