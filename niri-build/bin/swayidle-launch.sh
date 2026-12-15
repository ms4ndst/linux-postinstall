#!/usr/bin/env bash
# Idle management for the Niri rice via swayidle (it speaks the wayland idle
# protocol niri implements). Timings:
#   - screensaver after SS_MIN minutes idle (lock.sh --screensaver); it is not
#     a lock - any input dismisses it back to the desktop
#   - lock after LOCK_SECS seconds idle (lock.sh --idle), a separate timer also
#     counted from when you went idle, so dismissing the screensaver before
#     then (activity) cancels the pending lock (Omarchy's model)
#   - power the displays off after OFF_MIN minutes idle (default: 30min after
#     the screensaver); power back on when activity resumes
#   - before sleep: lock first so resume lands on the lock screen
# Each is a single integer of minutes in ~/.config/rice/ (0 = never):
#   screensaver-timeout  SS_MIN   default 20
#   lock-timeout         LOCK     minutes, or "+<N>s" = N seconds after the
#                                 screensaver starts. Default "+60s"; never
#                                 when SS_MIN is 0 (the old "0 = never
#                                 auto-lock"), which also applies to "+<N>s"
#   display-off-timeout  OFF_MIN  default SS_MIN + 30 (50 when SS_MIN is 0)
# Change them from the App Menu ("Set Screensaver/Lock/Display Off Timeout",
# all set-screensaver-timeout.sh), which rewrites the file and re-runs this
# script to apply the new timeout immediately.
# niri does not re-run startup spawns on reload, but this is also callable
# directly, so single-instance it first.
# The idle context inherits niri's login-time PATH, which may not include
# ~/.local/bin - the tools the lock/screensaver chain needs live there, so
# re-add it before exec.
export PATH="$HOME/.local/bin:$PATH"
set -u

