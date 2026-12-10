#!/usr/bin/env bash
# Keyboard-backlight effects. The mode is saved in ~/.config/rice/kbd-backlight-fx
# and re-applied at login by swayidle-launch.sh (--apply). Reachable from the
# App Menu ("Keyboard Backlight Effect").
#   kbd-backlight-fx.sh            # rofi picker
#   kbd-backlight-fx.sh <mode>     # set directly: off notify breathe caffeine
#                                  #               micmute capslock disk
#   kbd-backlight-fx.sh --apply    # re-apply the saved mode (no relaunches)
# Modes:
#   notify    3 quick blinks per normal/critical notification - a dunst drop-in
#             (~/.config/dunst/dunstrc.d/) runs kbd-backlight-flash.sh
#   breathe   steps up and down through the backlight levels (software loop)
#   caffeine  heartbeat pulse while Caffeine is on (software loop)
#   micmute / capslock / disk
#             kernel LED triggers: the backlight follows mic mute, Caps Lock or
#             disk I/O. They take over the LED, so the idle timeout's swayidle
#             fallback is skipped while one is active.
# The trigger file is root-only; a udev rule (installed by the rice installer,
# or once from here via pkexec) gives the 'video' group write access.
set -u
export PATH="$HOME/.local/bin:$PATH"

CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rice"
CONF="$CONF_DIR/kbd-backlight-fx"
LEVEL_FILE="${XDG_CACHE_HOME:-$HOME/.cache}/rice/kbd-backlight-level"
RUN_DIR="${XDG_RUNTIME_DIR:-/tmp}"
PIDFILE="$RUN_DIR/kbd-backlight-fx.pid"
DUNST_DROPIN="${XDG_CONFIG_HOME:-$HOME/.config}/dunst/dunstrc.d/90-kbd-backlight-flash.conf"
ROFI_THEME="$HOME/.config/rofi/current.rasi"
UDEV_RULE=/etc/udev/rules.d/90-rice-kbd-backlight.rules

note() { notify-send -h string:x-dunst-stack-tag:kbd-backlight "Keyboard backlight" "$1" 2>/dev/null || true; }

LED=""
for d in /sys/class/leds/*kbd_backlight*; do
  [ -e "$d/brightness" ] && { LED="$d"; break; }
done
if [ -z "$LED" ]; then
  [ "${1:-}" = "--apply" ] || note "No keyboard backlight found on this machine"
  exit 0
fi
DEV=$(basename "$LED")
MAX=$(cat "$LED/max_brightness" 2>/dev/null || echo 1)
[ "$MAX" -ge 1 ] 2>/dev/null || MAX=1

setlvl() { brightnessctl -q -d "$DEV" set "$1" >/dev/null 2>&1; }

saved_level() {
  local v=""
  [ -r "$LEVEL_FILE" ] && v=$(tr -dc '0-9' < "$LEVEL_FILE" | head -c 6)
  if [ -n "$v" ] && [ "$v" -gt 0 ] && [ "$v" -le "$MAX" ]; then echo "$v"; else echo "$MAX"; fi
}
save_level() {  # remember the user's level before an effect takes the LED
  local cur
  cur=$(cat "$LED/brightness" 2>/dev/null || echo 0)
  if [ "$cur" -gt 0 ] 2>/dev/null; then
    mkdir -p "$(dirname "$LEVEL_FILE")"
    printf '%s\n' "$cur" > "$LEVEL_FILE"
  fi
}

# ---- internal: the software effect loops --------------------------------------
if [ "${1:-}" = "--loop" ]; then
  mode="${2:-breathe}"
  trap 'setlvl "$(saved_level)"; exit 0' TERM INT
  # Level ramp 0..MAX in at most 6 steps, then back down.
  steps=$(( MAX < 6 ? MAX : 6 ))
  up=(); for ((i = 0; i <= steps; i++)); do up+=( $(( MAX * i / steps )) ); done
  ramp=( "${up[@]}" ); for ((i = steps - 1; i >= 1; i--)); do ramp+=( "${up[$i]}" ); done
  restored=1
  while :; do
    case "$mode" in
      breathe)
        for l in "${ramp[@]}"; do setlvl "$l"; sleep 0.35; done
        ;;
      caffeine)
        cpid="$RUN_DIR/caffeine.pid"
        if [ -f "$cpid" ] && kill -0 "$(cat "$cpid" 2>/dev/null)" 2>/dev/null; then
          restored=0
          setlvl "$MAX"; sleep 0.15; setlvl 0; sleep 0.15
          setlvl "$MAX"; sleep 0.15; setlvl 0; sleep 1.4
        else
          [ "$restored" -eq 0 ] && { setlvl "$(saved_level)"; restored=1; }
          sleep 2
        fi
        ;;
      *) exit 0 ;;
    esac
  done
fi

# ---- apply a mode ---------------------------------------------------------------
trigger_now() { sed -n 's/.*\[\([^]]*\)\].*/\1/p' "$LED/trigger" 2>/dev/null; }

