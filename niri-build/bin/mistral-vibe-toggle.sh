#!/usr/bin/env bash
# Summon/stash Mistral Vibe via the niri scratchpad emulation (Mod+Shift+A).
# Prefers Mistral's official Vibe Desktop app (app-id ai.mistral.lechat.desktop),
# installed per user by vibe-desktop-install.sh (App Menu -> Install Vibe
# Desktop). Until it is installed, falls back to the chat.mistral.ai web app in
# a Chromium-family browser's --app mode (no tabs/toolbar) in its own profile
# dir, so --class takes effect and the sign-in is kept between launches.
set -u
if [ -x "$HOME/.local/bin/vibe-desktop" ] && [ -x "$HOME/.local/share/vibe-desktop/Vibe.AppImage" ]; then
  exec ~/.local/bin/niri-scratch.sh '^ai\.mistral\.lechat\.desktop$' ~/.local/bin/vibe-desktop
fi

profile="$HOME/.local/share/mistral-vibe-app"
url="https://chat.mistral.ai"

# Resolve a browser once so the spawn command handed to niri-scratch is concrete:
# a native binary first, then the Flathub builds (OpenMandriva's post-install
# installs Brave/Vivaldi/Edge/Chrome as Flatpaks - no binary on PATH). A Flatpak
# browser can only write inside its sandbox, so its profile goes under
# ~/.var/app/<id>/ (same path inside and outside the sandbox).
browser=()
for b in google-chrome-stable google-chrome chromium chromium-browser brave-browser microsoft-edge-stable vivaldi-stable vivaldi; do
  if command -v "$b" >/dev/null 2>&1; then browser=("$b"); break; fi
done
if [ ${#browser[@]} -eq 0 ] && command -v flatpak >/dev/null 2>&1; then
  for id in com.google.Chrome org.chromium.Chromium com.brave.Browser com.microsoft.Edge com.vivaldi.Vivaldi; do
    if flatpak info "$id" >/dev/null 2>&1; then
      browser=(flatpak run "$id")
      profile="$HOME/.var/app/$id/data/mistral-vibe-app"
      break
    fi
  done
fi
if [ ${#browser[@]} -eq 0 ]; then
  notify-send "Mistral Vibe" "Install Vibe Desktop (App Menu -> Install Vibe Desktop), or a Chromium-based browser (Chrome, Chromium, Brave, Edge or Vivaldi) for the web app." 2>/dev/null
  exit 1
fi

# --ozone-platform=x11 is deliberate: under native Wayland, Chromium/Vivaldi
# ignore --class for the app_id (it becomes vivaldi-<hash>-Default), so neither
# the floating window-rule nor the scratchpad could match. Forcing XWayland
# makes WM_CLASS=MistralVibe, which niri reports as app_id MistralVibe - so the
# window floats and the scratch toggle can find it.
exec ~/.local/bin/niri-scratch.sh '^MistralVibe$' \
  "${browser[@]}" --user-data-dir="$profile" --class=MistralVibe --ozone-platform=x11 \
  --no-first-run --no-default-browser-check --app="$url"
