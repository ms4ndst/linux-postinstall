#!/usr/bin/env bash
# Set the idle timeouts, then re-run swayidle-launch.sh so the change applies
# immediately - no re-login needed. Two settings, each a number of minutes of
# idle time in ~/.config/rice/ (0 = never):
#   screensaver-timeout  screensaver, then the lock     (App Menu: "Set Screensaver Timeout")
#   display-off-timeout  power the displays off         (App Menu: "Set Display Off Timeout")
# With no display-off-timeout file the displays go off 30 min after the
# screensaver (the old fixed behaviour).
#   set-screensaver-timeout.sh                      # rofi picker
#   set-screensaver-timeout.sh <minutes>            # set directly (0 = never)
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
if [ "${1:-}" = "--display" ]; then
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
  MESG="Idle time before the screensaver locks. Currently: ${cur} min (0 = never)."
  OPTS=$'  1 minute\n  2 minutes\n  5 minutes\n  10 minutes\n  15 minutes\n  20 minutes\n  30 minutes\n  45 minutes\n  1 hour\n  Never (disable)\n  Custom…'
fi

if [ "$#" -ge 1 ]; then
  # Non-interactive: minutes given as an argument.
  mins=$(sanitize "$1")
  [ -z "$mins" ] && { echo "usage: $(basename "$0") [--display] <minutes>  (0 = never)" >&2; exit 1; }
  mins=$((10#$mins))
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
printf '%s\n' "$mins" > "$CONF"

# Re-arm swayidle so the new timeout takes effect now (it re-reads the files).
if [ -x "$HOME/.local/bin/swayidle-launch.sh" ]; then
  "$HOME/.local/bin/swayidle-launch.sh" >/dev/null 2>&1 &
  disown 2>/dev/null || true
fi

if [ "$MODE" = display ]; then
  if [ "$mins" -gt 0 ]; then msg="Displays power off after ${mins} min idle"
  else msg="Displays stay on when idle"; fi
  notify-send -h string:x-dunst-stack-tag:display-off "Display power" "$msg" 2>/dev/null || true
elif [ "$mins" -gt 0 ]; then
  notify-send -h string:x-dunst-stack-tag:screensaver \
    "Screensaver" "Locks after ${mins} min idle" 2>/dev/null || true
else
  notify-send -h string:x-dunst-stack-tag:screensaver \
    "Screensaver" "Idle auto-lock disabled" 2>/dev/null || true
fi