ensure_trigger_access() {
  [ -w "$LED/trigger" ] && return 0
  if ! grep -qs trigger "$UDEV_RULE" && command -v pkexec >/dev/null 2>&1; then
    pkexec /bin/sh -c "
      printf '%s\n' '# Let the video group set keyboard-backlight triggers and the firmware timeout (rice).' \
        'ACTION==\"add\", SUBSYSTEM==\"leds\", KERNEL==\"*kbd_backlight\", RUN+=\"/bin/sh -c '\''chgrp video /sys%p/trigger /sys%p/stop_timeout 2>/dev/null; chmod g+w /sys%p/trigger /sys%p/stop_timeout 2>/dev/null; true'\''\"' \
        > '$UDEV_RULE' &&
      udevadm control --reload &&
      udevadm trigger --action=add --subsystem-match=leds &&
      udevadm settle --timeout=5" 2>/dev/null || true
  fi
  [ -w "$LED/trigger" ]
}

apply() {
  local mode="$1" had_loop=0 lpid
  # 1. stop any running loop (its TERM trap restores the saved level). Bash
  # runs that trap only after the loop's current `sleep` ends, so WAIT for it
  # to exit - reading the LED before then (save_level below) would store a
  # mid-ramp brightness as the user's level. The level file already holds
  # the real level while a loop runs, so it isn't re-saved afterwards.
  if [ -f "$PIDFILE" ]; then
    lpid=$(cat "$PIDFILE" 2>/dev/null)
    if [ -n "$lpid" ] && kill "$lpid" 2>/dev/null; then
      had_loop=1
      for _ in $(seq 1 60); do kill -0 "$lpid" 2>/dev/null || break; sleep 0.05; done
    fi
    rm -f "$PIDFILE"
  fi
  # 2. release a kernel trigger we may have set
  local t; t=$(trigger_now)
  if [ -n "$t" ] && [ "$t" != "none" ] && [ -w "$LED/trigger" ]; then
    printf 'none\n' > "$LED/trigger" 2>/dev/null
    setlvl "$(saved_level)"
  fi
  # 3. notification flash drop-in
  if [ "$mode" = "notify" ]; then
    mkdir -p "$(dirname "$DUNST_DROPIN")"
    cat > "$DUNST_DROPIN" <<EOF
# Written by kbd-backlight-fx.sh ("Flash on notifications"). Remove via the
# App Menu > Keyboard Backlight Effect > Normal.
[kbd_flash_normal]
    msg_urgency = normal
    script = $HOME/.local/bin/kbd-backlight-flash.sh

[kbd_flash_critical]
    msg_urgency = critical
    script = $HOME/.local/bin/kbd-backlight-flash.sh
EOF
    dunstctl reload >/dev/null 2>&1 || true
  elif [ -e "$DUNST_DROPIN" ]; then
    rm -f "$DUNST_DROPIN"
    dunstctl reload >/dev/null 2>&1 || true
  fi
  # 4. start the mode
  case "$mode" in
    breathe|caffeine)
      [ "$had_loop" = 1 ] || save_level
      setsid "$0" --loop "$mode" >/dev/null 2>&1 < /dev/null &
      echo $! > "$PIDFILE"
      ;;
    micmute|capslock|disk)
      local trig
      case "$mode" in
        micmute)  trig=audio-micmute ;;
        capslock) trig=kbd-capslock ;;
        disk)     trig=disk-activity ;;
      esac
      if ! ensure_trigger_access; then
        return 2
      fi
      if ! grep -qw -- "$trig" "$LED/trigger"; then
        return 3
      fi
      [ "$had_loop" = 1 ] || save_level
      printf '%s\n' "$trig" > "$LED/trigger" 2>/dev/null || return 2
      ;;
  esac
  return 0
}

