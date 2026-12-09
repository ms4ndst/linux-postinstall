#!/usr/bin/env bash
# Set the keyboard-backlight idle timeout. Writes the chosen number of seconds
# to ~/.config/rice/kbd-backlight-timeout (0 = never turn off) and re-runs
# swayidle-launch.sh, which applies it immediately - no re-login needed.
# Reachable from the App Menu ("Keyboard Backlight Timeout").
#   set-kbd-backlight-timeout.sh            # rofi picker
#   set-kbd-backlight-timeout.sh <seconds>  # set directly, no prompt (0 = never)
#
# How it is applied (see swayidle-launch.sh):
#   - laptops whose driver exposes a firmware timeout (Dell: stop_timeout on
#     /sys/class/leds/*::kbd_backlight) get that firmware timer set directly;
#     it is root-owned, so a udev rule (installed by the rice installer, or
#     once from here via pkexec) gives the 'video' group write access.
#   - everything else: swayidle turns the backlight off after the timeout and
#     restores the previous level on the next key press / mouse move.
set -u
export PATH="$HOME/.local/bin:$PATH"

CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rice"
CONF="$CONF_DIR/kbd-backlight-timeout"
ROFI_THEME="$HOME/.config/rofi/current.rasi"
UDEV_RULE=/etc/udev/rules.d/90-rice-kbd-backlight.rules

note() { notify-send -h string:x-dunst-stack-tag:kbd-backlight "Keyboard backlight" "$1" 2>/dev/null || true; }

LED=""
for d in /sys/class/leds/*kbd_backlight*; do
  [ -e "$d/brightness" ] && { LED="$d"; break; }
done
if [ -z "$LED" ]; then
  note "No keyboard backlight found on this machine"
  exit 1
fi

fmt() {  # seconds -> "30 s" / "5 min" / "1 h"
  local s=$1
  if [ "$s" -eq 0 ]; then echo "never"
  elif [ $((s % 3600)) -eq 0 ]; then echo "$((s / 3600)) h"
  elif [ $((s % 60)) -eq 0 ]; then echo "$((s / 60)) min"
  else echo "${s} s"; fi
}

cur="firmware default"
if [ -r "$CONF" ]; then
  v=$(tr -dc '0-9' < "$CONF" | head -c 6)
  [ -n "$v" ] && cur=$(fmt "$((10#$v))")
fi

sanitize() { printf '%s' "$1" | tr -dc '0-9' | head -c 6; }

if [ "$#" -ge 1 ]; then
  secs=$(sanitize "$1")
  [ -z "$secs" ] && { echo "usage: $(basename "$0") <seconds>  (0 = never)" >&2; exit 1; }
  secs=$((10#$secs))
else
  OPTS=$'  10 seconds\n  30 seconds\n  1 minute\n  2 minutes\n  5 minutes\n  10 minutes\n  15 minutes\n  30 minutes\n  Never (always on)\n  Custom…'
  CHOSEN=$(printf '%s' "$OPTS" | rofi -dmenu -i -p "Keyboard backlight off after" \
            -mesg "Idle time before the keyboard backlight turns off. Currently: ${cur}." \
            -theme "$ROFI_THEME")
  [ -z "$CHOSEN" ] && exit 0
  case "$CHOSEN" in
    *"Never"*)   secs=0 ;;
    *"Custom"*)
      raw=$(printf '' | rofi -dmenu -p "Seconds (0 = never)" -theme "$ROFI_THEME")
      raw=$(sanitize "$raw")
      [ -z "$raw" ] && exit 0
      secs=$((10#$raw))
      ;;
    *"second"*) raw=$(sanitize "$CHOSEN"); secs=$((10#$raw)) ;;
    *"minute"*) raw=$(sanitize "$CHOSEN"); secs=$((10#$raw * 60)) ;;
    *) exit 0 ;;
  esac
fi

mkdir -p "$CONF_DIR"
printf '%s\n' "$secs" > "$CONF"

# Firmware timer present but root-owned (machine installed before the udev
# rule existed): install the rule once via polkit so the setting can reach it.
# Without it a firmware timer shorter than the chosen value would still win.
if [ -e "$LED/stop_timeout" ] && [ ! -w "$LED/stop_timeout" ] \
   && [ ! -e "$UDEV_RULE" ] && command -v pkexec >/dev/null 2>&1; then
  pkexec /bin/sh -c "
    printf '%s\n' '# Let the video group set keyboard-backlight triggers and the firmware timeout (rice).' \
      'ACTION==\"add\", SUBSYSTEM==\"leds\", KERNEL==\"*kbd_backlight\", RUN+=\"/bin/sh -c '\''chgrp video /sys%p/trigger /sys%p/stop_timeout 2>/dev/null; chmod g+w /sys%p/trigger /sys%p/stop_timeout 2>/dev/null; true'\''\"' \
      > '$UDEV_RULE' &&
    udevadm control --reload &&
    udevadm trigger --action=add --subsystem-match=leds &&
    udevadm settle --timeout=5" 2>/dev/null || true
fi

# Re-arm swayidle: it re-reads the file and applies the timeout.
if [ -x "$HOME/.local/bin/swayidle-launch.sh" ]; then
  "$HOME/.local/bin/swayidle-launch.sh" >/dev/null 2>&1 &
  disown 2>/dev/null || true
fi

if [ "$secs" -eq 0 ]; then
  note "Stays on while the session is active"
else
  note "Turns off after $(fmt "$secs") idle"
fi
if [ -e "$LED/stop_timeout" ] && [ ! -w "$LED/stop_timeout" ] \
   && ! id -nG | tr ' ' '\n' | grep -qx video; then
  note "Log out and back in once so the 'video' group can set the firmware timer"
fi