# --- read the configurable screensaver timeout (minutes) ---
CONF="${XDG_CONFIG_HOME:-$HOME/.config}/rice/screensaver-timeout"
SS_MIN=20
if [ -r "$CONF" ]; then
  v=$(tr -dc '0-9' < "$CONF" | head -c 4)
  [ -n "$v" ] && SS_MIN=$((10#$v))
fi

# --- idle lock timeout (minutes of idle; 0 = never) ---
LOCK_CONF="${XDG_CONFIG_HOME:-$HOME/.config}/rice/lock-timeout"
lock_rel=60   # seconds after the screensaver when there is no file
lock_abs=""
if [ -r "$LOCK_CONF" ]; then
  raw=$(head -c 16 "$LOCK_CONF" | tr -dc '0-9+s')
  v=$(printf '%s' "$raw" | tr -dc '0-9' | head -c 5)
  if [ -n "$v" ]; then
    case "$raw" in
      +*s) lock_rel=$((10#$v)) ;;
      *)   lock_abs=$((10#$v * 60)) ;;
    esac
  fi
fi
if [ -n "$lock_abs" ]; then LOCK_SECS=$lock_abs
elif [ "$SS_MIN" -gt 0 ]; then LOCK_SECS=$((SS_MIN * 60 + lock_rel))
else LOCK_SECS=0; fi

# --- display power-off timeout (minutes of idle; 0 = never) ---
# ~/.config/rice/display-off-timeout, set from the App Menu ("Set Display Off
# Timeout" = set-screensaver-timeout.sh --display). No file = 30 min after the
# screensaver (50 min when the screensaver is off).
OFF_CONF="${XDG_CONFIG_HOME:-$HOME/.config}/rice/display-off-timeout"
if [ "$SS_MIN" -gt 0 ]; then OFF_MIN=$((SS_MIN + 30)); else OFF_MIN=50; fi
if [ -r "$OFF_CONF" ]; then
  v=$(tr -dc '0-9' < "$OFF_CONF" | head -c 4)
  [ -n "$v" ] && OFF_MIN=$((10#$v))
fi

# --- keyboard backlight idle timeout (seconds; 0 = never) ---
# Set from the App Menu ("Keyboard Backlight Timeout") via
# set-kbd-backlight-timeout.sh. No file = leave the firmware default alone.
# Firmware timer (Dell stop_timeout, made group-writable by the rice's udev
# rule) is preferred: set it directly. Otherwise swayidle dims the backlight to
# 0 after the timeout and restores the saved level on the next input.
KBD_CONF="${XDG_CONFIG_HOME:-$HOME/.config}/rice/kbd-backlight-timeout"
KBD_SECS=""
if [ -r "$KBD_CONF" ]; then
  v=$(tr -dc '0-9' < "$KBD_CONF" | head -c 6)
  [ -n "$v" ] && KBD_SECS=$((10#$v))
fi
KBD_SW=0
if [ -n "$KBD_SECS" ]; then
  kbd_hw=0
  for d in /sys/class/leds/*kbd_backlight*; do
    [ -w "$d/stop_timeout" ] || continue
    # The firmware takes a value <= 63 plus a unit (s/m/h).
    if   [ "$KBD_SECS" -eq 0 ];  then t=0
    elif [ "$KBD_SECS" -le 63 ]; then t="${KBD_SECS}s"
    elif [ "$KBD_SECS" -le 3780 ]; then t="$(( (KBD_SECS + 30) / 60 ))m"
    else t="$(( (KBD_SECS + 1800) / 3600 ))h"; fi
    printf '%s\n' "$t" > "$d/stop_timeout" 2>/dev/null && kbd_hw=1
  done
  if [ "$kbd_hw" -eq 0 ] && [ "$KBD_SECS" -gt 0 ] && command -v brightnessctl >/dev/null 2>&1 \
     && compgen -G '/sys/class/leds/*kbd_backlight*' >/dev/null; then
    KBD_SW=1
  fi
fi
# A backlight effect that owns the LED (kbd-backlight-fx.sh: breathing, caffeine
# pulse, or a kernel trigger) would be clobbered by the dim/restore above - and
# writing 0 drops a kernel trigger - so skip the fallback while one is active.
KBD_FX=off
KBD_FX_CONF="${XDG_CONFIG_HOME:-$HOME/.config}/rice/kbd-backlight-fx"
[ -r "$KBD_FX_CONF" ] && KBD_FX=$(tr -dc 'a-z' < "$KBD_FX_CONF" | head -c 16)
case "${KBD_FX:-off}" in off|notify) ;; *) KBD_SW=0 ;; esac
# (Re-)apply the saved backlight effect - this script is the login/reload hook.
if [ -x "$HOME/.local/bin/kbd-backlight-fx.sh" ]; then
  "$HOME/.local/bin/kbd-backlight-fx.sh" --apply >/dev/null 2>&1 &
fi

pkill -x swayidle 2>/dev/null
# Caffeine on (caffeine-toggle.sh's live systemd-inhibit PID): leave swayidle
# stopped. This script re-runs on every compositor reload (theme/cursor switch,
# Mod+Shift+c) and from the timeout settings, which used to silently undo
# Caffeine. Toggling Caffeine off re-runs this script with the PID file gone.
__caf="${XDG_RUNTIME_DIR:-/tmp}/caffeine.pid"
if [ -f "$__caf" ] && kill -0 "$(cat "$__caf" 2>/dev/null)" 2>/dev/null; then
  exit 0
fi
for _ in 1 2 3 4 5; do pgrep -x swayidle >/dev/null 2>&1 || break; sleep 0.1; done

# -w makes swayidle wait for EVERY command, and its event loop is stuck while
# it waits. before-sleep relies on that (lock.sh returns once swaylock -f has
# locked); the screensaver and the idle lock are backgrounded (&) so a running
# screensaver or a slow lock never blocks the other timers.
# A timeout of 0 drops that entry; lock-before-sleep always stays.
args=( -w )
if [ "$SS_MIN" -gt 0 ]; then
  args+=( timeout "$((SS_MIN * 60))" "$HOME/.local/bin/lock.sh --screensaver &" )
fi
if [ "$LOCK_SECS" -gt 0 ]; then
  args+=( timeout "$LOCK_SECS" "$HOME/.local/bin/lock.sh --idle &" )
fi
if [ "$OFF_MIN" -gt 0 ]; then
  args+=( timeout "$((OFF_MIN * 60))" 'niri msg action power-off-monitors' \
            resume 'niri msg action power-on-monitors' )
fi
if [ "$KBD_SW" -eq 1 ]; then
  args+=( timeout "$KBD_SECS" "brightnessctl -q -d '*kbd_backlight*' -s set 0" \
          resume "brightnessctl -q -d '*kbd_backlight*' -r" )
fi
args+=( before-sleep "$HOME/.local/bin/lock.sh --now" )

exec swayidle "${args[@]}"
