#!/usr/bin/env bash
# Set the idle timeouts, then re-run swayidle-launch.sh so the change applies
# immediately - no re-login needed. Three settings, each a number of minutes of
# idle time in ~/.config/rice/ (0 = never):
#   screensaver-timeout  start the screensaver          (App Menu: "Set Screensaver Timeout")
#   lock-timeout         lock the screen                (App Menu: "Set Lock Timeout")
#   display-off-timeout  power the displays off         (App Menu: "Set Display Off Timeout")
# All three count from the moment you went idle. Any input before the lock
# timeout (e.g. dismissing the screensaver) cancels the pending lock.
# Defaults with no file: lock 1 min after the screensaver (never when the
# screensaver is off), displays off 30 min after it.
#   set-screensaver-timeout.sh                      # rofi picker
#   set-screensaver-timeout.sh <minutes>            # set directly (0 = never)
#   set-screensaver-timeout.sh --lock [<minutes>|+<N>s]
#                                   # lock timeout; +<N>s = N seconds after the
#                                   # screensaver starts (default +60s)
#   set-screensaver-timeout.sh --display            # rofi picker, display off
#   set-screensaver-timeout.sh --display <minutes>  # set directly (0 = never)
set -u
export PATH="$HOME/.local/bin:$PATH"

CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rice"
ROFI_THEME="$HOME/.config/rofi/current.rasi"
sanitize() { printf '%s' "$1" | tr -dc '0-9' | head -c 4; }
readmins() {  # readmins FILE DEFAULT
  local v=""
  [ -r "$1" ] && v=$(tr -dc '0-9' < "$1" | head -c 4)
  if [ -n "$v" ]; then echo $((10#$v)); else echo "$2"; fi
}

SS_CUR=$(readmins "$CONF_DIR/screensaver-timeout" 20)
if [ "${1:-}" = "--lock" ]; then
  shift
  MODE=lock
  CONF="$CONF_DIR/lock-timeout"
  raw=""; [ -r "$CONF" ] && raw=$(head -c 16 "$CONF" | tr -dc '0-9+s')
  case "$raw" in
    "")   cur_txt="60 s after the screensaver (default)" ;;
    +*s)  cur_txt="$(printf '%s' "$raw" | tr -dc '0-9') s after the screensaver" ;;
    0)    cur_txt="never" ;;
    *)    cur_txt="$(printf '%s' "$raw" | tr -dc '0-9') min idle" ;;
  esac
  PROMPT="Lock after"
  MESG="When the screen locks. Input before then (e.g. dismissing the screensaver) cancels it. Currently: ${cur_txt}. The screensaver starts after ${SS_CUR} min idle."
  OPTS=$'  10 seconds after the screensaver\n  30 seconds after the screensaver\n  1 minute after the screensaver\n  5 minutes after the screensaver\n  10 minutes idle\n  20 minutes idle\n  30 minutes idle\n  1 hour idle\n  Never (no idle lock)\n  Custom…'
elif [ "${1:-}" = "--display" ]; then
  shift
  MODE=display
  CONF="$CONF_DIR/display-off-timeout"
  if [ "$SS_CUR" -gt 0 ]; then def=$((SS_CUR + 30)); else def=50; fi
  cur=$(readmins "$CONF" "$def")
  PROMPT="Displays off after"
  MESG="Idle time before the displays power off (any input wakes them). Currently: ${cur} min (0 = never). The screensaver starts after ${SS_CUR} min."
  OPTS=$'  1 minute\n  5 minutes\n  10 minutes\n  20 minutes\n  30 minutes\n  45 minutes\n  1 hour\n  2 hours\n  Never (keep displays on)\n  Custom…'
else
  MODE=screensaver
  CONF="$CONF_DIR/screensaver-timeout"
  cur=$SS_CUR
  PROMPT="Screensaver after"
  MESG="Idle time before the screensaver starts (not a lock - the lock has its own timeout). Currently: ${cur} min (0 = never)."
  OPTS=$'  1 minute\n  2 minutes\n  5 minutes\n  10 minutes\n  15 minutes\n  20 minutes\n  30 minutes\n  45 minutes\n  1 hour\n  Never (disable)\n  Custom…'
