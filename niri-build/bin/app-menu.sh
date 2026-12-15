#!/usr/bin/env bash
# Floating rofi menu for reaching this rice's own utility scripts in one place -
# inspired by Omarchy's Super-key menu, scoped to actions that exist here.
# Actions needing interactive input open in their own floating kitty window
# (see the AppMenuTask window-rule in config.kdl); everything else runs directly.
# Each label carries a leading Nerd Font glyph (Font Awesome PUA, rendered by
# the rofi theme's Nerd Font) + two spaces, so every first-level entry shows an
# icon. LABELS and COMMANDS are index-aligned - keep them in the same order.
LABELS=(
  $'  Desktop Theme'
  $'  Cursor Theme'
  $'  Icon Theme'
  $'  Match GDM Login to Theme'
  $'  Set Boot Splash Text'
  $'  Set Screensaver Text/Image'
  $'  Preview Screensaver'
  $'  Set Screensaver Timeout'
  $'\U000f033e  Set Lock Timeout'
  $'\U000f0379  Set Display Off Timeout'
  $'\uf11c  Keyboard Backlight Timeout'
  $'\uf0eb  Keyboard Backlight Effect'
  $'\uf0e7  Power Profile'
  $'\uf0e4  Internet Speed Test'
  $'  Set Window Transparency'
  $'  Set AI Window Folder'
  $'  AI API Keys'
  $'󰚩  Install Vibe Desktop'
  $'  Toggle Caffeine'
  $'  Toggle Do Not Disturb'
  $'  Music Player'
  $'  Clipboard History'
  $'  Colorpicker'
  $'  Screenshot Tool'
  $'  Lock Screen'
  $'  Power Menu'
  $'  Niri Settings (NiriMod)'
  $'  Restart Waybar'
  $'  Keybinding Help'
  $'  Arrange Displays'
)
COMMANDS=(
  "~/.local/bin/waybar-theme.sh"
  "~/.local/bin/cursor-theme.sh"
  "~/.local/bin/icon-theme.sh"
  "kitty --class AppMenuTask -e ~/.local/bin/gdm-theme-sync.sh"
  "kitty --class AppMenuTask -e ~/.local/bin/set-boot-splash-text.sh"
  "kitty --class AppMenuTask -e ~/.local/bin/set-screensaver-text.sh"
  "kitty --class Screensaver -e ~/.local/bin/screensaver.sh"
  "~/.local/bin/set-screensaver-timeout.sh"
  "~/.local/bin/set-screensaver-timeout.sh --lock"
  "~/.local/bin/set-screensaver-timeout.sh --display"
  "~/.local/bin/set-kbd-backlight-timeout.sh"
  "~/.local/bin/kbd-backlight-fx.sh"
  "~/.local/bin/power-profile.sh"
  "kitty --class SpeedTest -o background_opacity=1 -e ~/.local/bin/speedtest.py"
  "~/.local/bin/set-window-opacity.sh"
  "kitty --class AppMenuTask -e ~/.local/bin/set-ai-window-folder.sh"
  "if [ -x ~/.local/bin/ai-key-manager ]; then ~/.local/bin/ai-key-manager; elif command -v ai-key-manager >/dev/null 2>&1; then ai-key-manager; else notify-send 'AI API Keys' 'ai-key-manager is not installed - run the post-install script and pick the AI Tools category.'; fi"
  "~/.local/bin/vibe-desktop-install.sh"
  "~/.local/bin/caffeine-toggle.sh"
  "~/.local/bin/dnd-toggle.sh"
  "~/.local/bin/cliamp-toggle.sh"
  "copyq toggle"
  "~/.local/bin/colorpicker.sh"
  "~/.local/bin/screenshot-tool.sh"
  "~/.local/bin/lock.sh"
  "~/.local/bin/powermenu.sh"
  "~/.local/bin/niri-mod.sh"
  "~/.local/bin/waybar-launch.sh"
  "kitty --class KeybindingsHelp -e ~/.local/bin/keybindings-help.sh"
  "~/.local/bin/arrange-displays.sh"
)

CHOSEN="$(printf '%s\n' "${LABELS[@]}" | rofi -dmenu -i -p "Menu" -theme ~/.config/rofi/current.rasi)"
[ -z "$CHOSEN" ] && exit 0

for i in "${!LABELS[@]}"; do
  if [ "${LABELS[$i]}" = "$CHOSEN" ]; then
    eval "${COMMANDS[$i]}" &
    disown
    exit 0
  fi
done
