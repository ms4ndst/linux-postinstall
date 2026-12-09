#!/usr/bin/env bash
# Blink the keyboard backlight 3 times, then put it back where it was. Run by
# dunst for each normal/critical notification when the "Flash on notifications"
# effect is on (kbd-backlight-fx.sh writes the dunst drop-in that calls this).
# dunst passes appname/summary/body/icon/urgency as arguments; they're unused.
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/kbd-backlight-flash.lock"
flock -n 9 || exit 0   # a burst of notifications gives one flash, not a pile-up

LED=""
for d in /sys/class/leds/*kbd_backlight*; do
  [ -e "$d/brightness" ] && { LED="$d"; break; }
done
[ -n "$LED" ] || exit 0
DEV=$(basename "$LED")
MAX=$(cat "$LED/max_brightness" 2>/dev/null || echo 1)
CUR=$(cat "$LED/brightness" 2>/dev/null || echo 0)

setlvl() { brightnessctl -q -d "$DEV" set "$1" >/dev/null 2>&1; }

for _ in 1 2 3; do
  setlvl 0;      sleep 0.12
  setlvl "$MAX"; sleep 0.12
done
setlvl "$CUR"
