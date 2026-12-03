#!/usr/bin/env bash
# Rofi-based wallpaper picker. Lists images from the usual wallpaper dirs, sets
# the pick with swaybg, and saves the path so swaybg-restore.sh brings it back
# on the next login. If azote (the Wayland-native nitrogen equivalent) is
# installed, prefer its GUI instead - but if it can't start (it exits 1 under
# niri when wlr-randr is missing, or on a missing GTK3 typelib) fall through
# to the rofi picker instead of silently doing nothing.
set -uo pipefail

if command -v azote >/dev/null 2>&1; then
  AZOTE_LOG="${XDG_RUNTIME_DIR:-/tmp}/azote-picker.log"
  azote >"$AZOTE_LOG" 2>&1 && exit 0
  notify-send -u critical "Wallpaper" \
    "azote failed to start - using the rofi picker (see $AZOTE_LOG)"
fi

DIRS=(
  "$HOME/Pictures/wallpapers"
  "$HOME/Pictures/gh0stzk-wallpapers"
  "$HOME/.config/niri"
  "$HOME/Pictures"
)
SAVED="$HOME/.config/niri/wallpaper-saved"
ROFI_CURRENT="$HOME/.config/rofi/current.rasi"

mapfile -t FILES < <(
  for d in "${DIRS[@]}"; do
    [ -d "$d" ] && find "$d" -maxdepth 1 -type f \
      \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' -o -iname '*.bmp' \) 2>/dev/null
  done | sort -u
)
if [ "${#FILES[@]}" -eq 0 ]; then
  notify-send "Wallpaper" "No images found in: ${DIRS[*]}"
  exit 1
fi

# Show "basename  (dir)" but map back to the full path on selection.
declare -A MAP
LINES=()
for f in "${FILES[@]}"; do
  label="$(basename "$f")  ($(dirname "$f" | sed "s#$HOME#~#"))"
  MAP["$label"]="$f"
  LINES+=("$label")
done

PICK="$(printf '%s\n' "${LINES[@]}" | rofi -dmenu -i -p "Wallpaper" ${ROFI_CURRENT:+-theme "$ROFI_CURRENT"})"
[ -n "$PICK" ] || exit 0
IMG="${MAP[$PICK]:-}"
[ -n "$IMG" ] && [ -f "$IMG" ] || exit 0

printf '%s' "$IMG" > "$SAVED"
~/.local/bin/swaybg-restore.sh
notify-send "Wallpaper" "Set to $(basename "$IMG")"
