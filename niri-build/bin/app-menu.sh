#!/usr/bin/env bash
# Floating rofi menu for reaching this rice's own utility scripts in one place -
# inspired by Omarchy's Super-key menu, scoped to actions that exist here.
# Actions needing interactive input open in their own floating kitty window
# (see the AppMenuTask window-rule in config.kdl); everything else runs directly.
# Each label carries a leading Nerd Font glyph (Font Awesome PUA, rendered by
# the rofi theme's Nerd Font) + two spaces, so every first-level entry shows an
# icon. Items are grouped (Appearance, Screensaver & Lock, ...) into submenus.
# One line per item: add GROUP LABEL COMMAND (label = icon glyph + two spaces + name).
G=(); L=(); C=()
add() { G+=("$1"); L+=("$2"); C+=("$3"); }
# Appearance
add "Appearance" $'  Desktop Theme' "~/.local/bin/waybar-theme.sh"
add "Appearance" $'  Cursor Theme' "~/.local/bin/cursor-theme.sh"
add "Appearance" $'  Icon Theme' "~/.local/bin/icon-theme.sh"
add "Appearance" $'  Set Window Transparency' "~/.local/bin/set-window-opacity.sh"
add "Appearance" $'  Match GDM Login to Theme' "kitty --class AppMenuTask -e ~/.local/bin/gdm-theme-sync.sh"
add "Appearance" $'  Set Boot Splash Text' "kitty --class AppMenuTask -e ~/.local/bin/set-boot-splash-text.sh"
# Screensaver & Lock
add "Screensaver & Lock" $'  Lock Screen' "~/.local/bin/lock.sh"
add "Screensaver & Lock" $'  Preview Screensaver' "kitty --class Screensaver -e ~/.local/bin/screensaver.sh"
add "Screensaver & Lock" $'  Set Screensaver Text/Image' "kitty --class AppMenuTask -e ~/.local/bin/set-screensaver-text.sh"
add "Screensaver & Lock" $'  Set Screensaver Timeout' "~/.local/bin/set-screensaver-timeout.sh"
add "Screensaver & Lock" $'\U000f033e  Set Lock Timeout' "~/.local/bin/set-screensaver-timeout.sh --lock"
add "Screensaver & Lock" $'\U000f0379  Set Display Off Timeout' "~/.local/bin/set-screensaver-timeout.sh --display"
# Power & Keyboard
add "Power & Keyboard" $'  Power Menu' "~/.local/bin/powermenu.sh"
add "Power & Keyboard" $'\uf0e7  Power Profile' "~/.local/bin/power-profile.sh"
add "Power & Keyboard" $'  Toggle Caffeine' "~/.local/bin/caffeine-toggle.sh"
add "Power & Keyboard" $'\uf11c  Keyboard Backlight Timeout' "~/.local/bin/set-kbd-backlight-timeout.sh"
add "Power & Keyboard" $'\uf0eb  Keyboard Backlight Effect' "~/.local/bin/kbd-backlight-fx.sh"
# Tools
add "Tools" $'  Clipboard History' "copyq toggle"
add "Tools" $'  Colorpicker' "~/.local/bin/colorpicker.sh"
add "Tools" $'  Screenshot Tool' "~/.local/bin/screenshot-tool.sh"
add "Tools" $'  Music Player' "~/.local/bin/cliamp-toggle.sh"
add "Tools" $'\uf0e4  Internet Speed Test' "kitty --class SpeedTest -o background_opacity=1 -e ~/.local/bin/speedtest.py"
add "Tools" $'  Toggle Do Not Disturb' "~/.local/bin/dnd-toggle.sh"
# AI
add "AI" $'  Set AI Window Folder' "kitty --class AppMenuTask -e ~/.local/bin/set-ai-window-folder.sh"
add "AI" $'  AI API Keys' "if [ -x ~/.local/bin/ai-key-manager ]; then ~/.local/bin/ai-key-manager; elif command -v ai-key-manager >/dev/null 2>&1; then ai-key-manager; else notify-send 'AI API Keys' 'ai-key-manager is not installed - run the post-install script and pick the AI Tools category.'; fi"
add "AI" $'󰚩  Install Vibe Desktop' "~/.local/bin/vibe-desktop-install.sh"
# System
add "System" $'  Niri Settings (NiriMod)' "~/.local/bin/niri-mod.sh"
add "System" $'  Restart Waybar' "~/.local/bin/waybar-launch.sh"
add "System" $'  Arrange Displays' "~/.local/bin/arrange-displays.sh"
add "System" $'  Keybinding Help' "kitty --class KeybindingsHelp -e ~/.local/bin/keybindings-help.sh"
# Top level: the groups; each opens its own list. Esc (or "Back") in a group
# returns to the groups, Esc on the groups closes the menu.
GROUP_NAMES=("Appearance" "Screensaver & Lock" "Power & Keyboard" "Tools" "AI" "System")
GROUP_ICONS=($'' $'' $'' $'' $'\U000f06a9' $'')
ROFI=(rofi -dmenu -i -theme "$HOME/.config/rofi/current.rasi")
BACK=$'  Back'

while :; do
  TOP=()
  for i in "${!GROUP_NAMES[@]}"; do TOP+=("${GROUP_ICONS[$i]}  ${GROUP_NAMES[$i]}"); done
  PICK="$(printf '%s\n' "${TOP[@]}" | "${ROFI[@]}" -p "Menu")"
  [ -z "$PICK" ] && exit 0
  GROUP=""
  for i in "${!TOP[@]}"; do [ "${TOP[$i]}" = "$PICK" ] && GROUP="${GROUP_NAMES[$i]}"; done
  [ -z "$GROUP" ] && exit 0

  ITEMS=(); CMDS=()
  for i in "${!G[@]}"; do
    if [ "${G[$i]}" = "$GROUP" ]; then ITEMS+=("${L[$i]}"); CMDS+=("${C[$i]}"); fi
  done
  CHOSEN="$(printf '%s\n' "$BACK" "${ITEMS[@]}" | "${ROFI[@]}" -p "$GROUP")"
  if [ -z "$CHOSEN" ] || [ "$CHOSEN" = "$BACK" ]; then continue; fi
  for i in "${!ITEMS[@]}"; do
    if [ "${ITEMS[$i]}" = "$CHOSEN" ]; then
      eval "${CMDS[$i]}" &
      disown
      exit 0
    fi
  done
  exit 0
done
