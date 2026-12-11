#!/usr/bin/env bash
# Install (or update) Mistral's official Vibe Desktop app for Linux from an
# AppImage the user downloaded. Mod+Shift+A opens it once it's installed and
# falls back to the chat.mistral.ai web app until then.
#
# Why no automatic download: mistral.ai/products/vibe's download links and the
# app's own update feed sit behind a Cloudflare browser check, so curl gets a
# 403. Download the AppImage in a browser, then run this (App Menu -> Install
# Vibe Desktop). It picks the newest vibe-*-linux.AppImage in ~/Downloads, or
# the file given with --from. Mistral publishes no checksum for it.
#
# Installs, all per user (no root):
#   ~/.local/share/vibe-desktop/Vibe.AppImage   the app; writable, so its
#                                               built-in updater can replace it
#   ~/.local/bin/vibe-desktop                   launcher
#   ~/.local/share/applications/ai.mistral.lechat.desktop.desktop
#     named after the app's window class/app-id (ai.mistral.lechat.desktop),
#     and the handler for the lechat:// sign-in links
#
# Usage: vibe-desktop-install.sh [--from FILE] [--force] [--quiet]
#   --quiet  installer mode: no notifications, no browser, just log lines
#   --force  reinstall even if the same version is already installed
set -u
PAGE="https://mistral.ai/products/vibe"
DIR="$HOME/.local/share/vibe-desktop"
APP="$DIR/Vibe.AppImage"
LAUNCHER="$HOME/.local/bin/vibe-desktop"
DESKTOP_ID="ai.mistral.lechat.desktop.desktop"
DESKTOP="$HOME/.local/share/applications/$DESKTOP_ID"

src="" force=0 quiet=0
while [ $# -gt 0 ]; do
  case $1 in
    --from) src=${2:-}; shift ;;
    --force) force=1 ;;
    --quiet) quiet=1 ;;
    *) echo "usage: vibe-desktop-install.sh [--from FILE] [--force] [--quiet]" >&2; exit 64 ;;
  esac
  shift
done

say() {  # <message>: log line always, desktop notification unless --quiet
  echo "vibe-desktop: $1"
  [ "$quiet" = 1 ] || notify-send "Vibe Desktop" "$1" 2>/dev/null || true
}

if [ -z "$src" ]; then
  # The XDG download dir (xdg-user-dir falls back to $HOME when none is set,
  # hence ~/Downloads as well). Newest match by mtime; Mistral's file name is
  # vibe-<version>-x86_64-linux.AppImage.
  dirs=("$HOME/Downloads")
  dl="$(xdg-user-dir DOWNLOAD 2>/dev/null)"
  [ -n "$dl" ] && [ "$dl" != "$HOME" ] && [ "$dl" != "$HOME/Downloads" ] && [ -d "$dl" ] && dirs+=("$dl")
  src="$(find "${dirs[@]}" -maxdepth 1 -type f -iname 'vibe-*-linux.appimage' -printf '%T@\t%p\n' 2>/dev/null \
    | sort -rn | head -1 | cut -f2-)"
fi

if [ -z "$src" ] || [ ! -f "$src" ]; then
  if [ -x "$APP" ]; then
    say "Vibe Desktop is installed and updates itself. To reinstall, put a newer vibe-*-linux.AppImage from $PAGE in ~/Downloads and run this again."
    exit 0
  fi
  if [ "$quiet" = 1 ]; then
    say "not installed: download the Linux AppImage from $PAGE, then run App Menu -> Install Vibe Desktop (Mod+Shift+A uses the web app until then)."
  else
    say "Download the Linux (AppImage) file on the page that just opened, then run Install Vibe Desktop again."
    xdg-open "$PAGE" >/dev/null 2>&1 &
  fi
  exit 2
fi

# A type 2 AppImage is an ELF file with "AI" 0x02 at byte 8.
magic="$(head -c 11 "$src" 2>/dev/null | od -An -tx1 | tr -d ' \n')"
case $magic in
  7f454c46*414902) ;;
  *) say "$src is not an AppImage - download the Linux (AppImage) file from $PAGE."; exit 1 ;;