if [ "${1:-}" = "--apply" ]; then
  mode=off
  [ -r "$CONF" ] && mode=$(tr -dc 'a-z' < "$CONF" | head -c 16)
  apply "${mode:-off}"
  exit 0
fi

label() {
  case "$1" in
    off) echo "Normal (no effect)" ;;      notify)   echo "Flash on notifications" ;;
    breathe) echo "Breathing" ;;           caffeine) echo "Pulse while Caffeine is on" ;;
    micmute) echo "Mic-mute indicator" ;;  capslock) echo "Caps Lock indicator" ;;
    disk) echo "Disk activity" ;;          *) echo "$1" ;;
  esac
}

cur=off
[ -r "$CONF" ] && cur=$(tr -dc 'a-z' < "$CONF" | head -c 16)
[ -n "$cur" ] || cur=off

if [ "$#" -ge 1 ]; then
  mode="$1"
else
  OPTS=$'  Normal (no effect)\n  Flash on notifications\n  Breathing\n  Pulse while Caffeine is on\n  Mic-mute indicator\n  Caps Lock indicator\n  Disk activity'
  CHOSEN=$(printf '%s' "$OPTS" | rofi -dmenu -i -p "Keyboard backlight" \
            -mesg "Currently: $(label "$cur")" -theme "$ROFI_THEME")
  [ -z "$CHOSEN" ] && exit 0
  case "$CHOSEN" in
    *Normal*)   mode=off ;;      *Flash*)    mode=notify ;;
    *Breathing*) mode=breathe ;; *Caffeine*) mode=caffeine ;;
    *Mic-mute*) mode=micmute ;;  *Caps*)     mode=capslock ;;
    *Disk*)     mode=disk ;;     *) exit 0 ;;
  esac
fi
case "$mode" in
  off|notify|breathe|caffeine|micmute|capslock|disk) ;;
  *) echo "usage: $(basename "$0") [off|notify|breathe|caffeine|micmute|capslock|disk|--apply]" >&2; exit 1 ;;
esac

case "$mode" in
  micmute|capslock|disk)
    if ! ensure_trigger_access; then
      note "No permission to change the backlight trigger (log out and back in once, then try again)"
      exit 1
    fi
    ;;
esac

mkdir -p "$CONF_DIR"
printf '%s\n' "$mode" > "$CONF"

# swayidle-launch.sh re-runs `--apply` and skips the idle-timeout fallback while
# an effect owns the LED, so go through it rather than applying here.
if [ -x "$HOME/.local/bin/swayidle-launch.sh" ]; then
  "$HOME/.local/bin/swayidle-launch.sh" >/dev/null 2>&1 &
  disown 2>/dev/null || true
  sleep 0.5
else
  apply "$mode"
fi

case "$mode" in
  micmute|capslock|disk)
    t=$(trigger_now)
    if [ "$t" = "none" ] || [ -z "$t" ]; then
      printf 'off\n' > "$CONF"
      note "This laptop's backlight doesn't support \"$(label "$mode")\""
      exit 1
    fi
    ;;
esac
note "Effect: $(label "$mode")"