fi

REL=""   # lock only: seconds after the screensaver ("+<N>s" in the file)
if [ "$#" -ge 1 ]; then
  # Non-interactive: minutes (or, for --lock, +<N>s) given as an argument.
  mins=$(sanitize "$1")
  [ -z "$mins" ] && { echo "usage: $(basename "$0") [--lock|--display] <minutes>  (0 = never; --lock also takes +<N>s)" >&2; exit 1; }
  mins=$((10#$mins))
  if [ "$MODE" = lock ]; then case "$1" in +*s) REL=$mins ;; esac; fi
elif [ "$MODE" = lock ]; then
  CHOSEN=$(printf '%b' "$OPTS" | rofi -dmenu -i -p "$PROMPT" -mesg "$MESG" -theme "$ROFI_THEME")
  [ -z "$CHOSEN" ] && exit 0
  case "$CHOSEN" in
    *"Never"*)                  mins=0 ;;
    *"10 seconds after"*)       REL=10 ;;
    *"30 seconds after"*)       REL=30 ;;
    *"1 minute after"*)         REL=60 ;;
    *"5 minutes after"*)        REL=300 ;;
    *"1 hour"*)                 mins=60 ;;
    *"Custom"*)
      raw=$(printf '' | rofi -dmenu -p "Seconds after the screensaver" -theme "$ROFI_THEME")
      raw=$(sanitize "$raw")
      [ -z "$raw" ] && exit 0
      REL=$((10#$raw))
      ;;
    *) raw=$(sanitize "$CHOSEN"); mins=$((10#$raw)) ;;
  esac
  [ -n "$REL" ] && mins=1   # not "never", for the notification below
else
  CHOSEN=$(printf '%b' "$OPTS" | rofi -dmenu -i -p "$PROMPT" -mesg "$MESG" -theme "$ROFI_THEME")
  [ -z "$CHOSEN" ] && exit 0
  case "$CHOSEN" in
    *"Never"*)   mins=0 ;;
    *"1 hour"*)  mins=60 ;;
    *"2 hours"*) mins=120 ;;
    *"Custom"*)
      raw=$(printf '' | rofi -dmenu -p "Minutes (0 = never)" -theme "$ROFI_THEME")
      raw=$(sanitize "$raw")
      [ -z "$raw" ] && exit 0
      mins=$((10#$raw))
      ;;
    *) raw=$(sanitize "$CHOSEN"); mins=$((10#$raw)) ;;
  esac
fi

mkdir -p "$CONF_DIR"
if [ -n "$REL" ]; then printf '+%ss\n' "$REL" > "$CONF"
else printf '%s\n' "$mins" > "$CONF"; fi

# Re-arm swayidle so the new timeout takes effect now (it re-reads the files).
if [ -x "$HOME/.local/bin/swayidle-launch.sh" ]; then
  "$HOME/.local/bin/swayidle-launch.sh" >/dev/null 2>&1 &
  disown 2>/dev/null || true
fi

if [ "$MODE" = lock ]; then
  if [ -n "$REL" ]; then
    if [ "$SS_CUR" -gt 0 ]; then msg="Locks ${REL} s after the screensaver starts"
    else msg="Screensaver is off, so there is no idle lock (set a screensaver timeout)"; fi
  elif [ "$mins" -gt 0 ]; then msg="Locks after ${mins} min idle"
  else msg="Idle auto-lock disabled"; fi
  notify-send -h string:x-dunst-stack-tag:idle-lock "Lock" "$msg" 2>/dev/null || true
elif [ "$MODE" = display ]; then
  if [ "$mins" -gt 0 ]; then msg="Displays power off after ${mins} min idle"
  else msg="Displays stay on when idle"; fi
  notify-send -h string:x-dunst-stack-tag:display-off "Display power" "$msg" 2>/dev/null || true
elif [ "$mins" -gt 0 ]; then
  notify-send -h string:x-dunst-stack-tag:screensaver \
    "Screensaver" "Starts after ${mins} min idle" 2>/dev/null || true
else
  notify-send -h string:x-dunst-stack-tag:screensaver \
    "Screensaver" "Idle screensaver disabled" 2>/dev/null || true
fi