esac
[ "$(uname -m)" = x86_64 ] || { say "Vibe Desktop for Linux is x86_64 only (this machine is $(uname -m))."; exit 1; }

ver="$(basename "$src" | sed -nE 's/^[Vv]ibe-([0-9][0-9A-Za-z.+-]*)-x86_64-linux\.[Aa]pp[Ii]mage$/\1/p')"
have="$(cat "$DIR/version" 2>/dev/null)"
if [ -x "$APP" ] && [ "$force" = 0 ] && [ -n "$ver" ] && [ -n "$have" ] \
   && [ "$(printf '%s\n%s\n' "$ver" "$have" | sort -V | tail -1)" = "$have" ]; then
  say "Vibe Desktop $have is already installed (the app updates itself; $(basename "$src") is not newer)."
  exit 0
fi

mkdir -p "$DIR" "$HOME/.local/bin" "$HOME/.local/share/applications"
tmp="$DIR/.Vibe.AppImage.new"
if ! install -m755 "$src" "$tmp" || ! mv -f "$tmp" "$APP"; then
  rm -f "$tmp"; say "could not copy $src to $APP."; exit 1
fi
printf '%s\n' "${ver:-unknown}" > "$DIR/version"

# Icon: let the AppImage runtime unpack just the icon (this runs only the
# runtime, not the app). The top-level le-chat-desktop.png is a symlink to
# this file. Falls back to a generic icon name.
icon="le-chat-desktop"
ipath="usr/share/icons/hicolor/512x512/apps/le-chat-desktop.png"
x="$(mktemp -d)"
if ( cd "$x" && "$APP" --appimage-extract "$ipath" >/dev/null 2>&1 ) \
   && [ -s "$x/squashfs-root/$ipath" ]; then
  install -m644 "$x/squashfs-root/$ipath" "$DIR/vibe.png" && icon="$DIR/vibe.png"
elif [ -s "$DIR/vibe.png" ]; then
  icon="$DIR/vibe.png"
fi
rm -rf "$x"

cat > "$LAUNCHER" <<'EOF'
#!/usr/bin/env bash
# Mistral Vibe Desktop (installed by vibe-desktop-install.sh).
app="$HOME/.local/share/vibe-desktop/Vibe.AppImage"
if [ ! -x "$app" ]; then
  notify-send "Vibe Desktop" "Not installed - run App Menu -> Install Vibe Desktop." 2>/dev/null
  exit 1
fi
# The AppImage mounts itself with FUSE (fusermount/fusermount3). Without it,
# have the runtime unpack to a temp dir and run from there instead.
if ! command -v fusermount3 >/dev/null 2>&1 && ! command -v fusermount >/dev/null 2>&1; then
  export APPIMAGE_EXTRACT_AND_RUN=1
fi
exec "$app" "$@"
EOF
chmod 755 "$LAUNCHER"

cat > "$DESKTOP" <<EOF
[Desktop Entry]
Name=Vibe
GenericName=Mistral AI assistant
Comment=Mistral Vibe Desktop - chat and coding agent
Exec=$LAUNCHER %U
Icon=$icon
Terminal=false
Type=Application
Categories=Utility;Development;
Keywords=mistral;vibe;lechat;ai;chat;
StartupWMClass=ai.mistral.lechat.desktop
MimeType=x-scheme-handler/lechat;
EOF
# The browser sign-in hands back a lechat:// link; route it to the app.
# (xdg-mime writes ~/.config/mimeapps.list and fails if the dir is missing.)
mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}"
update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1 || true
xdg-mime default "$DESKTOP_ID" x-scheme-handler/lechat >/dev/null 2>&1 || true

say "Vibe Desktop ${ver:-} installed - open it with Mod+Shift+A. You can delete $(basename "$src") from Downloads."
