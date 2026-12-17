#!/usr/bin/env bash
# Kill any running waybar and relaunch it against the current theme
# (~/.config/waybar/config.jsonc + style.css). Unlike polybar on X11, waybar
# draws on every connected output from one process and each instance gets its
# own working SNI tray, so there's no primary/secondary split or single-tray-
# owner dance to manage here - one relaunch covers all monitors.
#
# The bar runs under a --watch loop: waybar 0.15 (Fedora 44's build) aborts
# its Battery module when a power supply entry vanishes mid-refresh (ucsi/hid
# churn at dock, suspend or session-switch time: Alexays/Waybar#5019, #4871),
# SIGABRTing the whole bar exactly when the lock/screensaver or a resume hits.
# Until a fixed waybar ships, the watcher just starts it again: a crash blinks
# the bar out for ~2 s instead of leaving the desktop barless until a manual
# restart.
set -u
# waybar links against the system libstdc++; a stale LD_LIBRARY_PATH (e.g.
# a tool session exporting an editor's bundled libraries) makes it die
# with GLIBCXX errors the moment it starts. Strip it before launching.
unset LD_LIBRARY_PATH
# The adapted HANCORE themes exec helper scripts by bare name (wttrbar,
# hancore-update-check, ...) - make sure ~/.local/bin is on the bar's PATH.
export PATH="$HOME/.local/bin:$PATH"
# Waybar is a GTK app: unstyled text falls back to the GTK theme's
# foreground. The session env can carry a STALE GTK_THEME (e.g. a theme
# name from a previous rice that no longer exists), which makes GTK fall
# back to its light default and render module values near-black. Point
# the bar at the current theme's generated Rice-* GTK theme instead.
CURRENT_THEME="$(cat "$HOME/.config/waybar/current-theme-name" 2>/dev/null || true)"
if [ -n "$CURRENT_THEME" ] && [ -d "$HOME/.themes/Rice-$CURRENT_THEME/gtk-3.0" ]; then
  export GTK_THEME="Rice-$CURRENT_THEME"
fi
# Internal mode: keep waybar running, restarting it a couple of seconds
# after any exit. The launcher runs this detached; every fresh relaunch of
# the launcher kills the previous watcher first, so only one loop is ever
# alive (and the restart always carries the freshly computed env above).
if [ "${1:-}" = "--watch" ]; then
  while :; do
    waybar
    sleep 2
  done
  exit 0
fi

SELF="$(readlink -f "$0")"

# stop the old watcher before killing waybar, or it would bring the old
# bar (with the stale theme env) back up while we relaunch a new one
pkill -f 'waybar-launch\.sh --watch' 2>/dev/null
for _ in 1 2 3 4 5; do
  pgrep -f 'waybar-launch\.sh --watch' >/dev/null 2>&1 || break
  sleep 0.1
done

pkill -x waybar 2>/dev/null
# give it a moment to release its layer-shell surfaces before relaunching
for _ in 1 2 3 4 5 6 7 8 9 10; do
  pgrep -x waybar >/dev/null 2>&1 || break
  sleep 0.1
done
pkill -9 -x waybar 2>/dev/null || true
"$SELF" --watch >/dev/null 2>&1 </dev/null &
disown || true
