#!/usr/bin/env bash
# Power profile picker + waybar backend. Talks to the power-profiles D-Bus API
# directly, so it works with both power-profiles-daemon and tuned-ppd (which
# ships no powerprofilesctl).
#   power-profile.sh               # rofi picker (bar left-click, App Menu)
#   power-profile.sh <profile>     # set directly: power-saver|balanced|performance
#   power-profile.sh --next        # cycle to the next profile (bar right-click)
#   power-profile.sh --waybar      # one JSON line for the custom/power-profile module
# The bar module (custom/power-profile) replaces waybar's built-in
# power-profiles-daemon module, whose left click always cycles profiles even
# when an on-click command is set. Setting a profile refreshes the bar via
# SIGRTMIN+11.
set -u

ROFI_THEME="$HOME/.config/rofi/current.rasi"

# Prefer the current bus name, fall back to the legacy one.
BUS="" OBJ="" IFACE=""
for n in org.freedesktop.UPower.PowerProfiles net.hadess.PowerProfiles; do
  o="/${n//.//}"
  if busctl --system get-property "$n" "$o" "$n" ActiveProfile >/dev/null 2>&1; then
    BUS=$n OBJ=$o IFACE=$n
    break
  fi
done

active() {
  busctl --system get-property "$BUS" "$OBJ" "$IFACE" ActiveProfile 2>/dev/null \
    | sed -n 's/^s "\(.*\)"$/\1/p'
}
# Profiles in the daemon's own order (power-saver, balanced, performance).
profiles() {
  busctl --system get-property "$BUS" "$OBJ" "$IFACE" Profiles 2>/dev/null \
    | grep -o '"Profile" s "[^"]*"' | sed 's/.*s "\(.*\)"/\1/'
}
driver() {
  busctl --system get-property "$BUS" "$OBJ" "$IFACE" Profiles 2>/dev/null \
    | grep -o '"Driver" s "[^"]*"' | head -1 | sed 's/.*s "\(.*\)"/\1/'
}
set_profile() {
  busctl --system set-property "$BUS" "$OBJ" "$IFACE" ActiveProfile s "$1" 2>/dev/null || return 1
  pkill -RTMIN+11 -x waybar 2>/dev/null || true
}
label() {
  case "$1" in
    power-saver) echo "Power Saver" ;;
    balanced)    echo "Balanced" ;;
    performance) echo "Performance" ;;
    *)           echo "$1" ;;
  esac
}
note() { notify-send -h string:x-dunst-stack-tag:power-profile "Power profile" "$1" 2>/dev/null || true; }

if [ "${1:-}" = "--waybar" ]; then
  if [ -z "$BUS" ]; then
    printf '{"text":"","alt":"default","class":"unavailable","tooltip":"Power profiles unavailable (no power-profiles-daemon / tuned-ppd)"}\n'
    exit 0
  fi
  p=$(active)
  printf '{"text":"%s","alt":"%s","class":"%s","tooltip":"Power profile: %s\\nDriver: %s\\nClick to choose, right-click to cycle"}\n' \
    "$p" "$p" "$p" "$p" "$(driver)"
  exit 0
fi

if [ -z "$BUS" ]; then
  note "Power profiles unavailable (no power-profiles-daemon / tuned-ppd)"
  exit 1
fi

cur=$(active)
mapfile -t ALL < <(profiles)
[ "${#ALL[@]}" -gt 0 ] || { note "No power profiles reported"; exit 1; }

if [ "${1:-}" = "--next" ]; then
  want=${ALL[0]}
  for i in "${!ALL[@]}"; do
    if [ "${ALL[$i]}" = "$cur" ]; then
      want=${ALL[$(( (i + 1) % ${#ALL[@]} ))]}
      break
    fi
  done
elif [ "$#" -ge 1 ]; then
  want=$1
else
  icon() {
    case "$1" in
      power-saver) printf '\U000f0f86' ;;   # 󰾆
      balanced)    printf '' ;;       #
      performance) printf '' ;;       #
      *)           printf '' ;;
    esac
  }
  # Highest-performance first reads naturally top-down in a menu.
  menu="" sel=0 n=0
  for ((i = ${#ALL[@]} - 1; i >= 0; i--)); do
    p=${ALL[$i]}
    line="$(icon "$p")  $(label "$p")"
    [ "$p" = "$cur" ] && { line="$line  (current)"; sel=$n; }
    menu+="$line"$'\n'
    n=$((n + 1))
  done
  CHOSEN=$(printf '%s' "$menu" | rofi -dmenu -i -p "Power profile" -selected-row "$sel" \
            -mesg "Currently: $(label "$cur")" -theme "$ROFI_THEME")
  [ -z "$CHOSEN" ] && exit 0
  want=""
  for p in "${ALL[@]}"; do
    case "$CHOSEN" in *"$(label "$p")"*) want=$p ;; esac
  done
  [ -n "$want" ] || exit 0
fi

if ! printf '%s\n' "${ALL[@]}" | grep -qx -- "$want"; then
  note "Unknown profile: $want (available: ${ALL[*]})"
  exit 1
fi
[ "$want" = "$cur" ] && exit 0
if set_profile "$want"; then
  note "$(label "$want")"
else
  note "Could not switch to $(label "$want")"
  exit 1
fi
