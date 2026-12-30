#!/usr/bin/env bash
# ============================================================================
# Sway "hackerbox" post-install script - OpenMandriva Linux (HANCORE waybar themes)
# Theme collection: HANCORE-linux/waybar-themes (github.com/HANCORE-linux/
#           waybar-themes, MIT), fetched at install time, adapted from
#           their Omarchy/Hyprland home to plain Sway, and wired
#           into this rice's theme switcher so one pick retints waybar,
#           rofi, kitty, dunst, starship, sway borders, GTK, Neovim and
#           VS Code together - the same mechanism the old embedded
#           Catppuccin collection used.
#
# Ported from this repo's fedora-sway-setup.sh. Almost all of this file -
# every heredoc config, the HANCORE theme pipeline, all helper scripts - is
# distro-independent and carried over byte-for-byte. Only the package-manager
# surface changes: OpenMandriva repo-tree detection + extra/restricted/
# non-free enabling, --setopt=strict=0 installs, verified package renames,
# and source builds for what OpenMandriva doesn't package (Wayland rofi,
# gammastep on Rock, current dunst, udiskie). swaylock-effects is built from
# source on both distros (as in the Fedora script).
#
# Installs: sway, swaybg, swayidle, swaylock(-effects, source), waybar,
#           kanshi, rofi (Wayland, source), dunst (source), kitty, satty
#           (screenshot editor, GitHub release binary; screenshot.sh falls
#           back to save+clipboard if absent),
#           imagemagick, brightnessctl, playerctl, fastfetch, Nerd Font
#           (fonts-ttf-nerd-jetbrains-mono), tray helpers, GTK/icon/cursor
#           themes, rofi power menu, copyq clipboard history, udiskie USB
#           automount (pipx), pcmanfm file manager, gammastep night light,
#           volume/brightness OSD popups, cava + btop for the HANCORE
#           themes' audio/system widgets, CLIamp terminal music player
#           (Mod+m), an Omarchy-style app menu (Mod+alt+space) for this
#           rice's own utility scripts (including a floating on-screen
#           keybinding cheat sheet), + always-visible window borders and
#           tightened gaps.
# Idempotent-ish: safe to re-run, but back up existing configs first if you
# have your own dotfiles - this OVERWRITES the files listed below.
# ===============================================================================
set -euo pipefail

log()  { echo -e "\e[1;35m[sway-setup]\e[0m $*"; }
warn() { echo -e "\e[1;33m[sway-setup]\e[0m $*"; }

if ! command -v dnf >/dev/null 2>&1; then
  echo "This script targets OpenMandriva Linux (dnf not found). Aborting." >&2
  exit 1
fi
# Run as your own user, never under sudo/root: the script calls sudo where
# needed and installs into $HOME - under sudo, $HOME is root's and every
# config would land in the wrong place.
if [ "$(id -u)" = "0" ]; then
  echo 'Do not run this with sudo - run it as your own user; it calls sudo itself and installs into $HOME.' >&2
  exit 1
fi
# Keep sudo warm for the whole run (prevents a mid-install credential
# timeout from aborting a later sudo step under set -e).
sudo -v || true
( while true; do sudo -n true 2>/dev/null; sleep 50; kill -0 "$$" 2>/dev/null || exit; done ) &
SUDO_KEEPALIVE_PID=$!
trap 'kill "$SUDO_KEEPALIVE_PID" 2>/dev/null' EXIT

CONF="$HOME/.config"
BIN="$HOME/.local/bin"
FONTS="$HOME/.local/share/fonts"
mkdir -p "$CONF" "$BIN" "$FONTS"

# Default cursor theme - MUST be defined before the sway config is written:
# the config's cursor include file is seeded from it (section 4), long
# before the Qogir cursor section (13) that re-derives it. A previous
# version had this assignment only in section 13 and the script aborted
# with "CURSOR_THEME_NAME: unbound variable" at the seeding line.
CURSOR_THEME_NAME="Qogir"

# Theme replacement: this script installs the HANCORE-linux/waybar-themes
# collection in place of this rice's old embedded theme collection. Answer
# y here to wipe every existing desktop theme first (waybar/rofi/kitty/
# dunst/starship/sway-border themes, rice-* Neovim colors, Rice-* GTK
# themes); answer n to keep them and just add the new ones alongside.
CLEAN_THEMES=0
printf '\nThis script will install the HANCORE waybar theme collection.\n'
read -r -p 'Clean out ALL existing desktop themes first, then install the new ones? [y/N] ' reply || true
case "$reply" in
  [yY]|[yY][eE][sS]) CLEAN_THEMES=1 ;;
esac
unset reply

# Optional GNOME-app cleanup (executed in section 0b, inside the snapper
# rollback point). The GNOME LOGIN stack (GDM + gnome-shell) is always kept.
REMOVE_GNOME_APPS=0
printf '\nThis is a Sway desktop - the GNOME login (GDM + gnome-shell) is kept, but\nthe base install also bundles GNOME *apps* (Software, Maps, Weather, Tour,\nCalendar, Tweaks, ...) that a Sway user rarely needs.\n'
read -r -p 'Also remove those optional GNOME apps? (login stack left intact) [y/N] ' reply || true
case "$reply" in
  [yY]|[yY][eE][sS]) REMOVE_GNOME_APPS=1 ;;
esac
unset reply

# Optional: Hayabune, a Gmail + Google Calendar client in this rice's look
# (github.com/ms4ndst/hayabune). Installed near the end; themed by
# app-theme-sync.sh like the other self-colored apps.
INSTALL_HAYABUNE=0
read -r -p 'Install Hayabune, a Gmail + Google Calendar client (github.com/ms4ndst/hayabune)? [y/N] ' reply || true
case "$reply" in
  [yY]|[yY][eE][sS]) INSTALL_HAYABUNE=1 ;;
esac
unset reply


# --- OpenMandriva repository setup (from this repo's i3 OM port) ----------
OM_ARCH="$(uname -m)"
[ "$OM_ARCH" = "i386" ] || [ "$OM_ARCH" = "i586" ] && OM_ARCH="i686"

om_probe_enabled() {
  local repoid="$1"
  if dnf --dump-repo-config "$repoid" &>/dev/null; then
    dnf --dump-repo-config "$repoid" 2>/dev/null | grep -Eq '^enabled *= *(1|true|on)'
    return
  fi
  local f
  for f in /etc/yum.repos.d/openmandriva-*.repo; do
    [ -f "$f" ] || continue
    if awk -v id="[$repoid]" '
      BEGIN { found = 0; enabled = 0 }
      /^\[/ { inrepo = ($0 == id); if (inrepo) found = 1; next }
      inrepo && /^enabled[[:space:]]*=/ {
        sub(/^[^=]*=[[:space:]]*/, "")
        enabled = ($0 ~ /^(1|true|on)$/) ? 1 : 0
        exit
      }
      END { exit (found && enabled) ? 0 : 1 }
    ' "$f"; then
      return 0
    fi
  done
  return 1
}

detect_repo_tree() {
  OM_REPO_TREE=""
  local tree
  for tree in cooker rolling rock release "${VERSION_ID:-}"; do
    [ -n "$tree" ] || continue
    if om_probe_enabled "${tree}-${OM_ARCH}"; then
      OM_REPO_TREE="$tree"; return 0
    fi
  done
  if grep -qi "rolling" /etc/os-release 2>/dev/null; then
    OM_REPO_TREE="rolling"
  elif grep -qi "cooker" /etc/os-release 2>/dev/null; then
    OM_REPO_TREE="cooker"
  elif grep -qi "rock" /etc/os-release 2>/dev/null; then
    OM_REPO_TREE="rock"
  else
    OM_REPO_TREE="release"
  fi
  return 0
}

enable_om_repo() {
  local sub="$1"
  [ -z "${OM_REPO_TREE:-}" ] && detect_repo_tree
  local repoid="${OM_REPO_TREE}-${OM_ARCH}-${sub}"
  om_probe_enabled "$repoid" && return 0
  if sudo dnf config-manager setopt "$repoid.enabled=1" &>/dev/null; then
    return 0
  fi
  if sudo dnf config-manager --enable "$repoid" &>/dev/null; then
    return 0
  fi
  local f
  for f in /etc/yum.repos.d/openmandriva-*.repo; do
    [ -f "$f" ] || continue
    if grep -q "^\[$repoid\]" "$f" 2>/dev/null; then
      local tmp
      tmp=$(mktemp)
      if awk -v id="[$repoid]" '
        /^\[/ { inrepo = ($0 == id); print; next }
        inrepo && /^enabled[[:space:]]*=/ { print "enabled=1"; next }
        { print }
      ' "$f" > "$tmp" && sudo cp "$tmp" "$f"; then
        rm -f "$tmp"
        return 0
      fi
      rm -f "$tmp"
    fi
  done
  warn "Could not enable '$repoid' - check /etc/yum.repos.d/openmandriva-*.repo"
  return 1
}

detect_repo_tree
# OpenMandriva's optional repos are extra, restricted and non-free; "extra"
# carries the community packages (copyq, solaar, fonts-ttf-nerd-jetbrains-*
# and more that this install pulls in).
log "Enabling OpenMandriva extra/restricted/non-free repositories (tree: $OM_REPO_TREE, arch: $OM_ARCH)..."
enable_om_repo "extra"
enable_om_repo "restricted"
enable_om_repo "non-free"
sudo dnf --refresh makecache 2>/dev/null || true

# Remove stale i3-only bar scripts from a previous i3-rice install so the
# Wayland switcher/app-menu can never invoke polybar (which cannot use
# layer-shell and floats as a broken window on sway), and stop any X11
# bar/compositor/tray left running from an i3 session.
rm -f "$BIN/polybar-launch.sh" "$BIN/polybar-theme.sh"
pkill -x polybar 2>/dev/null || true
pkill -x picom 2>/dev/null || true
pkill -x snixembed 2>/dev/null || true

# ----------------------------------------------------------------------------
# 0. Safety net: snapper snapshot of / before touching anything
# ----------------------------------------------------------------------------
# Needs Btrfs + an existing "root" snapper config (OpenMandriva with Btrfs
# can create this via `snapper -c root create-config /` if not already present)
# installer sets this up automatically on recent releases) - best-effort,
# never blocks the rest of the script if it's not available.
if command -v snapper >/dev/null 2>&1 \
    && sudo snapper list-configs 2>/dev/null | awk '{print $1}' | grep -qx root; then
  log "Taking a snapper snapshot of / before starting (rollback point)..."
  if SNAP_NUM="$(sudo snapper -c root create --type single --print-number \
      --description "before openmandriva-sway-setup.sh" 2>/dev/null)"; then
    log "Snapshot #$SNAP_NUM created. Roll back with: sudo snapper -c root undochange ${SNAP_NUM}..0"
  else
    warn "snapper snapshot failed — proceeding without a rollback point."
  fi
else
  warn "snapper not found (or no 'root' config) — skipping pre-install snapshot. Set up Btrfs + snapper first if you want one."
fi

# ----------------------------------------------------------------------------
# 0b. Optional: strip the bundled GNOME desktop apps (NOT the login stack)
# ----------------------------------------------------------------------------
# Removes only the safe, non-infrastructure GNOME apps. The login stack - GDM,
# gnome-shell, gnome-session, mutter - plus gnome-keyring and the shared GNOME
# libraries are deliberately KEPT, so the (GDM) graphical login and the secrets
# keyring keep working. gnome-software is included on purpose: its background
# auto-download stages offline update transactions that fight this rice's own
# `dnf upgrade` updater (software-update.sh). Only packages actually installed
# are passed to dnf, so this is a safe no-op on a spin that never had them.
#
# Why the login stack is pinned as protected: on Fedora Workstation
# /etc/dnf/protected.d/fedora-workstation.conf already protects gnome-shell, so
# dnf aborts any cascade that would remove it. OpenMandriva ships no such file,
# and some of these apps are hard-Required by its GNOME metapackages - so a
# plain `dnf remove` there cascades up into gnome-shell/mutter/GDM and tears
# down the RUNNING login session mid-transaction => black screen. Passing the
# login stack via --setopt=protected_packages makes dnf refuse (and abort) any
# such removal on every distro; it ADDS to whatever protected.d already covers
# (verified on dnf5), so it only ever tightens protection. We try the whole
# batch first; if dnf aborts because one app would drag a protected package out,
# we retry app-by-app so the safe apps still go and only the unsafe ones stay.
if [ "${REMOVE_GNOME_APPS:-0}" = "1" ]; then
  GNOME_APPS=(
    gnome-software gnome-tour gnome-maps gnome-weather gnome-contacts
    gnome-clocks gnome-characters gnome-logs gnome-font-viewer gnome-calculator
    gnome-connections gnome-text-editor gnome-tweaks
    gnome-extensions-app gnome-user-docs gnome-initial-setup
    gnome-browser-connector gnome-classic-session gnome-remote-desktop
    gnome-screenshot gnome-epub-thumbnailer gnome-color-manager gnome-user-share
  )
  # Infrastructure that must survive the cull (names that don't exist on a given
  # distro are simply ignored by dnf, so an over-broad list is harmless).
  GNOME_KEEP="gnome-shell,gdm,mutter,gnome-session,gnome-keyring,NetworkManager"
  gnome_rm=()
  for p in "${GNOME_APPS[@]}"; do
    if rpm -q --quiet "$p"; then gnome_rm+=("$p"); fi
  done
  if [ "${#gnome_rm[@]}" -gt 0 ]; then
    log "Removing ${#gnome_rm[@]} optional GNOME apps (login stack pinned as protected)..."
    if ! sudo dnf remove -y --setopt=protected_packages="$GNOME_KEEP" "${gnome_rm[@]}"; then
      warn "Batch removal would pull a protected login package - retrying app-by-app, skipping any that aren't safe to remove."
      for p in "${gnome_rm[@]}"; do
        if sudo dnf remove -y --setopt=protected_packages="$GNOME_KEEP" "$p"; then
          log "  removed $p"
        else
          warn "  kept $p (its removal would cascade into the GNOME login stack)"
        fi
      done
    fi
  else
    log "No optional GNOME apps installed - nothing to remove."
  fi
fi

# ----------------------------------------------------------------------------
# 0c. Make sure the graphical login (GDM) is actually enabled
# ----------------------------------------------------------------------------
# This rice keeps GDM as the login manager. On Fedora Workstation GDM is enabled
# out of the box, so this is a no-op there - but a fresh OpenMandriva install can
# leave GDM installed-but-DISABLED (OM's own default DM is SDDM), and if a prior
# GNOME-core removal was later reinstalled, `dnf install gdm` on OM does NOT
# re-enable the service the way Fedora's preset does. Either way the machine then
# boots to a text console with no way to pick the sway session. Enable it
# idempotently (and ensure the graphical target), both no-ops where already set.
if rpm -q gdm >/dev/null 2>&1 || command -v gdm >/dev/null 2>&1; then
  if ! systemctl is-enabled gdm >/dev/null 2>&1; then
    sudo systemctl unmask gdm >/dev/null 2>&1 || true
    if sudo systemctl enable gdm >/dev/null 2>&1; then
      log "Enabled GDM - the graphical login was off (the machine would have booted to a console)."
    else
      warn "Could not enable GDM - run 'sudo systemctl enable gdm' yourself or it boots to a text console."
    fi
  fi
fi
if [ "$(systemctl get-default 2>/dev/null)" != "graphical.target" ]; then
  sudo systemctl set-default graphical.target >/dev/null 2>&1 \
    && log "Set the default systemd target to graphical.target." || true
fi

# ----------------------------------------------------------------------------
# 1. Packages
# ----------------------------------------------------------------------------
log "Installing Wayland stack + Sway + rice toolkit via dnf (--setopt=strict=0: names OpenMandriva doesn't carry are skipped, then built or substituted below)..."
# Package-name deltas verified against OpenMandriva's repository metadata:
#   rofi-wayland dropped (OM's rofi is X11-only; Wayland rofi is built from
#     source in section 1a), dex-autostart dropped (systemd's
#     xdg-autostart-generator takes over in the sway config), pasystray
#     dropped (never autostarted anyway), solaar-udev dropped (solaar ships
#     its own udev rules), network-manager-applet -> networkmanager-applet,
#     ImageMagick -> imagemagick, pipewire-pulseaudio -> pipewire-pulse,
#     jetbrains-mono-fonts -> fonts-ttf-nerd-jetbrains-mono (the Nerd-patched
#     font itself), pipx -> python-pipx (Rolling; Rock gets pipx from the
#     upstream pipx.pyz in section 1a). gammastep/udiskie aren't on Rock -
#     strict=0 skips them there and section 1a covers them. satty is not
#     packaged on either edition; it is installed from its GitHub release
#     binary further down (same as on Fedora), and screenshot.sh falls back
#     to a plain grim save if that fetch fails.
sudo dnf install -y --setopt=strict=0 \
  sway swaybg swayidle swaylock quickshell waybar kanshi wdisplays wlr-randr \
  cava btop \
  grim slurp wl-clipboard \
  dunst kitty \
  xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk \
  networkmanager-applet blueman lxqt-policykit pipewire-pulse \
  copyq udiskie pcmanfm gammastep libnotify gnome-calendar qalculate-gtk \
  azote lib64gtk-gir3.0 lib64gdk-gir3.0 lib64gdk_pixbuf-gir2.0 \
  system-config-printer hplip \
  lxappearance papirus-icon-theme \
  fastfetch git curl unzip jq imagemagick fortune-mod \
  brightnessctl playerctl \
  dnf-utils \
  solaar \
  python-pipx \
  fonts-ttf-nerd-jetbrains-mono \
  plymouth-plugin-script \
  || warn "The base package install reported errors - check the dnf output above."

# power-profiles-daemon backs the waybar power-profiles-daemon module in
# the HANCORE themes. OpenMandriva carries it in its own repos (and has no
# Fedora-style tuned-ppd conflicting with it), so a plain install works.
if ! sudo dnf install -y power-profiles-daemon >/dev/null 2>&1; then
  warn "power-profiles-daemon not installable - the bar's power-profile widget will be inert."
fi

# network-manager-applet/pasystray/blueman/udiskie are still installed above -
# their tray-icon *applets* (nm-applet, pasystray, blueman-applet) are
# deliberately never autostarted (see the sway config below); waybar's own
# wifi/volume/bluetooth widgets replace that display, but the underlying
# packages (NetworkManager, PulseAudio, bluetoothd, umount automation) still
# need to be present. udiskie IS autostarted, just in --tray mode.

# brightnessctl's udev rules gate /sys/class/backlight writes behind the
# "video" group - without this, the brightness keys below silently no-op.
log "Adding $USER to the 'video' group (needed for brightnessctl)..."
sudo usermod -aG video "$USER" 2>/dev/null \
  || warn "Could not add $USER to 'video' group - brightness keys may not work until you do this manually."

# Keyboard backlight (App Menu > Keyboard Backlight Timeout / Effect): the LED's
# trigger file (effects) and, on some laptops (Dell), a firmware stop_timeout
# timer are root-only - let the 'video' group write them. Harmless elsewhere.
printf '%s\n' '# Let the video group set keyboard-backlight triggers and the firmware timeout (rice).' \
  'ACTION=="add", SUBSYSTEM=="leds", KERNEL=="*kbd_backlight", RUN+="/bin/sh -c '"'"'chgrp video /sys%p/trigger /sys%p/stop_timeout 2>/dev/null; chmod g+w /sys%p/trigger /sys%p/stop_timeout 2>/dev/null; true'"'"'"' \
  | sudo tee /etc/udev/rules.d/90-rice-kbd-backlight.rules >/dev/null \
  && { sudo udevadm control --reload; sudo udevadm trigger --action=add --subsystem-match=leds; } 2>/dev/null \
  || warn "Could not install the keyboard-backlight udev rule - the timeout setting falls back to swayidle."

# Lock screen: swaylock is installed above. swaylock-effects (the live
# clock and screenshot effects, used by lock.sh when present) is built
# from source in section 11 - no usable package or COPR exists on either distro;
# lock.sh falls back to plain swaylock automatically if that build fails.


# ----------------------------------------------------------------------------
# 1a. Tools this rice needs that OpenMandriva doesn't package (or packages
#     too old) - built or pipx-installed, each best-effort with warn fallback
# ----------------------------------------------------------------------------
om_build_deps() {
  sudo dnf install -y --setopt=strict=0 "$@" >/dev/null 2>&1 || true
}
om_local_lib_path() {
  [ -f /etc/ld.so.conf.d/usr-local.conf ] \
    || printf '/usr/local/lib\n/usr/local/lib64\n' | sudo tee /etc/ld.so.conf.d/usr-local.conf >/dev/null
  sudo ldconfig 2>/dev/null || true
}
om_fetch_tarball() {  # <url> <dest dir> - downloads and unpacks, prints the top-level dir
  local url="$1" dest="$2"
  curl -fsSL --retry 3 -o "$dest/src.tar.gz" "$url" 2>/dev/null || return 1
  tar -xzf "$dest/src.tar.gz" -C "$dest" || return 1
  find "$dest" -mindepth 1 -maxdepth 1 -type d | head -1
}

# rofi - OpenMandriva ships rofi 1.7.8 built X11-ONLY (its requires list has
# no libwayland-client, verified against the repo metadata), so the bar's
# launchers/menus would all fail on sway. Build upstream rofi (which has
# Wayland support compiled into the same binary since 1.7.5) into
# /usr/local - it shadows the packaged X11-only build via PATH order.
# Gate: OpenMandriva's packaged rofi 1.7.x (Rock) is X11-only, but rofi 2.0
# (Rolling/ROME) merged the Wayland support upstream (libwayland-client is in
# its requires, verified against the rolling repo metadata) - so the source
# build is ONLY needed when the packaged rofi is missing or older than 2.0.
om_rofi_ver() { rofi -v 2>/dev/null | grep -oE '[0-9]+(\.[0-9]+)+' | head -1; }
if [ ! -x /usr/local/bin/rofi ] \
    && { ! command -v rofi >/dev/null 2>&1 \
         || [ "$(printf '%s\n2.0\n' "$(om_rofi_ver)" | sort -V | head -1)" != "2.0" ]; }; then
  log "Building rofi-wayland from source (the packaged rofi is X11-only)..."
  # NOT upstream davatorium/rofi 1.7.x - that is X11-only (its meson has no
  # wayland option at all). Wayland rofi is the lbonn/rofi fork that Fedora
  # packages as "rofi-wayland". Build it Wayland-ONLY (-Dxcb=disabled skips
  # the entire xcb stack: xcb-cursor, cairo-xcb, startup-notification etc.
  # that Rock doesn't all carry). Deps are OM's real package names (verified
  # against the rock repo metadata; on Rolling this block never runs).
  # flex + bison generate rofi's theme lexer/parser and wayland-scanner the
  # Wayland protocol glue - all three are find_program()-required by rofi's
  # meson.build, so the build hard-fails without them (pkgconf alone is not
  # enough). wayland-scanner is pulled via its own .pc provider.
  om_build_deps meson ninja gcc glibc-devel pkgconf flex bison \
    lib64glib2.0-devel lib64cairo-devel lib64pango1.0-devel lib64pangocairo1.0-devel \
    libxkbcommon-devel lib64gdk_pixbuf2.0-devel lib64wayland-devel wayland-protocols-devel \
    'pkgconfig(wayland-scanner)'
  # Use the RELEASE tarball, NOT the /archive/ one: rofi vendors libgwater and
  # libnkutils as git submodules, which GitHub's auto-generated /archive/ tarball
  # omits (meson then fails with "subproject libgwater is buildable: no"). The
  # release asset is a `meson dist` tarball that bundles both subprojects.
  OMT="$(mktemp -d)"; RLOG="${TMPDIR:-/tmp}/rice-rofi-build.log"
  if d="$(om_fetch_tarball https://github.com/lbonn/rofi/releases/download/1.7.9%2Bwayland1/rofi-1.7.9%2Bwayland1.tar.gz "$OMT")" \
      && meson setup "$OMT/build" "$d" --buildtype release --prefix /usr/local \
           -Dwayland=enabled -Dxcb=disabled >"$RLOG" 2>&1 \
      && ninja -C "$OMT/build" >>"$RLOG" 2>&1 \
      && sudo ninja -C "$OMT/build" install >>"$RLOG" 2>&1 \
      && [ -x /usr/local/bin/rofi ]; then
    log "rofi-wayland 1.7.9 installed to /usr/local/bin - it shadows the X11-only packaged one."
  else
    warn "rofi-wayland build failed (full log: $RLOG) - launchers/menus won't work."
  fi
  sudo rm -rf "$OMT"   # sudo install steps leave root-owned files in the tree
fi

# gammastep (night light) - packaged on Rolling, not on Rock: build the
# official release there (gitlab.com/chinstrap/gammastep, autotools), with
# Wayland enabled this time (this is the sway rice).
if ! command -v gammastep >/dev/null 2>&1 && [ ! -x /usr/local/bin/gammastep ]; then
  log "Building gammastep from source (not packaged for this OpenMandriva release)..."
  # wayland-scanner is REQUIRED, not optional: gammastep's configure.ac does
  # PKG_CHECK_MODULES([WAYLAND], [wayland-client wayland-scanner]) and, because we
  # pass --enable-wayland explicitly, a missing scanner is a hard AC_MSG_ERROR
  # ("missing dependencies for Wayland method"), not a silent backend-disable.
  # (wayland-protocols is NOT needed - gammastep bundles its own wlr-gamma-control
  # protocol XML and configure.ac never pkg-checks for it.)
  # Built WITH the geoclue2 location provider (needs only glib/gio at build
  # time), like Fedora's package; without it, and with no lat/lon in
  # ~/.config/gammastep/config.ini, gammastep just exits at startup.
  om_build_deps make gcc glibc-devel pkgconf autoconf automake libtool gettext intltool \
    'pkgconfig(x11)' 'pkgconfig(xcb)' 'pkgconfig(xcb-randr)' 'pkgconfig(xxf86vm)' 'pkgconfig(libdrm)' \
    'pkgconfig(glib-2.0)' 'pkgconfig(gio-2.0)' 'pkgconfig(wayland-client)' 'pkgconfig(wayland-scanner)'
  OMT="$(mktemp -d)"; GLOG="${TMPDIR:-/tmp}/rice-gammastep-build.log"
  if d="$(om_fetch_tarball https://gitlab.com/chinstrap/gammastep/-/archive/v2.0.11/gammastep-v2.0.11.tar.gz "$OMT")" \
      && (cd "$d" && ./bootstrap >"$GLOG" 2>&1 \
          && ./configure --prefix=/usr/local --disable-gui --enable-wayland --enable-geoclue2 \
               --with-systemduserunitdir=no >>"$GLOG" 2>&1 \
          && make -j"$(nproc)" >>"$GLOG" 2>&1) \
      && sudo make -C "$d" install >>"$GLOG" 2>&1 \
      && [ -x /usr/local/bin/gammastep ]; then
    log "gammastep installed to /usr/local/bin."
    # The geoclue2 provider talks to the geoclue D-Bus service at runtime.
    for gc in geoclue2 geoclue; do sudo dnf install -y "$gc" >/dev/null 2>&1 && break; done
  else
    warn "gammastep build failed (full log: $GLOG) - no night-light colour shift."
  fi
  sudo rm -rf "$OMT"   # sudo install steps leave root-owned files in the tree
fi

# dunst - OpenMandriva packages dunst 1.6.1 (2021), which predates the
# placement keys and dunstctl commands this rice's generated themes rely on.
# Build the current release with Wayland enabled (sway), install to
# /usr/local, and remove the packaged 1.6.1 with plain `rpm -e` (not dnf,
# which would also autoremove libraries the new build links against).
om_dunst_ver() { dunst --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1; }
if [ "$(printf '%s\n1.7\n' "$(om_dunst_ver)" | sort -V | head -1)" != "1.7" ]; then
  log "Building dunst from source (OpenMandriva's dunst $(om_dunst_ver) is too old for this rice)..."
  # gdk-pixbuf-2.0 is a base pkg-config dep in dunst's config.mk (icon loading),
  # and WAYLAND=1 regenerates the xdg-shell/wlr-layer-shell protocol glue with
  # wayland-scanner from the wayland-protocols data dir - so all three (gdk-pixbuf,
  # wayland-protocols, wayland-scanner) are required or the make hard-fails. The
  # old list missed them. libnotify: dunst's default `make` target also builds the
  # `dunstify` helper (a notify-send clone), whose source #includes
  # <libnotify/notify.h> - without its dev headers the build dies on
  # "libnotify/notify.h: No such file or directory".
  om_build_deps make gcc glibc-devel pkgconf wayland-protocols-devel \
    'pkgconfig(dbus-1)' 'pkgconfig(wayland-client)' 'pkgconfig(wayland-cursor)' \
    'pkgconfig(wayland-scanner)' 'pkgconfig(gdk-pixbuf-2.0)' 'pkgconfig(libnotify)' \
    'pkgconfig(glib-2.0)' 'pkgconfig(gio-2.0)' 'pkgconfig(pangocairo)' 'pkgconfig(cairo)'
  DUNST_TAG=$(curl -fsSL https://api.github.com/repos/dunst-project/dunst/releases/latest 2>/dev/null \
    | grep -oE '"tag_name":[[:space:]]*"v[0-9.]+"' | grep -oE 'v[0-9.]+' || true)
  [ -z "$DUNST_TAG" ] && DUNST_TAG=v1.12.1
  # X11=0: build Wayland-ONLY (this is a niri/sway rice). dunst's default build
  # also enables X11, which drags in the x11/xinerama/xext/xrandr/xscrnsaver dev
  # packages - that's the "xscrnsaver not found" failure - and none of them are
  # needed when dunst renders through the Wayland layer-shell. Mirrors rofi's
  # -Dxcb=disabled above.
  OMT="$(mktemp -d)"; DLOG="${TMPDIR:-/tmp}/rice-dunst-build.log"
  if d="$(om_fetch_tarball "https://github.com/dunst-project/dunst/archive/refs/tags/$DUNST_TAG.tar.gz" "$OMT")" \
      && make -C "$d" CC=gcc WAYLAND=1 X11=0 SYSTEMD=0 PREFIX=/usr/local -j"$(nproc)" >"$DLOG" 2>&1 \
      && sudo make -C "$d" WAYLAND=1 X11=0 SYSTEMD=0 PREFIX=/usr/local install >>"$DLOG" 2>&1 \
      && [ -x /usr/local/bin/dunst ]; then
    rpm -q dunst >/dev/null 2>&1 && sudo rpm -e --nodeps dunst 2>/dev/null
    log "dunst installed to /usr/local/bin (the packaged 1.6.1 was removed)."
  else
    warn "dunst build failed (full log: $DLOG) - notifications fall back to the old packaged version."
  fi
  sudo rm -rf "$OMT"   # sudo install steps leave root-owned files in the tree
fi
# On a re-run the main dnf list above puts the packaged 1.6.1 back (and the
# version gate then skips the build), so drop it on every pass while the
# source build is present.
if [ -x /usr/local/bin/dunst ] && rpm -q dunst >/dev/null 2>&1; then
  sudo rpm -e --nodeps dunst 2>/dev/null || true
fi

# udiskie (USB automount + tray) - Python, from PyPI via pipx, with access to
# the system's PyGObject/GTK bindings (--system-site-packages).
if ! command -v udiskie >/dev/null 2>&1 && [ ! -x /usr/local/bin/udiskie ]; then
  log "Installing udiskie (pipx - not packaged for OpenMandriva)..."
  om_build_deps python python-ensurepip udisks python-gi \
    'typelib(Gtk) = 3.0' 'typelib(Notify)' ntfs-3g exfatprogs dosfstools
  OM_PIPX=""
  if command -v pipx >/dev/null 2>&1; then
    OM_PIPX="$(command -v pipx)"
  elif sudo curl -fsSL --retry 3 -o /usr/local/bin/pipx https://github.com/pypa/pipx/releases/latest/download/pipx.pyz 2>/dev/null \
      && sudo chmod 755 /usr/local/bin/pipx; then
    OM_PIPX=/usr/local/bin/pipx
  fi
  if [ -n "$OM_PIPX" ] \
      && sudo env PATH="/usr/local/bin:$PATH" "$OM_PIPX" install --global --system-site-packages udiskie >/dev/null 2>&1 \
      && [ -x /usr/local/bin/udiskie ]; then
    log "udiskie installed to /usr/local/bin."
  else
    warn "udiskie install failed - USB drives won't be automounted."
  fi
fi

# wdisplays (the Wayland/wlroots display GUI, the ARandR replacement wired to
# the app menu's "Display Settings") - OpenMandriva may not package it, so
# build it from source (meson/ninja, GTK3 + libepoxy) when it's missing.
# wlr-randr (CLI) and ~/.local/bin/arrange-displays.sh (Mod+Shift+o) manage
# monitors without it, so this is best-effort like the rest of section 1a.
if ! command -v wdisplays >/dev/null 2>&1 && [ ! -x /usr/local/bin/wdisplays ]; then
  log "Building wdisplays from source (not packaged for this OpenMandriva release)..."
  om_build_deps meson ninja gcc glibc-devel pkgconf \
    'pkgconfig(gtk+-3.0)' 'pkgconfig(epoxy)' 'pkgconfig(wayland-client)' \
    'pkgconfig(wayland-cursor)' 'pkgconfig(wayland-protocols)' 'pkgconfig(wayland-scanner)'
  OMT="$(mktemp -d)"
  if d="$(om_fetch_tarball https://github.com/artizirk/wdisplays/archive/refs/heads/master.tar.gz "$OMT")" \
      && meson setup "$OMT/build" "$d" --buildtype release --prefix /usr/local >/dev/null 2>&1 \
      && ninja -C "$OMT/build" >/dev/null 2>&1 \
      && sudo ninja -C "$OMT/build" install >/dev/null 2>&1 \
      && [ -x /usr/local/bin/wdisplays ]; then
    log "wdisplays installed to /usr/local/bin."
  else
    warn "wdisplays build failed - use wlr-randr (CLI) or Mod+Shift+o (arrange-displays) for monitor management."
  fi
  sudo rm -rf "$OMT"   # sudo install steps leave root-owned files in the tree
fi

# ----------------------------------------------------------------------------
# 2. Nerd Font (JetBrainsMono) — OpenMandriva ships the patched font
#    (fonts-ttf-nerd-jetbrains-mono), so this section usually skips itself
# ----------------------------------------------------------------------------
if [ ! -d "$FONTS/JetBrainsMonoNerd" ]; then
  log "Downloading JetBrainsMono Nerd Font..."
  TMPZIP="$(mktemp --suffix=.zip)"
  # Best-effort: under set -e, an unguarded curl failure here (flaky network,
  # GitHub rate limit, renamed release asset) would abort the WHOLE script
  # before any sway/waybar/rofi/dunst/kitty config below ever gets
  # written - the font is cosmetic, it shouldn't be able to take those down.
  if curl -fLo "$TMPZIP" \
      "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip" 2>/dev/null; then
    mkdir -p "$FONTS/JetBrainsMonoNerd"
    unzip -o "$TMPZIP" -d "$FONTS/JetBrainsMonoNerd" >/dev/null
    fc-cache -f "$FONTS/JetBrainsMonoNerd"
  else
    warn "Nerd Font download failed (network issue?) - configs below still reference 'JetBrainsMono Nerd Font'; install it manually later or edit the font name in ~/.config/{sway,rofi,kitty}."
  fi
  rm -f "$TMPZIP"
else
  log "JetBrainsMono Nerd Font already present, skipping download."
fi
# The Soft bar themes are set in Red Hat Text. Optional: without it they fall
# back to Inter / JetBrainsMono.
fc-list 2>/dev/null | grep "Red Hat Text" >/dev/null \
  || sudo dnf install -y redhat-text-fonts >/dev/null 2>&1 \
  || warn "Red Hat Text font not available - the Soft bar themes use a fallback font."

# ----------------------------------------------------------------------------
# 4. Sway config
# ----------------------------------------------------------------------------
log "Writing Sway config..."
mkdir -p "$CONF/sway"
cat > "$CONF/sway/config" <<'SWAY_EOF'
set $mod Mod4
font pango:JetBrainsMono Nerd Font 10

# gaps
gaps inner 8
gaps outer 2
default_border pixel 2
default_floating_border pixel 2
hide_edge_borders none

# Catppuccin Mocha border colors
# class                 border   bground  text     indicator child_border
client.focused          #cba6f7  #1e1e2e  #cdd6f4  #cba6f7   #cba6f7
client.unfocused        #313244  #1e1e2e  #6c7086  #313244   #313244
client.focused_inactive #45475a  #1e1e2e  #a6adc8  #45475a   #45475a
client.urgent           #f38ba8  #1e1e2e  #f38ba8  #f38ba8   #f38ba8

# Per-theme border colors: waybar-theme.sh writes the active theme's client.*
# palette here on every switch. A missing file is a silent no-op (the colors
# above stay in effect), so this is safe before the first theme switch.
include ~/.config/sway/current-borders.conf

floating_modifier $mod

# --- input ---
# numlock on at login; set your own layout here.
input type:keyboard {
    xkb_numlock enabled
    # @@XKB_LAYOUT@@ is filled from the system layout (localectl) at install time.
    xkb_layout "@@XKB_LAYOUT@@"
}
# Cursor theme on the desktop and in every app. The include file is
# rewritten live by cursor-theme.sh on every switch; Adwaita/24 here is
# filled in by the installer from the cursor theme it installs.
include ~/.config/sway/cursor-theme.conf

# --- window rules ---
# Keep a visible 2px border on every window regardless of what the app asks
# for (Electron/CSD apps self-decorate). app_id covers native Wayland clients,
# class covers XWayland ones.
for_window [app_id=".*"] border pixel 2
for_window [class=".*"] border pixel 2
# Make every window a touch transparent. Sway applies opacity to the whole
# window and ON TOP OF the app's own alpha, so kitty (background_opacity 0.90 in
# the HANCORE theme) ends up a hair more see-through than the rest. Keep it high
# (0.95-0.98) so text stays crisp; sway has no blur, so lower = raw wallpaper
# shows through. Mirrors the niri rice's catch-all window-rule opacity.
for_window [app_id=".*"] opacity 0.95
for_window [class=".*"] opacity 0.95
# Chromium/Electron apps (VSCode, Vivaldi, ...) paint a FULLY OPAQUE buffer, so the
# blanket opacity above can't reveal the wallpaper - it only washes them with the
# color drawn behind, an accent/pink tint. Force them back to opaque. Add other
# app-ids/classes here if they show the tint.
for_window [app_id="^(com\.microsoft\.VSCode|vivaldi.*)$"] opacity 1.0
for_window [class="^([Cc]ode|[Vv]ivaldi.*)$"] opacity 1.0
# Settings-style dialogs: float + center + shrink. Native Wayland clients
# report app_id; XWayland clients (Electron/Chromium app-mode) report class, so
# the AI/web-app windows are matched on both to be safe.
for_window [app_id="nm-connection-editor"] floating enable, resize set 550 450, move position center
for_window [app_id="wdisplays"] floating enable, resize set 900 600, move position center
for_window [app_id="com.gabm.satty"] floating enable, resize set 1000 700, move position center
# Greenshot editor - native Avalonia app (app_id/class "greenshot", X11 backend
# so class covers XWayland). Float it, fixed 70% of the output, centered (region
# capture uses screencopy, not a window, so this only affects editor/settings).
# Pair with greenshot.ini [Editor] MatchSizeToCapture=False so the editor keeps
# this size and zooms the capture to fit instead of matching the screenshot.
for_window [app_id="greenshot"] floating enable, resize set 70 ppt 70 ppt, move position center
for_window [class="greenshot"] floating enable, resize set 70 ppt 70 ppt, move position center
for_window [app_id="blueman-manager"] floating enable, resize set 500 400, move position center
for_window [app_id="(com.github.hluk.copyq|copyq)"] floating enable, resize set 450 500, move position center
for_window [class="copyq"] floating enable, resize set 450 500, move position center
# cliamp music player scratchpad (mark on its OWN line - a chained `mark`
# silently never applies (confirmed to carry over).
for_window [app_id="Cliamp"] floating enable, resize set 700 500, move position center
for_window [app_id="Cliamp"] mark cliamp-scratch
for_window [app_id="CliampSetup"] fullscreen enable
# Polkit authentication dialogs (lxqt-policykit-agent): on X11 these are
# dialog-type windows that float small automatically (i3); Wayland has
# no window type, so float them here - e.g. "Authenticate to unlock
# 1Password" after the screensaver locks the vault.
for_window [app_id="lxqt-policykit-agent"] floating enable, move position center
# Generic dialog handling for XWayland apps: they still carry the X11
# window-type property that i3 auto-floated on; match it here. Native
# Wayland apps have no window type (only a parent), so windows like
# LibreOffice's CSV import dialog need their own rules if they bother.
for_window [shell="xwayland" window_type="dialog"] floating enable
for_window [shell="xwayland" window_type="utility"] floating enable
for_window [app_id="AIVibe"] floating enable, resize set 900 650, move position center
for_window [app_id="AIVibe"] mark ai-window-scratch
for_window [app_id="AppMenuTask"] floating enable, resize set 600 400, move position center
# Desktop Theme picker (waybar-theme-picker.py), wide enough for a full bar preview
for_window [app_id="^rice\.ThemePicker$"] floating enable, resize set 1280 760, move position center
for_window [app_id="SpeedTest"] floating enable, resize set 780 560, move position center
for_window [app_id="KeybindingsHelp"] floating enable, resize set 950 850, move position center
for_window [app_id="UpdatesTask"] floating enable, resize set 1000 550, move position center
for_window [app_id="WeatherFloat"] floating enable, resize set 780 560, move position center  # same as SpeedTest

# A window opened via an xdg-activation token (clicking a link that opens
# a new tab/window on ANOTHER workspace, chat notifications, etc.) flags
# that workspace URGENT instead of stealing focus - waybar's
# sway/workspaces module then highlights the workspace number on the bar
# (accent pill, via the installer-appended workspace-state CSS), and the
# window border takes the client.urgent color above.
focus_on_window_activation urgent
for_window [app_id="org.gnome.Calendar"] floating enable, resize set 700 550, move position center
for_window [app_id="system-config-printer"] floating enable, resize set 750 550, move position center
for_window [class="System-config-printer.py"] floating enable, resize set 750 550, move position center
for_window [app_id="(org.pulseaudio.pavucontrol|pavucontrol)"] floating enable, resize set 1100 650, move position center
for_window [app_id="qalculate-gtk"] floating enable, resize set 480 620, move position center
# Claude Desktop (Electron) - app_id under native Wayland, class under XWayland.
for_window [app_id="(com.anthropic.Claude|claude)"] floating enable, resize set 1200 850, move position center
for_window [app_id="(com.anthropic.Claude|claude)"] mark claude-desktop-scratch
for_window [class="com.anthropic.Claude"] floating enable, resize set 1200 850, move position center
for_window [class="com.anthropic.Claude"] mark claude-desktop-scratch
# Mistral Vibe: the official Vibe Desktop app (app_id ai.mistral.lechat.desktop),
# or until it is installed chat.mistral.ai in a Chromium app-mode window (class MistralVibe)
for_window [app_id="^ai\.mistral\.lechat\.desktop$"] floating enable, resize set 1200 850, move position center
for_window [app_id="^ai\.mistral\.lechat\.desktop$"] mark mistral-vibe-scratch
for_window [class="^ai\.mistral\.lechat\.desktop$"] floating enable, resize set 1200 850, move position center
for_window [class="^ai\.mistral\.lechat\.desktop$"] mark mistral-vibe-scratch
for_window [app_id="MistralVibe"] floating enable, resize set 1200 850, move position center
for_window [app_id="MistralVibe"] mark mistral-vibe-scratch
for_window [class="MistralVibe"] floating enable, resize set 1200 850, move position center
for_window [class="MistralVibe"] mark mistral-vibe-scratch
for_window [app_id="Screensaver"] fullscreen enable

# --- launch ---
bindsym $mod+Return exec kitty
bindsym $mod+space exec ~/.local/bin/fresh-env rofi -show drun -theme ~/.config/rofi/current.rasi
bindsym $mod+shift+space exec ~/.local/bin/fresh-env rofi -show run -theme ~/.config/rofi/current.rasi
bindsym $mod+e exec ~/.local/bin/fresh-env ~/.local/bin/strata-files
# Wayland wallpaper picker (azote is nitrogen's Wayland-native equivalent;
# falls back to the rice's own rofi picker if azote isn't installed).
bindsym $mod+shift+w exec ~/.local/bin/fresh-env ~/.local/bin/wallpaper-picker.sh
bindsym $mod+Shift+o exec ~/.local/bin/arrange-displays.sh
bindsym $mod+p exec ~/.local/bin/fresh-env system-config-printer
bindsym $mod+c exec ~/.local/bin/caffeine-toggle.sh
bindsym $mod+n exec ~/.local/bin/dnd-toggle.sh
bindsym $mod+Escape exec ~/.local/bin/lock.sh --screensaver
# Set the idle screensaver/lock timeout (rofi picker; 0 = never).
bindsym $mod+shift+Escape exec ~/.local/bin/set-screensaver-timeout.sh
bindsym $mod+shift+q kill
bindsym $mod+shift+c reload
bindsym $mod+shift+r reload
bindsym $mod+shift+e exec swaynag -t warning -m 'Exit sway?' -B 'Yes' 'swaymsg exit'

# --- lock / screenshot / power ---
bindsym $mod+l exec ~/.local/bin/lock.sh
bindsym $mod+shift+p exec ~/.local/bin/fresh-env ~/.local/bin/powermenu.sh
# grim + slurp replace flameshot gui (region select -> save + copy).
bindsym Print exec ~/.local/bin/fresh-env ~/.local/bin/screenshot.sh

# --- colorpicker (grab any on-screen pixel's color as hex) ---
bindsym $mod+shift+g exec ~/.local/bin/colorpicker.sh

# --- clipboard history (copyq) ---
bindsym $mod+shift+v exec copyq toggle

# --- music (cliamp) ---
bindsym $mod+m exec ~/.local/bin/cliamp-toggle.sh
bindsym $mod+shift+m exec ~/.local/bin/cliamp-setup.sh

# --- AI window (Mistral Vibe CLI, `vibe`) ---
bindsym $mod+a exec ~/.local/bin/ai-window-toggle.sh

# --- keybinding help ---
bindsym $mod+i exec kitty --class KeybindingsHelp -e ~/.local/bin/keybindings-help.sh

# --- app menu (rofi utility menu) ---
# Mod1 (= Alt); "Mod1" and "alt" are both fine in sway.
bindsym $mod+Mod1+space exec ~/.local/bin/app-menu.sh

# --- volume / brightness / media ---
bindsym XF86AudioRaiseVolume exec ~/.local/bin/osd-volume.sh up
bindsym XF86AudioLowerVolume exec ~/.local/bin/osd-volume.sh down
bindsym XF86AudioMute exec ~/.local/bin/osd-volume.sh mute
bindsym XF86MonBrightnessUp exec ~/.local/bin/osd-brightness.sh up
bindsym XF86MonBrightnessDown exec ~/.local/bin/osd-brightness.sh down
bindsym XF86AudioPlay exec playerctl play-pause
bindsym XF86AudioNext exec playerctl next
bindsym XF86AudioPrev exec playerctl previous

# --- AI assistant key ---
# Copilot/AI key: Wayland reports it as Super+Shift+F23 (Microsoft Copilot-key
# standard); XF86Assistant was the X11 keysym. Bind both for portability.
bindsym $mod+Shift+F23 exec ~/.local/bin/claude-desktop-toggle.sh
bindsym $mod+shift+XF86Assistant exec ~/.local/bin/claude-desktop-toggle.sh
bindsym $mod+shift+a exec ~/.local/bin/mistral-vibe-toggle.sh

# --- focus / movement ---
bindsym $mod+h focus left
bindsym $mod+j focus down
bindsym $mod+k focus up
bindsym $mod+semicolon focus right
bindsym $mod+shift+h move left
bindsym $mod+shift+j move down
bindsym $mod+shift+k move up
bindsym $mod+shift+semicolon move right

# --- multi-monitor ---
bindsym $mod+ctrl+h focus output left
bindsym $mod+ctrl+l focus output right
bindsym $mod+ctrl+shift+h move workspace to output left
bindsym $mod+ctrl+shift+l move workspace to output right

# --- split / layout ---
bindsym $mod+v split v
bindsym $mod+b split h
bindsym $mod+t layout toggle split
bindsym $mod+f fullscreen toggle
bindsym $mod+shift+f floating toggle
bindsym $mod+ctrl+space focus mode_toggle

# --- workspaces ---
# Pin workspaces to outputs for predictable multi-monitor placement - uncomment
# and edit to match `swaymsg -t get_outputs` names (eDP-1/HDMI-A-1/DP-1), e.g.:
#   workspace 1 output eDP-1
#   workspace 4 output HDMI-A-1
#   workspace 7 output DP-1
bindsym $mod+1 workspace number 1
bindsym $mod+2 workspace number 2
bindsym $mod+3 workspace number 3
bindsym $mod+4 workspace number 4
bindsym $mod+5 workspace number 5
bindsym $mod+6 workspace number 6
bindsym $mod+7 workspace number 7
bindsym $mod+8 workspace number 8
bindsym $mod+9 workspace number 9
bindsym $mod+shift+1 move container to workspace number 1
bindsym $mod+shift+2 move container to workspace number 2
bindsym $mod+shift+3 move container to workspace number 3
bindsym $mod+shift+4 move container to workspace number 4
bindsym $mod+shift+5 move container to workspace number 5
bindsym $mod+shift+6 move container to workspace number 6
bindsym $mod+shift+7 move container to workspace number 7
bindsym $mod+shift+8 move container to workspace number 8
bindsym $mod+shift+9 move container to workspace number 9

# --- resize ---
mode "resize" {
    bindsym h resize shrink width 10px
    bindsym j resize grow height 10px
    bindsym k resize shrink height 10px
    bindsym l resize grow width 10px
    bindsym Return mode "default"
    bindsym Escape mode "default"
}
bindsym $mod+r mode "resize"

# --- autostart ---
# sway imports its own environment into the systemd --user / D-Bus activation
# environment, but do it explicitly too so late-started user services see
# WAYLAND_DISPLAY (keeps xdg-desktop-portal, etc. working).
exec dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP=sway
# xdg-desktop-portal + the wlr and gtk backends (file pickers, screenshots).
# wlr handles screencast/screenshot on wlroots; gtk handles the file chooser.
exec sh -c 'busctl --user status org.freedesktop.portal.Desktop >/dev/null 2>&1 || systemd-run --user --unit=xdg-desktop-portal-manual --collect /usr/libexec/xdg-desktop-portal'
exec sh -c 'busctl --user status org.freedesktop.impl.portal.desktop.wlr >/dev/null 2>&1 || systemd-run --user --unit=xdg-desktop-portal-wlr-manual --collect /usr/libexec/xdg-desktop-portal-wlr'
exec sh -c 'busctl --user status org.freedesktop.impl.portal.desktop.gtk >/dev/null 2>&1 || systemd-run --user --unit=xdg-desktop-portal-gtk-manual --collect /usr/libexec/xdg-desktop-portal-gtk'
# Bar: waybar, one per output, with kill-before-relaunch (see the script).
exec_always ~/.local/bin/waybar-launch.sh
# Wallpaper: swaybg restoring the saved pick (replaces nitrogen --restore).
exec_always ~/.local/bin/swaybg-restore.sh
# No picom (sway composites natively) and no snixembed (waybar has a native
# SNI tray) - both dropped.
exec ~/.local/bin/blueman-applet-guard.sh
exec /usr/libexec/lxqt-policykit-agent
exec copyq
exec udiskie --tray
exec gammastep
# dunst is this rice's notification daemon. Some distros (OpenMandriva) pull in
# mako as a dependency and autostart it; mako and dunst both try to own the
# org.freedesktop.Notifications bus (only one can), so if mako wins, dunst exits
# and notifications show unthemed + never auto-close. Mask+kill mako first
# (reversible: systemctl --user unmask mako), then start dunst.
exec sh -c 'systemctl --user mask --now mako.service 2>/dev/null; pkill -x mako 2>/dev/null; pgrep -x dunst >/dev/null || dunst'
exec sh -c 'pgrep -x playerctld >/dev/null || playerctld'
exec ~/.local/bin/calendar-reminder-daemon-launch.sh
exec ~/.local/bin/battwatch.sh
# Hayabune (the optional Gmail + Calendar app) starts hidden, so new-mail
# notifications and the bar module work from login. Does nothing unless it's
# installed and signed in, with "when closed" left at "keep running".
exec sh -c '[ -x ~/.local/bin/hayabune ] && ~/.local/bin/hayabune --background'
# OpenMandriva doesn't ship dex-autostart, so use systemd's built-in
# systemd-xdg-autostart-generator instead (parses ~/.config/autostart and
# /etc/xdg/autostart .desktop files, respecting OnlyShowIn/NotShowIn).
# xdg-desktop-autostart.target refuses a manual start, so ~/.local/bin/xdg-autostart.sh
# starts the generator's units directly (see the installer's xdg-autostart.sh block).
exec ~/.local/bin/xdg-autostart.sh sway
exec ~/.local/bin/fix-mx-scroll.sh
# Idle/lock: swayidle replaces the xss-lock + xset s/dpms stack. Screensaver +
# lock at 20min; display off at 50min (strictly later, screensaver first);
# lock before sleep. Kept in a script so the timeouts are easy to tune.
exec_always ~/.local/bin/swayidle-launch.sh
SWAY_EOF
__xkb="$(localectl status 2>/dev/null | sed -n 's/.*X11 Layout: *//p' | head -1 || true)"
sed -i "s/@@XKB_LAYOUT@@/${__xkb:-us}/" "$CONF/sway/config"
printf 'seat seat0 xcursor_theme %s 24\n' "$CURSOR_THEME_NAME" > "$CONF/sway/cursor-theme.conf"

# Greenshot editor: keep a FIXED editor window and zoom the capture down to fit
# it, instead of resizing the window to match the screenshot. This pairs with the
# 70% floating for_window rule above; without it the editor grows to the capture
# size and spills off-screen. Idempotent: set the key, creating the file /
# [Editor] section if greenshot hasn't written its config yet (greenshot
# preserves existing keys on first run).
GS_INI="$CONF/greenshot/greenshot.ini"
mkdir -p "$(dirname "$GS_INI")"
if [ -f "$GS_INI" ]; then
  if grep -q '^MatchSizeToCapture=' "$GS_INI"; then
    sed -i 's/^MatchSizeToCapture=.*/MatchSizeToCapture=False/' "$GS_INI"
  elif grep -q '^\[Editor\]' "$GS_INI"; then
    sed -i '/^\[Editor\]/a MatchSizeToCapture=False' "$GS_INI"
  else
    printf '\n[Editor]\nMatchSizeToCapture=False\n' >> "$GS_INI"
  fi
else
  printf '[Editor]\nMatchSizeToCapture=False\n' > "$GS_INI"
fi
log "Greenshot editor: fixed-size window + zoom-to-fit (MatchSizeToCapture=False)."

# ----------------------------------------------------------------------------
# 5. picom
# ----------------------------------------------------------------------------
log "Writing picom config..."
mkdir -p "$CONF/picom"

# ----------------------------------------------------------------------------
# 6. Desktop theme collection - HANCORE-linux/waybar-themes
# ----------------------------------------------------------------------------
# This replaces the old embedded Catppuccin/polybar-port collection: the
# bar themes now come from github.com/HANCORE-linux/waybar-themes (MIT),
# fetched at install time and adapted from their Omarchy/Hyprland home to
# plain Sway:
#   - hyprland/workspaces + hyprland/window -> sway/*; modules with no
#     equivalent here (omarchy logo, voxtype voice typing, the
#     $OMARCHY_PATH indicators, pacman update checker, gpu-usage) drop out
#   - omarchy-*/hyprctl/hyprpicker/alacritty/ghostty/wttrbar commands are
#     rewritten to this rice's own tools (app-menu, powermenu, wifi-menu,
#     colorpicker, osd-volume, caffeine/dnd toggles, software-update,
#     kitty, swaymsg) plus three shims written below (~/.local/bin)
#   - 85 of the styles @import ../omarchy/current/theme/waybar.css for
#     @background/@foreground/@transparent - hancore-theme-gen.py derives
#     a palette from each theme's own CSS and writes both that import
#     target and everything else the rice's switcher applies per theme:
#     rofi (.rasi + powermenu), kitty, dunst, starship and sway border
#     fragments, at the same paths the old collection used, so
#     ~/.local/bin/waybar-theme.sh switches the whole desktop per pick
#     exactly as before
#   - a [colors] ini per theme feeds the repo's GTK/Neovim/VS Code
#     generators (section 15); the clock module gets the old rice's
#     matching-GTK gnome-calendar click back
# The first theme (sorted) is seeded as active everywhere.
if [ "$CLEAN_THEMES" = "1" ]; then
  log "Cleaning out existing desktop themes (waybar/rofi/kitty/dunst/starship/borders/nvim/GTK)..."
  rm -rf "$CONF/waybar/themes" "$CONF/rofi/themes" "$CONF/kitty/themes" \
         "$CONF/dunst/themes" "$CONF/starship/themes" "$CONF/sway/themes" \
         "$CONF/polybar/themes"
  rm -f "$CONF/rofi/current.rasi" "$CONF/rofi/current-powermenu.rasi" \
         "$CONF/kitty/current.conf" "$CONF/dunst/dunstrc" \
         "$CONF/sway/current-borders.conf" "$CONF/starship.toml" \
         "$CONF/waybar/current-theme-name"
  if [ -d "$HOME/.themes" ]; then
    find "$HOME/.themes" -mindepth 1 -maxdepth 1 -type d -name 'Rice-*' -exec rm -rf {} + 2>/dev/null || true
  fi
  if [ -d "$CONF/nvim/colors" ]; then
    find "$CONF/nvim/colors" -maxdepth 1 -name 'rice-*.lua' -delete 2>/dev/null || true
  fi
  log "Old themes removed."
fi

log "Fetching HANCORE waybar themes (github.com/HANCORE-linux/waybar-themes)..."
HANCORE_TMP="$(mktemp -d)"
if git clone --depth 1 -q https://github.com/HANCORE-linux/waybar-themes.git "$HANCORE_TMP"; then
  log "Adapting themes for Sway + generating matching rofi/kitty/dunst/starship/border themes..."
  cat > "$HANCORE_TMP/hancore-theme-gen.py" <<'HANCOREGEN_EOF'
#!/usr/bin/env python3
"""Adapt HANCORE-linux/waybar-themes to this rice's Sway setup.

For each theme dir in the clone's config/ (excluding "test"):
  1. Parse config.jsonc (JSONC: //- and /**/-comments, trailing commas,
     BOM/NUL bytes, multi-line escaped strings).
  2. Adapt it: hyprland/* modules -> sway/*, drop modules with no
     equivalent here (omarchy logo, voxtype, the $OMARCHY_PATH
     indicators, pacman updates, gpu-usage), rewrite omarchy-*/hyprctl/
     alacritty/ghostty/wttrbar/hyprpicker commands to this rice's own
     tools (shims live in ~/.local/bin), repoint bundled-script exec
     paths at the theme's own install dir, and give the clock a matching
     GTK gnome-calendar click like the old rice's bars had.
  3. Extract a role palette from style.css (+ locally-imported css like
     rose-pine.css + the config's calendar spans) by classifying every
     color against the 26 canonical Catppuccin Mocha roles in HLS space
     (same algorithm as the repo's generate-gtk-themes.py), falling back
     to canonical Mocha for roles a theme doesn't define.
  4. Write, into $DEST (an install root - normally $HOME):
       .config/waybar/themes/<n>/{config.jsonc,style.css,palette.css,+bundled scripts}
       .config/rofi/themes/<n>.rasi + <n>-powermenu.rasi
       .config/kitty/themes/<n>.conf
       .config/dunst/themes/<n>.dunstrc
       .config/starship/themes/<n>.toml
       .config/sway/themes/<n>.conf           (sway client.* borders)
       .config/polybar/themes/<n>.ini       ([colors] block - feeds the
         repo's generate-gtk/nvim/vscode-themes.py, exactly like the old
         rice's own themes)
     and seed the first theme (sorted) as the active one everywhere the
     switcher (~/.local/bin/waybar-theme.sh) looks for "current" files,
     including the Omarchy-format palette import at
     .config/omarchy/current/theme/waybar.css that 85 of the styles
     @import for @background/@foreground/@transparent.

Never aborts the whole run on one bad theme: each theme is wrapped, a
parse/rewrite failure just logs a skip line.

Usage: hancore-theme-gen.py <hancore-clone-dir> <dest-home>
"""
import colorsys
import json
import os
import pathlib
import re
import shutil
import sys

CLONE = pathlib.Path(sys.argv[1]).resolve()
DEST = pathlib.Path(sys.argv[2]).resolve()
CONF = DEST / ".config"

# ---------------------------------------------------------------- palette --
CANONICAL_MOCHA = {
    "rosewater": "#f5e0dc", "flamingo": "#f2cdcd", "pink": "#f5c2e7", "mauve": "#cba6f7",
    "red": "#f38ba8", "maroon": "#eba0ac", "peach": "#fab387", "yellow": "#f9e2af",
    "green": "#a6e3a1", "teal": "#94e2d5", "sky": "#89dceb", "sapphire": "#74c7ec",
    "blue": "#89b4fa", "lavender": "#b4befe", "text": "#cdd6f4", "subtext1": "#bac2de",
    "subtext0": "#a6adc8", "overlay2": "#9399b2", "overlay1": "#7f849c", "overlay0": "#6c7086",
    "surface2": "#585b70", "surface1": "#45475a", "surface0": "#313244", "base": "#1e1e2e",
    "mantle": "#181825", "crust": "#11111b",
}
NEUTRAL_ROLES = {
    "text", "subtext1", "subtext0", "overlay2", "overlay1", "overlay0",
    "surface2", "surface1", "surface0", "base", "mantle", "crust",
}


def hex_to_rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def hex_to_hls(h):
    r, g, b = (c / 255.0 for c in hex_to_rgb(h))
    return colorsys.rgb_to_hls(r, g, b)


def hue_dist(h1, h2):
    d = abs(h1 - h2) % 1.0
    return min(d, 1.0 - d)


_CANON = {role: hex_to_hls(v) for role, v in CANONICAL_MOCHA.items()}
_REVC = {v.lower(): k for k, v in CANONICAL_MOCHA.items()}


def classify(hexval):
    """Closest canonical Mocha role for a color (hue for chromatic,
    lightness-only among the neutral ramp for near-gray)."""
    hexval = hexval.lower()
    if hexval in _REVC:
        return _REVC[hexval]
    h, l, s = hex_to_hls(hexval)
    achromatic = s < 0.15
    best = None
    for role, (ch, cl, cs) in _CANON.items():
        if achromatic and role not in NEUTRAL_ROLES:
            continue
        dist = (abs(l - cl) if achromatic else
                hue_dist(h, ch) * 4.0 + abs(l - cl) + abs(s - cs) * 0.8)
        if best is None or dist < best[0]:
            best = (dist, role)
    return best[1]


def luminance(hexval):
    r, g, b = (c / 255.0 for c in hex_to_rgb(hexval))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def collect_colors(text, weight, acc):
    """Accumulate #hex/#rrggbbaa/rgb()/rgba() colors with a weight."""
    for m in re.findall(r"#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?", text):
        acc[m[:7].lower()] = acc.get(m[:7].lower(), 0) + weight
    for r, g, b in re.findall(r"rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)", text):
        h = "#{:02x}{:02x}{:02x}".format(int(r), int(g), int(b))
        acc[h] = acc.get(h, 0) + weight


def extract_palette(css_text, imported_texts, config_text):
    """Role -> resolved color for one theme."""
    acc = {}
    # @define-color values matter more (they're the theme's own vocabulary)
    defines = re.findall(r"@define-color\s+[\w-]+\s+(#[0-9a-fA-F]{6})", css_text)
    for d in defines:
        acc[d.lower()] = acc.get(d.lower(), 0) + 5
    collect_colors(css_text, 1, acc)
    for t in imported_texts:
        collect_colors(t, 4, acc)  # rose-pine.css etc. ARE the palette
    collect_colors(config_text, 1, acc)

    by_role = {}
    for hexval, w in acc.items():
        by_role.setdefault(classify(hexval), []).append((w, hexval))

    def pick(role, prefer_saturated=True):
        cands = by_role.get(role)
        if not cands:
            return CANONICAL_MOCHA[role]
        key = (lambda wh: (wh[0], hex_to_hls(wh[1])[2] if prefer_saturated else -hex_to_hls(wh[1])[2]))
        return max(cands, key=key)[1]

    # Neutrals: prefer the most prominent (frequent) representative.
    base = pick("base", prefer_saturated=False)
    mantle = pick("mantle", prefer_saturated=False)
    # Sensible ordering: mantle should be at least as dark as base.
    if luminance(mantle) > luminance(base):
        base, mantle = mantle, base
    text = pick("text", prefer_saturated=False)
    subtext = pick("subtext0", prefer_saturated=False)

    dark = luminance(base) < 0.5
    if dark:
        # Defensive contrast floor: some themes' CSS yields no light
        # neutral at all, and a dark-on-dark palette.css makes every
        # @fg-drawn label invisible except on hover (hover styles
        # invert colors). Guarantee readable text no matter what.
        if luminance(text) < luminance(base) + 0.3:
            lights = [h for h, w in acc.items()
                      if luminance(h) > luminance(base) + 0.3]
            text = max(lights, key=lambda h: acc[h]) if lights else CANONICAL_MOCHA["text"]
        if luminance(subtext) > luminance(text):
            subtext = text
    else:
        if luminance(text) > luminance(base) - 0.3:
            darks = [h for h, w in acc.items()
                     if luminance(h) < luminance(base) - 0.3]
            text = max(darks, key=lambda h: acc[h]) if darks else CANONICAL_MOCHA["crust"]
        if luminance(subtext) < luminance(text):
            subtext = text

    palette = {
        "base": base,
        "mantle": mantle,
        "surface0": pick("surface0", prefer_saturated=False),
        "surface1": pick("surface1", prefer_saturated=False),
        "surface2": pick("surface2", prefer_saturated=False),
        "text": text,
        "subtext": subtext,
        "red": pick("red"),
        "green": pick("green"),
        "yellow": pick("yellow"),
        "blue": pick("blue"),
        "cyan": pick("teal"),
        "teal": pick("teal"),
        "orange": pick("peach"),
        "pink": pick("pink"),
        "lavender": pick("lavender"),
    }
    # accent = the theme's own most prominent saturated color (frequency-
    # weighted), so rofi/kitty/dunst/borders/GTK all follow the accent the
    # bar actually shows - NOT a hardcoded mauve. Colors too close to the
    # base/foreground neutrals are skipped; themes that define no colors
    # of their own keep the canonical Mocha accent (their whole palette
    # IS Mocha then).
    best = None
    for hexval, w in acc.items():
        h, l, s = hex_to_hls(hexval)
        if s < 0.25:
            continue  # neutral ramp, not an accent
        if abs(luminance(hexval) - luminance(base)) < 0.12:
            continue  # too close to the background to read as an accent
        if abs(luminance(hexval) - luminance(text)) < 0.12:
            continue
        key = (w, s)
        if best is None or key > best[0]:
            best = (key, hexval)
    palette["accent"] = best[1] if best else CANONICAL_MOCHA["mauve"]
    return palette, dark, by_role


# ------------------------------------------------------------------ jsonc --
def strip_jsonc(text):
    """Remove //- and /**/-comments (string-aware) and trailing commas,
    plus any BOM/NUL garbage, so json.loads can parse config.jsonc."""
    text = text.replace("\x00", "").lstrip("﻿")
    out = []
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c == '"':
            j = i + 1
            while j < n:
                if text[j] == "\\":
                    j += 2
                    continue
                if text[j] == '"':
                    break
                j += 1
            out.append(text[i:j + 1])
            i = j + 1
            continue
        if c == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                i += 1
            continue
        if c == "/" and i + 1 < n and text[i + 1] == "*":
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                i += 1
            i += 2
            continue
        out.append(c)
        i += 1
    cleaned = "".join(out)
    # trailing commas before ] or }
    cleaned = re.sub(r",(\s*[}\]])", r"\1", cleaned)
    return cleaned


# ----------------------------------------------------------- config adapt --
DROP_MODULES = {
    "custom/omarchy",                       # omarchy logo font glyph + menu
    "custom/voxtype",                       # voice typing (no equivalent)
    "custom/idle-indicator",                # $OMARCHY_PATH indicator script
    "custom/screenrecording-indicator",
    "custom/updatespacman",                 # Arch-only pacman checker
    "custom/gpu-usage",                     # gpu-usage-waybar not packaged
}

RENAME_MODULES = {
    "hyprland/workspaces": "sway/workspaces",
    "hyprland/window": "sway/window",
}

CMD_REWRITES = [
    (re.compile(r"^omarchy-menu power$"), "~/.local/bin/powermenu.sh"),
    (re.compile(r"^omarchy-menu( system)?$"), "~/.local/bin/app-menu.sh"),
    # (wiremix is left to its own rule below - the first matching rule wins)
    (re.compile(r"^omarchy-launch-or-focus-tui (?!wiremix$)(\S+)$"), r"kitty -e \1"),
    (re.compile(r"^omarchy-launch-floating-terminal-with-presentation omarchy-update$"),
     "~/.local/bin/software-update.sh"),
    (re.compile(r"^omarchy-launch-floating-terminal-with-presentation .*$"), "true"),
    (re.compile(r"^omarchy-launch-wifi$"), "~/.local/bin/wifi-menu.sh"),
    (re.compile(r"^omarchy-launch-bluetooth$"), "blueman-manager"),
    (re.compile(r"^omarchy-launch-audio$"), "pavucontrol"),
    (re.compile(r"^omarchy-toggle-idle$"), "~/.local/bin/caffeine-toggle.sh"),
    (re.compile(r"^omarchy-toggle-notification-silencing$"), "~/.local/bin/dnd-toggle.sh"),
    (re.compile(r"^omarchy-update-available$"), "~/.local/bin/hancore-update-check"),
    (re.compile(r"^omarchy-theme-current$"), "cat ~/.config/waybar/current-theme-name"),
    (re.compile(r"^omarchy-theme-set( \S+)?$"), "~/.local/bin/waybar-theme.sh"),
    (re.compile(r"^omarchy-battery-status$"), "~/.local/bin/hancore-battery-status"),
    (re.compile(r'^notify-send -u low "\$\(omarchy-battery-status\)"$'),
     'notify-send -u low "$(~/.local/bin/hancore-battery-status)"'),
    (re.compile(r"^omarchy-capture-screenrecording$"), "~/.local/bin/screenshot.sh"),
    (re.compile(r"^omarchy-cmd-screenrecord$"), "~/.local/bin/screenshot.sh"),
    (re.compile(r"^omarchy-cmd-tzupdate$"), "true"),
    (re.compile(r"^hyprctl dispatch workspace e\+1$"), "swaymsg workspace next_on_output"),
    (re.compile(r"^hyprctl dispatch workspace e-1$"), "swaymsg workspace prev_on_output"),
    (re.compile(r"^hyprpicker$"), "~/.local/bin/colorpicker.sh"),
    (re.compile(r"^alacritty --class=Impala -e impala$"), "~/.local/bin/wifi-menu.sh"),
    # wiremix is a TUI mixer the rice doesn't install; point the volume
    # widget's left-click at pavucontrol (installed, floated by a WM
    # window-rule) instead. The HANCORE themes wrap it differently - bare
    # `wiremix`, `alacritty --class=Wiremix -e wiremix`, `kitty -e wiremix`
    # or (current upstream, 56 modules) `omarchy-launch-or-focus-tui
    # wiremix` - so catch every wrapper (the kitty and omarchy forms each
    # slipped through once and left a broken click).
    (re.compile(r"^(?:(?:alacritty|kitty)(?: --class[= ]\S+)? -e |omarchy-launch-or-focus-tui )?wiremix$"),
     "pavucontrol"),
    # pamixer isn't installed on Fedora/OM; route the volume module's right-click
    # (mute) and scroll (up/down) through osd-volume.sh, which uses wpctl and
    # also shows the dunst OSD. Left-click opens pavucontrol (floated by a WM
    # window-rule); without this the clicks silently did nothing.
    (re.compile(r"^pamixer -t$"), "~/.local/bin/osd-volume.sh mute"),
    (re.compile(r"^pamixer -i 5$"), "~/.local/bin/osd-volume.sh up"),
    (re.compile(r"^pamixer -d 5$"), "~/.local/bin/osd-volume.sh down"),
    (re.compile(r"^xdg-terminal-exec$"), "kitty"),
    (re.compile(r"^ghostty -e nvtop$"), "kitty -e btop"),
]

# bundled per-theme scripts referenced by ~/.config/waybar/<file> paths
BUNDLED_SCRIPTS = ("window_pill.py", "cava.sh", "scrolling-mpris.py")

LAYOUT_KEYS = ("modules-left", "modules-center", "modules-right")

# One shared height for every horizontal bar, so the bar looks the same across
# all themes (~ the v1.9 look). Must be >= the tallest theme's content height;
# the few themes whose pills need more are slimmed (THEME_CSS_SUBS) to fit.
BAR_HEIGHT = 34


def rewrite_cmd(cmd, name):
    """One command string, adapted. Order: bundled-script paths first
    (substring, they appear mid-command too), then exact rewrites."""
    for script in BUNDLED_SCRIPTS:
        cmd = cmd.replace(
            "~/.config/waybar/" + script,
            "~/.config/waybar/themes/%s/%s" % (name, script))
    for pat, repl in CMD_REWRITES:
        if pat.match(cmd):
            return pat.sub(repl, cmd)
    return cmd


def rewrite_value(v, name):
    if isinstance(v, str):
        return rewrite_cmd(v, name)
    if isinstance(v, dict):
        return {k: rewrite_value(x, name) for k, x in v.items()}
    if isinstance(v, list):
        return [rewrite_value(x, name) for x in v]
    return v


_AMPM_RE = re.compile(r"\s*%[pP]")  # \s also eats Unicode spaces (e.g. U+2004) some themes put before %p


def to_24h(s):
    """Rewrite a strftime/date string to 24-hour time: 12-hour hour tokens
    (%I, %l) -> %H, the full 12-hour clock %r -> %H:%M:%S, and drop the AM/PM
    designator (%p/%P) with any spaces right before it (so no stray space is
    left where it stood). These tokens are time-only, so applying this
    config-wide is safe."""
    s = s.replace("%I", "%H").replace("%l", "%H").replace("%r", "%H:%M:%S")
    return _AMPM_RE.sub("", s)


def force_24h(obj):
    """Walk a parsed config in place, normalizing every string to 24-hour time.
    Covers clock "format"/tooltips and custom clocks that shell out to `date`."""
    if isinstance(obj, dict):
        for k, v in obj.items():
            obj[k] = to_24h(v) if isinstance(v, str) else (force_24h(v) or v)
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            obj[i] = to_24h(v) if isinstance(v, str) else (force_24h(v) or v)
    return obj


JP_NUM = {"1": "一", "2": "二", "3": "三", "4": "四", "5": "五",
          "6": "六", "7": "七", "8": "八", "9": "九", "10": "十"}


def japanify_workspaces(cfg):
    """Make number-style workspace widgets use Japanese numerals (一二三 …),
    consistently and completely (desktops 1-10). Only themes whose workspace
    format-icons map digit keys to PLAIN digits (or are already Japanese) are
    touched - themes using boxed-number Nerd glyphs, Roman numerals or dots
    keep their own style. Also fills gaps (e.g. a theme that only defined 1-6
    would otherwise fall back to the raw western number for 7+)."""
    for wk in ("niri/workspaces", "sway/workspaces"):
        ws = cfg.get(wk)
        if not isinstance(ws, dict):
            continue
        icons = ws.get("format-icons")
        if not isinstance(icons, dict):
            continue
        digit_vals = [v for k, v in icons.items()
                      if k.isdigit() and isinstance(v, str)]
        if not digit_vals:
            continue

        def numlike(v):
            return (v.isdigit()
                    or all(ch in "一二三四五六七八九十" for ch in v)
                    or v in ("9+", "+"))
        if not all(numlike(v) for v in digit_vals):
            continue  # boxed glyphs / roman / dots: leave the theme's own style
        for n, jp in JP_NUM.items():
            icons[n] = jp


def unresolvable(block):
    """A module block that still references Omarchy/Hyprland machinery
    after rewriting has no equivalent here - drop the module."""
    return "omarchy" in block or "$OMARCHY_PATH" in block or "hyprctl" in block


def adapt_config(cfg, name):
    """Restructure one parsed waybar config for this rice. Drops are
    reported, never fatal."""
    dropped = []

    # 1. Rename hyprland/* module blocks to their sway/* equivalents.
    for old, new in RENAME_MODULES.items():
        if old in cfg:
            cfg[new] = cfg.pop(old)

    def fixlist(arr):
        return [RENAME_MODULES.get(m, m) for m in arr]

    for lk in LAYOUT_KEYS:
        if isinstance(cfg.get(lk), list):
            cfg[lk] = fixlist(cfg[lk])
    for block in cfg.values():
        if isinstance(block, dict) and isinstance(block.get("modules"), list):
            block["modules"] = fixlist(block["modules"])

    # 1b. sway/window has no {class} format argument - that is a
    #     hyprland/window token. Left in place, waybar logs
    #     "sway/window: argument not found" and the module renders EMPTY,
    #     so the focused-window title silently vanishes on every window
    #     (31 of the upstream themes hit this). Sway's equivalent is
    #     {app_id}, which also yields the reverse-DNS values the rewrite
    #     rules already match (com.mitchellh.ghostty, org.gnome.Nautilus,
    #     com.obsproject.Studio, ...), so the per-app icon rewrites keep
    #     working for native Wayland apps.
    #     The same applies to Hyprland's {initialTitle}/{initialClass} tokens
    #     (e.g. v6.ab uses {initialTitle}): neither sway/window nor niri/window
    #     knows them, so the module renders empty. Map title-like tokens to
    #     {title} and class-like tokens to {app_id}.
    win = cfg.get("sway/window")
    if isinstance(win, dict) and isinstance(win.get("format"), str):
        win["format"] = (win["format"]
                         .replace("{initialTitle}", "{title}")
                         .replace("{initialClass}", "{app_id}")
                         .replace("{class}", "{app_id}"))

    # 1c. Vertical bars (position left/right) with an explicit "width": 0 don't
    #     auto-size - waybar falls back to its ~32px internal minimum, which is
    #     a couple of px short of what the icon modules need, so the glyphs get
    #     clipped at the edges ("icons don't fit", e.g. v6.aa). Give such a bar
    #     a sane fixed width. Bars that leave width unset (true auto-size) are
    #     left alone.
    if cfg.get("position") in ("left", "right") and cfg.get("width") == 0:
        cfg["width"] = 44

    # 1d. Horizontal bars (top/bottom) all share ONE height so the bar looks
    #     the same across every theme (BAR_HEIGHT, ~ the v1.9 look the user
    #     picked). It must be >= the tallest theme's content or waybar clips
    #     ("missing elements"); the two themes whose pills need more than this
    #     are slimmed (THEME_CSS_SUBS) so nothing clips at this height.
    if cfg.get("position", "top") in ("top", "bottom"):
        cfg["height"] = BAR_HEIGHT

    # 2. Rewrite every command string in every module block.
    for key in list(cfg):
        block = cfg[key]
        if isinstance(block, dict):
            cfg[key] = rewrite_value(block, name)

    # 3b. clock clicks, universal for every theme: left click keeps
    #     waybar's built-in format-alt toggle - defining a module-level
    #     on-click command would make waybar run it AND the toggle, which
    #     is exactly the "format changes AND the calendar opens" bug - so
    #     the clock gets NO on-click command at all. Right click opens
    #     the floating, theme-matched gnome-calendar instead.
    for ck in ("clock", "custom/clock"):
        block = cfg.get(ck)
        if isinstance(block, dict):
            block.pop("on-click", None)
            block.pop("actions", None)
            cal = block.get("calendar")
            if isinstance(cal, dict):
                cal.pop("on-click", None)
                cal.pop("on-click-right", None)
            block["on-click-right"] = "GTK_THEME=Rice-%s gnome-calendar" % name

    # 3b-ii. 24-hour clocks everywhere. Upstream themes variously use 12-hour
    #     formats (%I ... %p), append a redundant %p to an already-24h %H clock,
    #     or shell a custom clock out to `date +'...%p'`. Normalize the whole
    #     config to 24-hour time so every theme's clock matches.
    force_24h(cfg)

    # 3b-ii-a. A calendar on every clock (user request). The built-in clock
    #     shows its month calendar on hover through {calendar}; a custom/clock
    #     (`date +'...'` exec) only shows what it prints, so those themes had
    #     no calendar at all. Point them at waybar-clock.py with the theme's
    #     own date format: same text, plus a month-calendar tooltip. And a
    #     left click opens the calendar app wherever the clock has no
    #     format-alt toggle (with one, left click stays the toggle - see 3b).
    cblk = cfg.get("custom/clock")
    if isinstance(cblk, dict):
        m = re.match(r"^date \+'([^']*)'( \| tr '\[:upper:\]' '\[:lower:\]')?$",
                     str(cblk.get("exec", "")).strip())
        if m:
            cblk["exec"] = "~/.local/bin/waybar-clock.py --format '%s'%s" % (
                m.group(1), " --lower" if m.group(2) else "")
            cblk["return-type"] = "json"
            cblk["tooltip"] = True
        else:
            print("theme %s: custom/clock exec not a plain date command, "
                  "no calendar tooltip" % name)
    for ck in ("clock", "custom/clock"):
        block = cfg.get(ck)
        if isinstance(block, dict) and "format-alt" not in block:
            block["on-click"] = "GTK_THEME=Rice-%s gnome-calendar" % name

    # 3b-iii. Japanese numerals for number-style desktop widgets, consistent
    #     and complete (see japanify_workspaces).
    japanify_workspaces(cfg)

    # 3b-iv. Hayabune (the rice's optional Gmail + Calendar app): unread
    #     count and the next meeting, right before the clock. Backed by
    #     ~/.local/bin/hayabune-waybar, which prints nothing - so waybar hides
    #     the module - unless Hayabune is installed and has run. Hayabune
    #     pokes waybar with SIGRTMIN+12 whenever the numbers change (9 is
    #     custom/update's, 10/11 are taken too). Vertical bars get the
    #     stacked text (glyph over count) so the bar keeps its width.
    _vertical = cfg.get("position") in ("left", "right")
    cfg["custom/hayabune"] = {
        "exec": "~/.local/bin/hayabune-waybar%s 2>/dev/null" % (" --vertical" if _vertical else ""),
        "return-type": "json",
        "interval": 60,
        "signal": 12,
        "tooltip": True,
        "on-click": "hayabune",
    }
    _placed = False
    _lists = [cfg[lk] for lk in LAYOUT_KEYS if isinstance(cfg.get(lk), list)]
    _lists += [b["modules"] for b in cfg.values()
               if isinstance(b, dict) and isinstance(b.get("modules"), list)]
    for _arr in _lists:
        for _ck in ("clock", "custom/clock"):
            if _ck in _arr:
                _arr.insert(_arr.index(_ck), "custom/hayabune")
                _placed = True
                break
        if _placed:
            break
    if not _placed:
        _right = cfg.get("modules-right")
        if not isinstance(_right, list):
            _right = []
            cfg["modules-right"] = _right
        _right.insert(0, "custom/hayabune")

    # 3b. custom/update: restore the old rice's update widget exactly -
    #     a visible pending-update COUNT (polybar-updates.sh style, incl.
    #     0) and a click that opens software-update.sh in a floating
    #     kitty (the sway config already has the UpdatesTask floating
    #     rule). The upstream module only shows a static omarchy glyph.
    upd = cfg.get("custom/update")
    if isinstance(upd, dict):
        cfg["custom/update"] = {
            "exec": "~/.local/bin/hancore-update-check",
            "format": "{}",
            # hancore-update-check is one-shot (prints the count and
            # exits), so the module itself drives re-runs: poll every 15
            # min, AND re-run instantly on SIGRTMIN+9 - software-update.sh
            # fires that signal when an upgrade finishes so the count
            # resets to 0 right away instead of lingering a whole cycle.
            # The interval is mandatory here: without it waybar would
            # re-exec the instantly-exiting command in a tight loop.
            "interval": 900,
            "signal": 9,
            "tooltip": False,
            "on-click": "kitty --class UpdatesTask -e ~/.local/bin/software-update.sh",
        }

    # 3c. idle_inhibitor -> custom/caffeine: the native module is an
    #     independent Wayland inhibitor that never reflected the rice's
    #     Mod+C caffeine toggle (two mechanisms, no shared state).
    #     Replace it everywhere with a widget backed by
    #     ~/.local/bin/caffeine-state.sh, so one mechanism (caffeine)
    #     drives both the keybind and the bar, and the icon always shows
    #     the real state. Clicking the widget runs the same toggle.
    for lk in ("modules-left", "modules-center", "modules-right"):
        arr = cfg.get(lk)
        if isinstance(arr, list):
            cfg[lk] = ["custom/caffeine" if m == "idle_inhibitor" else m
                       for m in arr]
    for key, block in list(cfg.items()):
        if isinstance(block, dict) and isinstance(block.get("modules"), list):
            block["modules"] = ["custom/caffeine" if m == "idle_inhibitor" else m
                                for m in block["modules"]]
    cfg.pop("idle_inhibitor", None)
    cfg["custom/caffeine"] = {
        "exec": "~/.local/bin/caffeine-state.sh",
        "return-type": "json",
        "interval": 2,
        "on-click": "~/.local/bin/caffeine-toggle.sh",
        "tooltip": True,
    }

    # 3c2. power-profiles-daemon -> custom/power-profile: the native module's
    #      left click ALWAYS cycles profiles (an on-click command would run on
    #      top of that), so there's no way to give it a picker. Swap it for a
    #      custom module backed by ~/.local/bin/power-profile.sh: same look
    #      (the theme's own format/format-icons, keyed by the JSON "alt" =
    #      profile name; the CSS is renamed in render_theme), left click opens
    #      the rofi profile picker, right click cycles. Instant refresh after a
    #      change via SIGRTMIN+11; the interval catches changes made elsewhere.
    ppd = cfg.get("power-profiles-daemon")
    if isinstance(ppd, dict):
        for lk in ("modules-left", "modules-center", "modules-right"):
            arr = cfg.get(lk)
            if isinstance(arr, list):
                cfg[lk] = ["custom/power-profile" if m == "power-profiles-daemon" else m
                           for m in arr]
        for key, blk in list(cfg.items()):
            if isinstance(blk, dict) and isinstance(blk.get("modules"), list):
                blk["modules"] = ["custom/power-profile" if m == "power-profiles-daemon" else m
                                  for m in blk["modules"]]
        cfg.pop("power-profiles-daemon", None)
        pp = {
            "exec": "~/.local/bin/power-profile.sh --waybar",
            "return-type": "json",
            "interval": 5,
            "signal": 11,
            "format": ppd.get("format", "{icon}"),
            "on-click": "~/.local/bin/power-profile.sh",
            "on-click-right": "~/.local/bin/power-profile.sh --next",
            "tooltip": ppd.get("tooltip", True),
        }
        if isinstance(ppd.get("format-icons"), dict):
            pp["format-icons"] = ppd["format-icons"]
        if "justify" in ppd:
            pp["justify"] = ppd["justify"]
        cfg["custom/power-profile"] = pp

    # 3d. mpris: pin interval to 1s. The module is event-driven by default
    #     (interval 0 = refresh only on MPRIS property changes), but the
    #     {dynamic} text (artist/position/length rotation) only advances on
    #     interval ticks - themes shipping interval 5 made the now-playing
    #     widget visibly laggy: its text updated in 5-second jumps. 1s keeps
    #     the position ticking and the rotation smooth; track changes
    #     still arrive instantly via events.
    if isinstance(cfg.get("mpris"), dict):
        cfg["mpris"]["interval"] = 1

    # 3f. custom/weather: clicking the bar's weather widget opens a weather
    #     window styled like the speed test (open-meteo data: current
    #     conditions, detail cards, 4-day forecast) in a floating, opaque
    #     theme-coloured kitty (the compositor configs have the WeatherFloat
    #     floating rule). Same source and location as the wttrbar shim
    #     behind the widget.
    wx = cfg.get("custom/weather")
    if isinstance(wx, dict):
        wx["on-click"] = "~/.local/bin/weather-float.sh"
        # Upstream themes hardcode the author's own city into the exec
        # (e.g. `wttrbar --nerd --location Changchun`), which pins the bar's
        # temperature to that city while the click-through report follows the
        # user's IP - so the two disagree. Strip any `--location <city>` so the
        # widget falls back to IP geolocation (or ~/.config/weather/location),
        # matching weather-float.sh.
        ex = wx.get("exec")
        if isinstance(ex, str) and "wttrbar" in ex:
            wx["exec"] = re.sub(r"\s*--location(?:=\S+|\s+\S+)", "", ex)

    # 3f1. network: the upstream themes leave the network widget click-less, so
    #      clicking it did nothing. Wire it to this rice's own tools (present on
    #      both the Sway and niri rices): left opens the rofi Wi-Fi picker,
    #      right opens nm-connection-editor (full settings), middle toggles the
    #      Wi-Fi radio.
    nx = cfg.get("network")
    if isinstance(nx, dict):
        nx.setdefault("on-click", "~/.local/bin/wifi-menu.sh")
        nx.setdefault("on-click-right", "nm-connection-editor")
        nx.setdefault("on-click-middle", "~/.local/bin/wifi-toggle.sh")

    # 3f2. cpu/memory: raise the "warning" (orange background) threshold from the
    #      upstream 50% to 70%, so the widget only warms up under real sustained
    #      load instead of on routine half-usage. "critical" (red) stays at 80.
    for mk in ("cpu", "memory"):
        blk = cfg.get(mk)
        if isinstance(blk, dict) and isinstance(blk.get("states"), dict) \
                and "warning" in blk["states"]:
            blk["states"]["warning"] = 70

    # 3f2b. disk: the upstream themes paint #disk a flat palette accent, so it
    #       reads as a permanent warning no matter how full the disk is. Give it
    #       a real usage threshold - waybar evaluates disk states against
    #       percentage_used - so #disk only takes the warning colour once the
    #       root filesystem passes 80% used (normal text colour below it; both
    #       colours are in WORKSPACE_STATES_CSS). Non-destructive: only ensure a
    #       "warning" state at 80, PRESERVING any low/medium/critical states a
    #       fill-bar theme (e.g. the V2.1-x/V3.x "DISK ░░██" widgets) relies on -
    #       replacing the whole states dict would break those fill levels. Only
    #       touch disk where the theme actually has the module.
    dblk = cfg.get("disk")
    if isinstance(dblk, dict):
        dblk.setdefault("states", {})["warning"] = 80

    # 3f2c. v2.1-2 (user request): make #disk match this theme's cpu/mem/vol
    #       widgets - a fill bar in orange, label + bar - instead of
    #       the usage-gauge above. cpu/mem/vol get their bar from a `format-icons`
    #       array keyed by {icon}, but waybar's DISK module has no format-icons /
    #       {icon} support (only {percentage_used} + states), so the bar is built
    #       from per-state format strings. Each bar glyph carries an inline Pango
    #       colour (orange filled, muted empty - same muted #6e6a86 the other
    #       meters use for their 0 level); the "DISK"/"%" label is coloured by the
    #       "v2.1-2" entry in THEME_CSS_PATCHES. Replaces the gauge config above.
    #       (The disk bar now ships 6 cells and thresholds - previously
    #       10 - narrowed by 3f2d below to fit the CC meter in the row.)
    #       v2.1-4 is a derived copy of v2.1-2 (see CUSTOM_THEMES) and gets
    #       the exact same widget treatment.
    if name in ("v2.1-2", "v2.1-4", "v2.1-2b"):
        _ORANGE, _EMPTY = "#f2b35c", "#6e6a86"
        _CELLS = 6

        def _dbar(filled, colour):
            return ("<span size='10pt' color='%s'>%s%s</span>"
                    % (colour, "█" * filled, "░" * (_CELLS - filled)))

        _disk = {
            "interval": 30,
            "path": "/",
            "format": "DISK %s {percentage_used}%%" % _dbar(0, _EMPTY),
            "states": {},
        }
        for _i, _thr in enumerate((15, 30, 45, 60, 75, 90)):
            _st = "u%d" % _thr
            _disk["states"][_st] = _thr
            _disk["format-" + _st] = "DISK %s {percentage_used}%%" % _dbar(_i + 1, _ORANGE)
        cfg["disk"] = _disk

        # 3f2d. v2.1-2 (user request): add a Claude plan usage meter in
        #       front of MEM - "CC <fill bar> 58% · 86%" (5-hour · 7-day
        #       limits used) - backed by ~/.local/bin/claude-context.sh
        #       (reads Claude Desktop's usage samples; bar/colour logic
        #       lives in that script) - and
        #       narrow this theme's cpu/mem/vol meters from 10 to 6 cells
        #       so the row keeps its width with the extra widget. Same
        #       inline-Pango-colour cell style as 3f2c's disk bar.
        for _mk, _fill in (("memory", "#c4a7e7"), ("cpu", "#ebbcba"),
                           ("pulseaudio", "#9ccfd8")):
            _blk = cfg.get(_mk)
            if isinstance(_blk, dict):
                _blk["format-icons"] = ([_dbar(0, _EMPTY)] +
                                        [_dbar(_n, _fill) for _n in range(1, _CELLS + 1)])
        cfg["custom/claude-context"] = {
            "exec": "~/.local/bin/claude-context.sh",
            "interval": 10,
            "return-type": "json",
            "tooltip": True,
        }
        # In front of MEM (the request's placement) where the memory module
        # lives in this theme's layouts; else at the front of modules-right.
        for _lk in LAYOUT_KEYS:
            _arr = cfg.get(_lk)
            if isinstance(_arr, list) and "memory" in _arr:
                _arr.insert(_arr.index("memory"), "custom/claude-context")
                break
        else:
            _right = cfg.get("modules-right")
            if not isinstance(_right, list):
                _right = []
                cfg["modules-right"] = _right
            _right.insert(0, "custom/claude-context")

    # 3f2e. v2.1-4 (user request): v2.1-2 with a solid full-width bar (like
    #       v7.2 - the CSS half is the "v2.1-4" THEME_CSS_PATCHES entry) and
    #       Japanese numerals (一二三 …) for the desktop indicator. v2.1-2's
    #       workspace icons are state glyphs (active/default/empty), which
    #       japanify_workspaces deliberately leaves alone - and a state key
    #       like "active" would win over digit keys - so replace the map
    #       outright. Margins 0 so the solid bar runs flush edge-to-edge.
    #       v2.1-2b (user request) is v2.1-2 with only the numerals change:
    #       same floating islands, 一二三 … instead of the state glyphs.
    if name in ("v2.1-4", "v2.1-2b"):
        for _wk in ("niri/workspaces", "sway/workspaces"):
            if isinstance(cfg.get(_wk), dict):
                cfg[_wk]["format"] = "{icon}"
                cfg[_wk]["format-icons"] = dict(JP_NUM)
    if name == "v2.1-4":
        cfg["margin-top"] = 0
        cfg["margin-left"] = 0
        cfg["margin-right"] = 0

    # 3f2f. v2.5c (user request): start at the top of the screen instead of
    #       the bottom (its own TOP/BOTTOM button still flips it), plus a "|"
    #       divider between the caffeine indicator and the tray - the same
    #       custom/separator it already uses between cpu and the weather.
    if name == "v2.5c":
        cfg["position"] = "top"
        for _lk in LAYOUT_KEYS:
            _arr = cfg.get(_lk)
            if isinstance(_arr, list) and "custom/caffeine" in _arr:
                _arr.insert(_arr.index("custom/caffeine") + 1, "custom/separator")
                break

    # 3f3. Vertical bars (position left/right): most widgets are icons or
    #      \n-stacked, but the mpris now-playing text ("<icon> artist - title")
    #      is horizontal and blows out the narrow bar's width / clips. Rotate it
    #      90 so it reads along the bar, and cap its length so a long title
    #      can't make the whole bar wide.
    if cfg.get("position") in ("left", "right") and isinstance(cfg.get("mpris"), dict):
        cfg["mpris"]["rotate"] = 90
        cfg["mpris"].setdefault("max-length", 25)

    # 3e. custom/notification-silencing-indicator: keep upstream's DND
    #     indicator module (previously dropped with the other omarchy
    #     modules) so the bar always shows a small bell - normal text
    #     color while notifications flow, the theme accent while muted -
    #     muted via Mod+N / ~/.local/bin/dnd-toggle.sh, on every theme.
    #     Backed by ~/.local/bin/dnd-indicator.sh reading dunst's pause
    #     state; dnd-toggle.sh pings signal 10 so the widget flips
    #     instantly, with a slow interval poll as a safety net in case
    #     the state was changed any other way. Step 7 below guarantees
    #     the module ends up in a layout on every theme.
    cfg["custom/notification-silencing-indicator"] = {
        "exec": "~/.local/bin/dnd-indicator.sh",
        "return-type": "json",
        "signal": 10,
        "interval": 30,
        "tooltip": True,
        "on-click": "~/.local/bin/dnd-toggle.sh",
    }

    # 4. Drop module blocks with no equivalent: the known set, plus any
    #    block that still references omarchy/$OMARCHY_PATH/hyprctl.
    #    Groups (blocks with a "modules" list) are deliberately NOT
    #    evaluated here: their children still name the modules being
    #    dropped, so the group's JSON would look unresolvable and the
    #    whole group - surviving children like clock and weather
    #    included - went away with it. Groups are handled by step 5,
    #    after their children are pruned.
    module_keys = [k for k, v in cfg.items()
                   if isinstance(v, dict) and k not in LAYOUT_KEYS]
    drop = set()
    for key in module_keys:
        block = cfg[key]
        if isinstance(block.get("modules"), list):
            continue
        if key in DROP_MODULES or unresolvable(json.dumps(block)):
            drop.add(key)
            dropped.append(key)
    for key in drop:
        cfg.pop(key, None)

    # 5. Drop them from the layouts, and drop groups whose children all
    #    went away (an empty group renders nothing but may still draw a
    #    background pill in some styles), or that still reference
    #    omarchy/$OMARCHY_PATH/hyprctl in their OWN settings after the
    #    children were pruned. Iterate to a fixpoint so nested groups
    #    are handled whatever order they appear in.
    def prune(arr):
        return [m for m in arr if m not in drop]

    for lk in LAYOUT_KEYS:
        if isinstance(cfg.get(lk), list):
            cfg[lk] = prune(cfg[lk])
    changed = True
    while changed:
        changed = False
        for key in list(cfg):
            block = cfg.get(key)
            if not (isinstance(block, dict)
                    and isinstance(block.get("modules"), list)):
                continue
            block["modules"] = prune(block["modules"])
            if (not block["modules"] or key in DROP_MODULES
                    or unresolvable(json.dumps(block))):
                cfg.pop(key, None)
                drop.add(key)
                dropped.append(key)
                changed = True

    # 6. Sweep the layout lists for any name whose block is gone (e.g.
    #    drawer children removed via DROP_MODULES in step 4's parent).
    present = set(k for k, v in cfg.items() if isinstance(v, dict))
    for lk in LAYOUT_KEYS:
        arr = cfg.get(lk)
        if isinstance(arr, list):
            cfg[lk] = [m for m in arr
                       if not m.startswith(("custom/", "group/")) or m in present]

    # 7. The DND indicator must end up in a layout on every theme. The
    #    upstream module may have been dropped out of its layout as group
    #    collateral (step 4 marks a whole group unresolvable while its
    #    children still name dropped modules), so check AFTER all the
    #    dropping and append to modules-center when nothing survived.
    def _dnd_in(seq):
        return (isinstance(seq, list)
                and "custom/notification-silencing-indicator" in seq)
    if not any(_dnd_in(cfg.get(lk)) for lk in LAYOUT_KEYS) and not any(
            isinstance(b, dict) and _dnd_in(b.get("modules"))
            for b in cfg.values()):
        center = cfg.get("modules-center")
        if not isinstance(center, list):
            center = []
            cfg["modules-center"] = center
        center.append("custom/notification-silencing-indicator")
    return cfg, dropped


# ---------------------------------------------------------------- templates ---
def strip_gtk4_at_rules(css_text):
    """Remove @keyframes blocks (and any other GTK4-only at-rule blocks).
    waybar is GTK3, whose CSS parser has no @keyframes - and it silently
    discards EVERYTHING after the first one in the file: with them left
    in place, every rule below the first @keyframes (including the
    workspace-state block this installer appends) never applied. The
    animations never ran on waybar anyway - dead code even upstream,
    where these themes were built for the same GTK3 waybar."""
    out = []
    skipping = False
    depth = 0
    for ln in css_text.split("\n"):
        stripped = ln.lstrip()
        if not skipping and stripped.startswith("@keyframes"):
            skipping = True
            depth = ln.count("{") - ln.count("}")
            if depth <= 0:  # single-line block
                skipping = False
            continue
        if skipping:
            depth += ln.count("{") - ln.count("}")
            if depth <= 0:
                skipping = False
            continue
        out.append(ln)
    return "\n".join(out)


def mix(h1, h2, t):
    """Linear mix between two hex colors, t in [0, 1]."""
    a = hex_to_rgb(h1)
    b = hex_to_rgb(h2)
    return "#{:02x}{:02x}{:02x}".format(
        *(round(x + (y - x) * t) for x, y in zip(a, b)))


def starship_colors(palette, by_role):
    """The prompt's six segment colors, derived the way the old rice's
    starship theming derived them: the base background stepped toward
    the foreground (lightened on dark themes, darkened on light ones) in
    two further steps for the neutral username/directory/git segments,
    then the theme's own cyan/magenta/blue for the language-icon/
    docker/time segments. A theme that defines none of those three hues
    (most HANCORE styles carry one accent only) falls back to the theme's
    own accent plus two mixes of it, so the prompt still follows the bar
    instead of snapping back to stock Catppuccin pastels."""
    has = lambda *roles: any(r in by_role for r in roles)
    p = dict(palette)
    p["seg_mid"] = mix(p["base"], p["text"], 0.15)
    p["seg_high"] = mix(p["base"], p["text"], 0.30)
    p["star_cyan"] = p["cyan"] if has("teal", "sky") else p["accent"]
    p["star_pink"] = p["pink"] if has("pink", "lavender") else mix(p["accent"], p["text"], 0.30)
    p["star_blue"] = p["blue"] if has("blue", "sapphire") else mix(p["accent"], "#000000", 0.30)
    return p


def extract_design(css_text):
    """Design tokens from the theme's own style.css, so the generated
    rofi/dunst themes follow the bar's look (corner rounding, font) the
    same way the old rice's hand-made per-theme files did. Radius = the
    most common border-radius in the stylesheet (module pills dominate);
    a 50%/pill bar gets generously rounded menus. Font = the first
    font-family the style declares."""
    radii = re.findall(r"border-radius:\s*([\d.]+)px", css_text)
    radius = 12
    if radii:
        radius = int(float(max(set(radii), key=radii.count)))
    elif re.search(r"border-radius:\s*50%", css_text):
        radius = 20
    if radius >= 40:  # pill-style caps - keep menus rounded but sane
        radius = 20
    radius = max(0, min(radius, 20))
    m = re.search(r"font-family:\s*['\"]([^'\"]+)['\"]", css_text)
    font = m.group(1) if m else "JetBrainsMono Nerd Font"
    return radius, font


ROFI_TEMPLATE = """* {{
    base: {base}ff;
    mantle: {mantle}ff;
    text: {text}ff;
    subtext: {subtext}ff;
    accent: {accent}ff;
    surface0: {surface0}ff;

    background-color: @base;
    text-color: @text;
    font: "{font} 11";
}}

window {{
    width: 30%;
    border-radius: {radius}px;
    background-color: @base;
}}

inputbar {{
    padding: 10px;
    background-color: @mantle;
    border-radius: {elem_radius}px;
    children: [prompt, entry];
}}

prompt {{ text-color: @accent; padding: 0 8px 0 0; }}
entry  {{ text-color: @text; }}

listview {{
    lines: 14;
    padding: 8px 0;
}}

element {{
    padding: 6px 10px;
    border-radius: {elem_radius}px;
}}
element-text, element-icon {{
    background-color: inherit;
    text-color: inherit;
}}

element selected {{
    background-color: @surface0;
    text-color: @accent;
}}
"""

ROFI_POWERMENU_TEMPLATE = """* {{
    base: {base}ff;
    mantle: {mantle}ff;
    text: {text}ff;
    subtext: {subtext}ff;
    accent: {accent}ff;
    surface0: {surface0}ff;

    background-color: @base;
    text-color: @text;
    font: "{font} 11";
}}

window {{
    width: 560px;
    background-color: @base;
    border: 2px;
    border-color: @accent;
    border-radius: {radius}px;
    padding: 24px;
}}

mainbox {{
    children: [ listview ];
}}

listview {{
    columns: 5;
    lines: 1;
    spacing: 10px;
    fixed-columns: true;
    scrollbar: false;
}}

element {{
    children: [ element-text ];
    padding: 26px;
    border-radius: {elem_radius}px;
    background-color: @mantle;
}}
element normal.normal {{
    text-color: @text;
}}
element selected {{
    background-color: @surface0;
    border: 2px;
    border-color: @accent;
    border-radius: {elem_radius}px;
}}
element-text {{
    font: "{font} 26";
    background-color: transparent;
    text-color: inherit;
    horizontal-align: 0.32;
    vertical-align: 0.5;
}}
"""

KITTY_TEMPLATE = """# {name}
foreground              {text}
background              {base}
selection_foreground    {base}
selection_background    {text}
cursor                  {accent}
cursor_text_color       {base}

color0  {surface1}
color8  {surface2}
color1  {red}
color9  {red}
color2  {green}
color10 {green}
color3  {yellow}
color11 {yellow}
color4  {blue}
color12 {blue}
color5  {pink}
color13 {pink}
color6  {cyan}
color14 {cyan}
color7  {text}
color15 {subtext}
"""

DUNST_TEMPLATE = """[global]
font = {font} 10
frame_width = 2
frame_color = "{accent}"
corner_radius = {radius}
background = "{base}"
foreground = "{text}"
width = 320
height = 100
offset = 12x40
padding = 12
horizontal_padding = 12
separator_color = "{surface1}"
mouse_left_click = do_action, close_current
# middle click: the notification's actions (Hayabune: archive, mark read) in rofi
mouse_middle_click = context, close_current
mouse_right_click = close_all
dmenu = /usr/bin/rofi -dmenu -i -p actions

[urgency_low]
background = "{base}"
foreground = "{subtext}"
frame_color = "{surface1}"
timeout = 4

[urgency_normal]
background = "{base}"
foreground = "{text}"
frame_color = "{accent}"
timeout = 6

[urgency_critical]
background = "{base}"
foreground = "{red}"
frame_color = "{red}"
timeout = 0

# Cap app-requested "never expire" notifications (expire_timeout=0) such as KDE
# Connect and GNOME Calendar/EDS reminders: dunst honors 0 as "never", so they
# pile up until clicked (GNOME Shell auto-dismisses them). override_dbus_timeout
# forces the per-urgency timeout regardless of what the app asked. Critical is
# left alone (0 = persist), so low-battery warnings still stay up.
[timeout_cap_low]
msg_urgency = low
override_dbus_timeout = 4

[timeout_cap_normal]
msg_urgency = normal
override_dbus_timeout = 6
"""

STARSHIP_TEMPLATE = r'''format = """
[]({base})\
$python\
$username\
[](bg:{seg_mid} fg:{base})\
$directory\
[](fg:{seg_mid} bg:{seg_high})\
$git_branch\
$git_status\
[](fg:{seg_high} bg:{star_cyan})\
$c\
$elixir\
$elm\
$golang\
$haskell\
$java\
$julia\
$nodejs\
$nim\
$rust\
[](fg:{star_cyan} bg:{star_pink})\
$docker_context\
[](fg:{star_pink} bg:{star_blue})\
$time\
[ ](fg:{star_blue})\
"""
command_timeout = 5000
# Disable the blank line at the start of the prompt
# add_newline = false

# You can also replace your username with a neat symbol like  to save some space
[username]
show_always = true
style_user = "bg:{base}"
style_root = "bg:{base}"
format = '[$user ]($style)'

[directory]
style = "bg:{seg_mid}"
format = "[ $path ]($style)"
truncation_length = 3
truncation_symbol = "…/"

# Here is how you can shorten some long paths by text replacement
# similar to mapped_locations in Oh My Posh:
[directory.substitutions]
"Documents" = "󰈙 "
"Downloads" = " "
"Music" = " "
"Pictures" = " "
# Keep in mind that the order matters. For example:
# "Important Documents" = "  "
# will not be replaced, because "Documents" was already substituted before.
# So either put "Important Documents" before "Documents" or use the substituted version:
# "Important  " = "  "

[c]
symbol = " "
style = "bg:{star_cyan}"
format = '[ $symbol ($version) ]($style)'

[docker_context]
symbol = " "
style = "bg:{star_pink}"
format = '[ $symbol $context ]($style)$path'

[elixir]
symbol = " "
style = "bg:{star_cyan}"
format = '[ $symbol ($version) ]($style)'

[elm]
symbol = " "
style = "bg:{star_cyan}"
format = '[ $symbol ($version) ]($style)'

[git_branch]
symbol = ""
style = "bg:{seg_high}"
format = '[ $symbol $branch ]($style)'

[git_status]
style = "bg:{seg_high}"
format = '[$all_status$ahead_behind ]($style)'

[golang]
symbol = " "
style = "bg:{star_cyan}"
format = '[ $symbol ($version) ]($style)'

[haskell]
symbol = " "
style = "bg:{star_cyan}"
format = '[ $symbol ($version) ]($style)'

[java]
symbol = " "
style = "bg:{star_cyan}"
format = '[ $symbol ($version) ]($style)'

[julia]
symbol = " "
style = "bg:{star_cyan}"
format = '[ $symbol ($version) ]($style)'

[nodejs]
symbol = ""
style = "bg:{star_cyan}"
format = '[ $symbol ($version) ]($style)'

[nim]
symbol = " "
style = "bg:{star_cyan}"
format = '[ $symbol ($version) ]($style)'

[python]
style = "bg:{base}"
format = '[(\($virtualenv\) )]($style)'

[rust]
symbol = ""
style = "bg:{star_cyan}"
format = '[ $symbol ($version) ]($style)'

[time]
disabled = false
time_format = "%R" # Hour:Minute Format
style = "bg:{star_blue}"
format = '[ $time ]($style)'
'''

# sway client.* border colors
BORDERS_TEMPLATE = """client.focused          {accent}  {base}  {text}  {accent}   {accent}
client.unfocused        {surface1}  {base}  {subtext}  {surface1}   {surface1}
client.focused_inactive {surface2}  {base}  {subtext}  {surface2}   {surface2}
client.urgent           {red}  {base}  {red}  {red}   {red}
"""

# [colors] ini feeding the repo's generate-{gtk,nvim,vscode}-themes.py.
# Every ROLE_CHAINS key is present so the chains always resolve.
COLORS_INI_TEMPLATE = """[colors]
; Palette extracted from the {name} waybar theme's style.css.
base = {base}
mantle = {mantle}
surface0 = {surface0}
surface1 = {surface1}
surface2 = {surface2}
text = {text}
subtext = {subtext}
red = {red}
green = {green}
yellow = {yellow}
blue = {blue}
purple = {accent}
magenta = {accent}
indigo = {accent}
teal = {cyan}
cyan = {cyan}
sky = {cyan}
peach = {orange}
orange = {orange}
pink = {pink}
lavender = {lavender}
"""

# Omarchy-format palette import: what the themes' own
# @import "../omarchy/current/theme/waybar.css" resolves against.
PALETTE_CSS_TEMPLATE = """/* Generated from the {name} theme's own colors - this is what the
   HANCORE styles' @import "../omarchy/current/theme/waybar.css"
   resolves against on this (non-Omarchy) install. */
@define-color background {base};
@define-color foreground {text};
@define-color accent {accent};
@define-color transparent rgba(0, 0, 0, 0);
@define-color border-inactive {surface1};
@define-color cava-fg {accent};

/* Base text color. Many HANCORE styles never set `color:` on their
   module widgets, leaving value text (module percentages etc.) to the
   GTK fallback foreground - near-black when GTK_THEME doesn't resolve
   (invisible on a dark bar, except on hover where the styles do set
   colors). Set at the window level so unstyled widgets INHERIT it
   (every explicit color rule in the theme's own CSS still wins); a
   bare `*` universal-selector rule was tried here first and KILLS
   every rule after it in GTK3's parser (verified live) - do not use
   a `*` rule in these stylesheets. */
window#waybar {{
  color: @foreground;
}}
"""

# Universal workspace-state colors, appended to EVERY theme's style.css
# with the palette's CONCRETE colors (not @accent references - the four
# rose-pine themes don't import the palette file, and appended rules must
# work in all 89). The HANCORE styles were written for Hyprland's class
# names (.active); sway/workspaces emits .focused/.urgent, so without this
# block most themes show no focused-workspace color at all. Sitting at the
# end of the sheet gives these rules the win at equal specificity, so a
# theme's own (hyprland-named) rules stay harmless where they overlap.
WORKSPACE_STATES_CSS = """/* --- appended by this rice's installer: universal workspace states ---
   The current workspace: niri marks it with BOTH .active and .focused, and the
   theme's own rules already style those (a filled pill, a coloured dot, etc.) -
   so we must NOT touch them, or we clobber the theme (accent text on an accent
   fill = invisible number; a forced background = an ugly box around a dot).
   sway instead marks the current workspace with .visible, which the upstream
   (Hyprland-named) themes never style - so that one, and only that one, gets an
   explicit accent highlight here. Urgent (any class) is a filled accent pill so
   an attention-needing workspace still reads regardless of compositor. */
window#waybar #workspaces button.visible {
  color: @ACCENT@;
}
window#waybar #workspaces button.urgent {
  color: @BASE@;
  background-color: @ACCENT@;
  font-weight: bold;
}
/* Caffeine widget (custom/caffeine, replacing the native idle_inhibitor):
   activated = the rice's stay-awake is on (Mod+C or clicking the widget),
   flagged in the theme accent so it reads at a glance. The light-bulb
   glyph is one of the tallest Nerd Font icons - at the themes' base font
   size with their zero padding it overflows the label box and gets
   clipped at the bar edge (verified live on v7.2) - so pin a smaller
   font and side padding for it. */
window#waybar #custom-caffeine {
  font-size: 12px;
  padding: 0 4px;
}
window#waybar #custom-caffeine.activated {
  color: @ACCENT@;
}
/* DND widget (custom/notification-silencing-indicator): a small bell,
   always shown - the theme's normal text color while notifications
   flow, the theme accent while they're muted (Mod+N). This overrides
   the themes' own muted-grey .active rule (specificity: window#waybar
   #id beats #id, and this block sits last in the sheet anyway). */
window#waybar #custom-notification-silencing-indicator.active {
  color: @ACCENT@;
}
/* Disk usage: the upstream themes colour #disk a flat palette accent, which
   reads as a permanent warning. Paired with the 80% `states.warning` added to
   the disk module (adapt_config), this turns it into a real gauge - the normal
   text colour until the root filesystem passes 80% used, the warning colour
   (yellow) at/above it. High specificity (window#waybar #disk) beats the
   theme's own flat `#disk { color: ... }` rule. */
window#waybar #disk {
  color: @TEXT@;
}
window#waybar #disk.warning,
window#waybar #disk.critical {
  color: @WARNING@;
}
/* Hayabune (custom/hayabune): unread mail bold, a meeting within 15 minutes
   or running now in the warning colour, dimmed while Hayabune is closed (the
   numbers are then from when it last ran). */
window#waybar #custom-hayabune {
  padding: 0 6px;
}
window#waybar #custom-hayabune.unread {
  font-weight: bold;
}
window#waybar #custom-hayabune.soon,
window#waybar #custom-hayabune.now {
  color: @WARNING@;
}
window#waybar #custom-hayabune.stale {
  opacity: 0.55;
}
"""


# Per-theme CSS fixes, appended last (so they win on specificity ties). A few
# upstream themes have a cosmetic CSS quirk that only affects that one theme, so
# a universal rule in WORKSPACE_STATES_CSS would wrongly reshape the others.
# Keyed by theme name; the value is appended verbatim after the workspace block.
THEME_CSS_PATCHES = {
    # v4.2 draws desktops as large (18px) numbered-box glyphs with zero
    # horizontal padding and a 1px margin, so adjacent desktop numbers touch
    # ("cramped"). Give the workspace buttons side padding (high-specificity so
    # it beats the theme's own `padding: 0` on button and button.active).
    # v3.2/v3.3/v4.2 all draw desktops as large numbered-box glyphs with zero
    # padding, no min-width and no margin, so adjacent numbers touch. Same fix.
    "v3.2": (
        "/* --- appended by this rice's installer: desktop-number spacing --- */\n"
        "window#waybar #workspaces button { padding-left: 5px; padding-right: 5px; }\n"
    ),
    "v3.3": (
        "/* --- appended by this rice's installer: desktop-number spacing --- */\n"
        "window#waybar #workspaces button { padding-left: 5px; padding-right: 5px; }\n"
    ),
    "v4.2": (
        "/* --- appended by this rice's installer: v4.2 desktop-number spacing --- */\n"
        "window#waybar #workspaces button {\n"
        "  padding-left: 5px;\n"
        "  padding-right: 5px;\n"
        "}\n"
    ),
    # v2.1 puts niri/window alone in a transparent modules-center and never
    # gives #window its own background, so the centered window title floats with
    # no pill while every other module gets one from its group container. Give
    # it the same @base pill. (The .empty rule keeps it hidden with no window:
    # it has more classes, so it still wins when window#waybar is .empty.)
    "v2.1": (
        "/* --- appended by this rice's installer: pill for the centered window title --- */\n"
        "window#waybar #window {\n"
        "  background-color: @base;\n"
        "  border-radius: 8px;\n"
        "  border: 1px solid alpha(@text, 0.15);\n"
        "}\n"
    ),
    # v2.1-2 (user request): disk is rebuilt in adapt_config as a cpu/mem/vol-style
    # fill-bar meter in orange. The bar glyphs carry their own inline Pango colour;
    # this colours the "DISK"/"%" label orange too so the whole widget reads orange.
    # Appended last, so it wins over the universal `window#waybar #disk { @TEXT@ }`.
    # The custom/claude-context meter (3f2d) follows the same treatment: its "CC"
    # label gold to match its own bar glyphs, rose-pine love red once
    # either plan limit is >= 90% used (.critical) or the 5-hour one is
    # >= 80% used (.halfday).
    "v2.1-2": (
        "/* --- appended by this rice's installer: v2.1-2 meter labels --- */\n"
        "window#waybar #disk {\n"
        "  color: #f2b35c;\n"
        "}\n"
        "window#waybar #custom-claude-context {\n"
        "  color: #f2b35c;\n"
        "}\n"
        "window#waybar #custom-claude-context.critical {\n"
        "  color: #eb6f92;\n"
        "}\n"
        "window#waybar #custom-claude-context.halfday {\n"
        "  color: #eb6f92;\n"
        "}\n"
    ),
}
# v2.1-4 (user request): everything v2.1-2 has, but a solid full-width bar
# instead of v2.1-2's three floating rounded islands - the v7.2 look: one
# opaque strip with a hairline bottom border + drop shadow, and the module
# groups flattened onto it (no own background/border/shadow/radius).
# v2.1-2b: v2.1-2 with Japanese desktop numerals - the same CSS as v2.1-2.
THEME_CSS_PATCHES["v2.1-2b"] = THEME_CSS_PATCHES["v2.1-2"].replace(
    "v2.1-2 meter labels", "v2.1-2b meter labels")
THEME_CSS_PATCHES["v2.1-4"] = THEME_CSS_PATCHES["v2.1-2"].replace(
    "v2.1-2 meter labels", "v2.1-4 meter labels") + (
    "/* --- appended by this rice's installer: v2.1-4 solid bar --- */\n"
    "window#waybar {\n"
    "  background-color: transparent;\n"
    "}\n"
    "#waybar > box {\n"
    "  background-color: @base;\n"
    "  border-bottom: 1px solid alpha(@text, 0.1);\n"
    "  box-shadow: 0 1px 2px rgba(0, 0, 0, 1);\n"
    "  border-radius: 0px;\n"
    "  margin: 0px 0px 2px 0px;\n"
    "}\n"
    ".modules-left,\n"
    ".modules-center,\n"
    ".modules-right {\n"
    "  background-color: transparent;\n"
    "  border: none;\n"
    "  box-shadow: none;\n"
    "  border-radius: 0px;\n"
    "  margin: 0px 4px;\n"
    "}\n"
)


# Themes this rice synthesizes on top of the upstream collection:
# new name -> upstream theme dir it is built from. Each is processed from the
# parent's source files under its own name, so adapt_config /
# THEME_CSS_SUBS / THEME_CSS_PATCHES can key on the new name.
DERIVED_THEMES = {
}

# The user's own themes, listed under "Desktop Themes \ Custom" in the theme
# picker (the rest are "Desktop Themes \ HANCORE"). Same shape as
# DERIVED_THEMES: new name -> upstream theme dir it is built from, retuned via
# adapt_config / THEME_CSS_SUBS / THEME_CSS_PATCHES keyed on the new name.
CUSTOM_THEMES = {
    "v2.1-4": "v2.1-2",
    "v2.1-2b": "v2.1-2",
    # (+ the Japan and Soft themes, registered from TOKYO_THEMES / SOFT_THEMES below)
}

# A custom theme's own colors. A derived theme otherwise inherits its parent's
# palette (it is extracted from the parent's css), so these REPLACE the
# extracted roles wholesale - every role the templates use - before anything
# is written: the bar's inlined @background/@foreground/@accent, rofi, kitty,
# dunst, starship, sway borders / niri focus ring and the polybar [colors]
# ini that the GTK (Rice-<name>), Neovim and VS Code generators read.
# star_* pin the starship prompt's three hue segments (starship_colors would
# otherwise fall back to accent mixes for a theme whose css lacks those hues).
CUSTOM_PALETTES = {
}

# The parent's leftover hardcoded colors (state colors, shadows, calendar
# spans) mapped onto the custom palette: old hex -> new hex, case-insensitive,
# applied to the parent's style.css, config.jsonc and bundled .css alike.
CUSTOM_RECOLOR = {
}

def recolor(text, name):
    for old, new in CUSTOM_RECOLOR.get(name, {}).items():
        text = re.sub(re.escape(old) + r"(?![0-9a-fA-F])", new, text, flags=re.I)
    return text

# Each generated theme dir gets a one-line "category" file the picker groups
# by. No extension on purpose: the switcher copies a theme's *.css siblings.
CATEGORY_FILE = "category"


# Per-theme CSS text substitutions, applied to the upstream stylesheet in place
# (before palette/workspace blocks are added). Used to retune a theme's own
# geometry when a value in the source css is the problem (an appended override
# can't lower a value a later, more-specific rule re-raises).
_V7_SLIM = [
    # v7/v7.1/v7.1a use a "floating pills" layout that stacks big vertical
    # margins + padding at 14px text, so the bar renders ~2x taller than the
    # v7.2+ themes. Slim the pills and drop the text to 12px so they keep the
    # same silhouette as v7.2.
    ("margin: 10px 5px", "margin: 2px 5px"),
    ("padding: 5px 12px", "padding: 2px 12px"),
    ("margin: 5px 2px", "margin: 2px 2px"),
    ("margin: 5px 0px", "margin: 2px 0px"),
    ("margin: 5px 0 5px 0px", "margin: 2px 0 2px 0px"),
    ("margin: 5px 6px", "margin: 2px 6px"),
    ("font-size: 14px", "font-size: 12px"),
]
# Height slims: these themes' content is taller than the shared BAR_HEIGHT (34),
# so without trimming waybar would clip them. Each cut targets that theme's
# tallest element (a container min-height, an oversized pill margin/padding, or
# - where the height is intrinsic Nerd-Font icon line-height - a 1-2px smaller
# font). Measured per theme by sweeping at the target height. Order matters
# where one find-string is a prefix of another (longest first).
THEME_CSS_SUBS = {
    "v7": _V7_SLIM,
    "v7.1": _V7_SLIM,
    "v7.1a": _V7_SLIM + [
        ("min-height: 30px", "min-height: 20px"),
        ("padding: 5px 10px", "padding: 2px 10px"),
        ("margin: 5px 0", "margin: 2px 0"),
        ("margin: 5px;", "margin: 2px;"),
    ],
    "v1.9d": [("min-height: 30px", "min-height: 18px"),
              ("margin: 1px 4px 2px 4px", "margin: 0px 4px 1px 4px")],
    "v2.1-1": [("margin: 4px 10px", "margin: 2px 10px")],
    "v2.9a": [("font-size: 14px", "font-size: 11px"),
              ("font-size: 12px", "font-size: 11px"),
              ("padding-top: 2px", "padding-top: 0px")],
    "v2.9c": [("margin: 4px 2px", "margin: 2px 2px")],
    "v2.9e": [("margin: 2px 17px 5px 8px", "margin: 1px 17px 1px 8px")],
    "v3.1a": [("min-height: 32px", "min-height: 22px"),
              ("margin: 2px 10px 5px 10px", "margin: 1px 10px 2px 10px")],
    "v3.1b": [("margin: 2px 5px 2px 5px", "margin: 1px 5px 1px 5px")],
    "v3.1c": [("margin: 5px 5px 2px 5px", "margin: 2px 5px 2px 5px")],
    "v3.1d": [("margin: 5px 5px 2px 5px", "margin: 2px 5px 2px 5px")],
    "v4": [("margin: 4px 4px 4px 4px", "margin: 2px 4px 2px 4px"),
           ("margin: 4px 4px", "margin: 2px 4px"),
           ("margin: 4px 0px", "margin: 2px 0px")],
    "v6.ab": [("min-height: 26px", "min-height: 20px"),
              ("margin: 2px 10px 5px 10px", "margin: 1px 10px 2px 10px")],
    "v6.b": [("padding: 10px 6px", "padding: 4px 6px")],
    "v6.cb": [("min-height: 30px", "min-height: 24px"),
              ("padding-top: 8px", "padding-top: 2px"),
              ("font-size: 12px", "font-size: 10px")],
    "v7.2a": [("min-height: 32px", "min-height: 27px")],
    "v7.2b": [("min-height: 32px", "min-height: 27px"),
              ("margin: 5px;", "margin: 2px;"),
              ("margin: 5px 4px", "margin: 2px 4px")],
}


# Sway port of the themes' bundled window_pill.py (drops the hyprctl /
# Hyprland-socket2 dependency, takes the pill's two hardcoded text
# colors from the theme's palette).
WINDOW_PILL_TEMPLATE = r"""#!/usr/bin/env python3
# Sway/niri port of HANCORE's bundled window_pill.py (was: hyprctl
# activewindow + Hyprland socket2). Polls the compositor twice a second -
# niri msg when NIRI_SOCKET is set (the niri rice shares this generator),
# swaymsg otherwise; the pill's two text colors come from this theme's palette.
import html
import json
import os
import re
import subprocess
import time

MAX_TITLE_LEN = 42
TOP_FG = "@ACCENT@"
BOTTOM_FG = "@TEXT@"


def focused_node(tree):
    if tree.get("focused"):
        return tree
    for node_type in ("nodes", "floating_nodes"):
        for child in tree.get(node_type, []):
            hit = focused_node(child)
            if hit is not None:
                return hit
    return None


NIRI = bool(os.environ.get("NIRI_SOCKET"))


def query(args):
    try:
        return json.loads(subprocess.check_output(
            args, text=True, stderr=subprocess.DEVNULL))
    except Exception:
        return None


def focused_window():
    # The focused window as a sway-tree-like node (app_id/name), or None.
    if NIRI:
        win = query(["niri", "msg", "-j", "focused-window"])
        if not win:
            return None
        return {"app_id": win.get("app_id"), "name": win.get("title") or ""}
    return focused_node(query(["swaymsg", "-t", "get_tree"]) or {})


def focused_workspace_name():
    if NIRI:
        for ws in query(["niri", "msg", "-j", "workspaces"]) or []:
            if ws.get("is_focused"):
                return ws.get("name") or str(ws.get("idx", "?"))
        return None
    for ws in query(["swaymsg", "-t", "get_workspaces"]) or []:
        if ws.get("focused"):
            return ws.get("name", "?")
    return None


def print_status():
    node = focused_window()
    if node is not None and (node.get("app_id") or node.get("window_properties", {}).get("class")):
        top_line = node.get("app_id") or node.get("window_properties", {}).get("class")
        title = node.get("name", "") or ""
        app_class = (top_line or "").lower()
        if "discord" in app_class or "vesktop" in app_class:
            title = re.sub(r"^\(\d+\)\s*", "", title)
            title = re.sub(r"^Discord\s*\|\s*", "", title)
        if len(title) > MAX_TITLE_LEN:
            title = title[:MAX_TITLE_LEN - 3] + "..."
        bottom_line = title
    else:
        top_line = "Desktop"
        bottom_line = "\u00A0"
        ws_name = focused_workspace_name()
        if ws_name is not None:
            top_line = "Workspace %s" % ws_name

    top_line = html.escape(top_line or "")
    bottom_line = html.escape(bottom_line)
    text = (
        "<span size='small' foreground='%s' rise='-1000'>%s</span>\n"
        "<span size='7500' weight='bold' foreground='%s'>%s</span>"
        % (TOP_FG, top_line, BOTTOM_FG, bottom_line)
    )
    print(json.dumps({
        "text": text,
        "class": "custom-window",
        "tooltip": "%s: %s" % (top_line, bottom_line),
    }), flush=True)


while True:
    print_status()
    time.sleep(0.5)
"""


def write_text(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")


# ------------------------------------------------------------------ tokyo --
# Japan themes, Tokyo and beyond (category Japan, their own picker submenu). Unlike the other derived themes
# these are NOT a recolored upstream bar: each gets its own layout and its own
# stylesheet from the templates below. Only the module definitions (exec
# paths, click actions, icons - already adapted to this rice) come from the
# parent, v7.2, which carries every module these bars use.
#
# Two layouts, both fully rounded:
#   "capsules" - three gradient-filled capsule islands: place + clock + media
#                on the left, the desktops alone in the middle, the stats on
#                the right (+ a small tray capsule).
#   "pills"    - every module its own rounded pill; the clock alone mid-bar.
# Japanese throughout: a kanji place-name badge (click = App
# Menu), a kanji label on every stat (時 time, 算 cpu, 記 memory, 音 volume,
# 網 network, 電 battery), a 月日 date and 一二三 desktop numerals. All colors
# are traditional Japanese colors (nippon-iro), named in the comments.
TOKYO_PARENT = "v7.2"

# Every pill of the "pills" layout, for a theme's extra_css that restyles them
# all at once (Koenji's sharp corners, Awa's stitched borders).
TOKYO_PILL_SEL = (
    "#custom-place, #workspaces, #mpris, #clock, #custom-weather, "
    "#custom-hayabune, #custom-claude-context, #cpu, #memory, #disk, #pulseaudio, "
    "#network, #battery, #bluetooth, #custom-power-profile, "
    "#custom-notification-silencing-indicator, #custom-caffeine, "
    "#custom-update, #custom-tray-arrow, #tray")

TOKYO_THEMES = {
    # 渋谷 Shibuya - the scramble crossing at night under the giant screens:
    # 瑠璃 lapis flowing into 躑躅 azalea magenta, 山吹 gold for the current
    # desktop, crosswalk-white on the right.
    "tokyo-shibuya": {
        "kanji": "渋谷", "romaji": "SHIBUYA", "layout": "capsules",
        "palette": {
            "base": "#141633", "mantle": "#0d0f24",
            "surface0": "#1f2350", "surface1": "#2d3268", "surface2": "#3e4482",
            "text": "#f4f1ff", "subtext": "#aeb1d8", "accent": "#e95295",
            "red": "#e83929", "green": "#3eb370", "yellow": "#f8b500",
            "blue": "#1e50a2", "cyan": "#4cb4e7", "teal": "#38b48b",
            "orange": "#ee7800", "pink": "#f09199", "lavender": "#a59aca",
            "star_cyan": "#4cb4e7", "star_pink": "#e95295", "star_blue": "#1e50a2",
        },
        "label": "#e95295", "clock_label": "#f8b500",
        "css": {
            "L_BG": "linear-gradient(90deg, #1e50a2, #e95295)", "L_FG": "#ffffff",
            "L_BORDER": "alpha(#ffffff, 0.25)",
            "C_BG": "#141633", "C_BORDER": "alpha(#e95295, 0.6)",
            "WS_FG": "#f4f1ff", "WS_EMPTY": "alpha(#f4f1ff, 0.35)",
            "WS_ACT_BG": "#f8b500", "WS_ACT_FG": "#141633",
            "R_BG": "linear-gradient(90deg, #ffffff, #d3cdf0)", "R_FG": "#141633",
            "R_BORDER": "alpha(#ffffff, 0.6)",
            "WARN": "#ee7800", "CRIT": "#e83929",
        },
    },
    # 新宿 Shinjuku - Kabukicho neon: 漆黒 lacquer-black pills edged in neon
    # 紅 crimson, 新橋 shinbashi-cyan labels, a crimson place sign.
    "tokyo-shinjuku": {
        "kanji": "新宿", "romaji": "KABUKICHO", "layout": "pills",
        "palette": {
            "base": "#0b0b14", "mantle": "#06060c",
            "surface0": "#161624", "surface1": "#24243a", "surface2": "#35355a",
            "text": "#f2f0ff", "subtext": "#a19fc4", "accent": "#ff2e7e",
            "red": "#ff3355", "green": "#2ef2a0", "yellow": "#ffe14a",
            "blue": "#4d7cff", "cyan": "#22e6ff", "teal": "#22e6ff",
            "orange": "#ff8c2e", "pink": "#ff5fd2", "lavender": "#b88cff",
            "star_cyan": "#22e6ff", "star_pink": "#ff2e7e", "star_blue": "#4d7cff",
        },
        "label": "#22e6ff", "clock_label": "#ff2e7e",
        "css": {
            "PILL_BG": "#12121e", "PILL_FG": "#f2f0ff",
            "PILL_BORDER": "alpha(#ff2e7e, 0.75)",
            "PILL_SHADOW": "0 0 5px alpha(#ff2e7e, 0.55)",
            "PLACE_BG": "#ff2e7e", "PLACE_FG": "#0b0b14", "PLACE_BORDER": "#ff2e7e",
            "CLOCK_BG": "#12121e", "CLOCK_FG": "#22e6ff", "CLOCK_BORDER": "#22e6ff",
            "WS_FG": "#f2f0ff", "WS_EMPTY": "alpha(#f2f0ff, 0.3)",
            "WS_ACT_BG": "#22e6ff", "WS_ACT_FG": "#0b0b14",
            "WARN": "#ffe14a", "CRIT": "#ff3355",
        },
    },
    # 浅草 Asakusa - the Kaminarimon gate: a solid 朱 vermilion capsule with
    # 金 gold trim, 漆 lacquer-black desktops, a 生成り washi-paper lantern on
    # the right with 墨 ink text and vermilion labels.
    "tokyo-asakusa": {
        "kanji": "雷門", "romaji": "ASAKUSA", "layout": "capsules",
        "palette": {
            "base": "#1f1414", "mantle": "#150d0d",
            "surface0": "#2e1e1c", "surface1": "#432b27", "surface2": "#5c3b35",
            "text": "#fbf6ea", "subtext": "#cdb8a0", "accent": "#d3381c",
            "red": "#c9171e", "green": "#6b8e3a", "yellow": "#e6b422",
            "blue": "#165e83", "cyan": "#2a83a2", "teal": "#47885e",
            "orange": "#eb6101", "pink": "#e9a1b0", "lavender": "#8f77b5",
            "star_cyan": "#e6b422", "star_pink": "#d3381c", "star_blue": "#165e83",
        },
        "label": "#d3381c", "clock_label": "#f5d77a",
        "css": {
            "L_BG": "#c9301a", "L_FG": "#fbf6ea", "L_BORDER": "#e6b422",
            "C_BG": "#1f1414", "C_BORDER": "alpha(#e6b422, 0.7)",
            "WS_FG": "#e6b422", "WS_EMPTY": "alpha(#e6b422, 0.35)",
            "WS_ACT_BG": "#d3381c", "WS_ACT_FG": "#fbf6ea",
            "R_BG": "linear-gradient(180deg, #fbf6ea, #efe2c6)", "R_FG": "#2b1d1a",
            "R_BORDER": "#e6b422",
            "WARN": "#eb6101", "CRIT": "#c9171e",
        },
    },
    # 中目黒 Nakameguro - sakura over the Meguro River: pale 桜 cherry-blossom
    # pills with 紫 plum text and 紅梅 plum-blossom labels, a 桜→藤 wisteria
    # clock, on a dusk-violet desktop.
    "tokyo-nakameguro": {
        "kanji": "中目黒", "romaji": "SAKURA", "layout": "pills",
        "palette": {
            "base": "#262033", "mantle": "#1b1726",
            "surface0": "#342c45", "surface1": "#463c5a", "surface2": "#5a4f70",
            "text": "#fdeff2", "subtext": "#c7b3c4", "accent": "#e8668e",
            "red": "#d6466f", "green": "#a8c97f", "yellow": "#ffd97a",
            "blue": "#89a6d8", "cyan": "#95cfd0", "teal": "#95cfd0",
            "orange": "#f6a77b", "pink": "#f7b7c7", "lavender": "#c6b2e6",
            "star_cyan": "#95cfd0", "star_pink": "#e8668e", "star_blue": "#89a6d8",
        },
        "label": "#d6466f", "clock_label": "#7a3b6a",
        "css": {
            "PILL_BG": "#fbe3ea", "PILL_FG": "#3b2a3f",
            "PILL_BORDER": "alpha(#ffffff, 0.7)",
            "PILL_SHADOW": "0 1px 3px alpha(#000000, 0.35)",
            "PLACE_BG": "#e8668e", "PLACE_FG": "#ffffff", "PLACE_BORDER": "#f7b7c7",
            "CLOCK_BG": "linear-gradient(90deg, #f9c6d4, #cbb8ea)", "CLOCK_FG": "#3b2a3f",
            "CLOCK_BORDER": "alpha(#ffffff, 0.7)",
            "WS_FG": "#3b2a3f", "WS_EMPTY": "alpha(#3b2a3f, 0.35)",
            "WS_ACT_BG": "#d6466f", "WS_ACT_FG": "#ffffff",
            "WARN": "#c2621f", "CRIT": "#b3203f",
        },
    },
    # 上野 Ueno - Ueno Park and the lotus of Shinobazu Pond: 萌葱 moegi →
    # 若竹 young-bamboo green on the left, 蓮 lotus-pink current desktop on
    # deep pond water, a lotus-petal capsule on the right.
    "tokyo-ueno": {
        "kanji": "上野", "romaji": "UENO PARK", "layout": "capsules",
        "palette": {
            "base": "#10201a", "mantle": "#0a1611",
            "surface0": "#1a3028", "surface1": "#264238", "surface2": "#35574a",
            "text": "#eef5e8", "subtext": "#a9c2ae", "accent": "#ee7f98",
            "red": "#d75455", "green": "#68be8d", "yellow": "#e6c35c",
            "blue": "#5b8fb9", "cyan": "#6ec5b8", "teal": "#38b48b",
            "orange": "#ec8d5c", "pink": "#f6b3c2", "lavender": "#b3a4d6",
            "star_cyan": "#6ec5b8", "star_pink": "#ee7f98", "star_blue": "#5b8fb9",
        },
        "label": "#c8456a", "clock_label": "#fde2e4",
        "css": {
            "L_BG": "linear-gradient(90deg, #006e54, #68be8d)", "L_FG": "#ffffff",
            "L_BORDER": "alpha(#ffffff, 0.25)",
            "C_BG": "#10201a", "C_BORDER": "alpha(#68be8d, 0.6)",
            "WS_FG": "#a8dcb8", "WS_EMPTY": "alpha(#a8dcb8, 0.35)",
            "WS_ACT_BG": "#ee7f98", "WS_ACT_FG": "#10201a",
            "R_BG": "linear-gradient(90deg, #fde2e4, #d8efd9)", "R_FG": "#10302a",
            "R_BORDER": "alpha(#ffffff, 0.6)",
            "WARN": "#c26a1f", "CRIT": "#b8262f",
        },
    },
    # 谷中銀座 Yanaka Ginza - the Showa-era shopping street at sunset, seen
    # from the 夕焼けだんだん steps: 生成り cream shop-sign pills with 焦茶
    # dark-brown text and 茜 madder labels, a 茜→橙→山吹 sunset place sign
    # with the neighborhood cat, and a dark 焦茶 clock.
    "tokyo-yanaka-ginza": {
        "kanji": "\U000f011b 谷中銀座", "romaji": "YANAKA", "layout": "pills",
        "palette": {
            "base": "#241b1f", "mantle": "#1a1316",
            "surface0": "#33282c", "surface1": "#46383c", "surface2": "#5c4a4e",
            "text": "#f8eee2", "subtext": "#cfb8a6", "accent": "#ee7800",
            "red": "#b7282e", "green": "#93a35a", "yellow": "#f8b500",
            "blue": "#6c84b5", "cyan": "#7fb1b0", "teal": "#7fb1b0",
            "orange": "#ee7800", "pink": "#e8a49b", "lavender": "#ac91b8",
            "star_cyan": "#f8b500", "star_pink": "#b7282e", "star_blue": "#6c84b5",
        },
        "label": "#b7282e", "clock_label": "#f8b500",
        "css": {
            "PILL_BG": "#f3e7d3", "PILL_FG": "#3b2a20",
            "PILL_BORDER": "alpha(#ffffff, 0.5)",
            "PILL_SHADOW": "0 1px 3px alpha(#000000, 0.4)",
            "PLACE_BG": "linear-gradient(90deg, #b7282e, #ee7800, #f8b500)",
            "PLACE_FG": "#ffffff", "PLACE_BORDER": "alpha(#ffffff, 0.4)",
            "CLOCK_BG": "#3b2a20", "CLOCK_FG": "#f8eee2", "CLOCK_BORDER": "#ee7800",
            "WS_FG": "#3b2a20", "WS_EMPTY": "alpha(#3b2a20, 0.35)",
            "WS_ACT_BG": "#b7282e", "WS_ACT_FG": "#f8eee2",
            "WARN": "#c26a00", "CRIT": "#b7282e",
        },
    },
    # 両国 Ryogoku - sumo at the Kokugikan and the Sumida River fireworks:
    # an 江戸紫 Edo-purple curtain capsule, 墨 ink-black desktops with a
    # 金 gold firework for the current one, and the 土俵 clay of the ring
    # on the right with 紅 crimson labels.
    "tokyo-ryogoku": {
        "kanji": "両国", "romaji": "SUMO", "layout": "capsules",
        "palette": {
            "base": "#17151f", "mantle": "#100e16",
            "surface0": "#24202f", "surface1": "#342e44", "surface2": "#463e5c",
            "text": "#f5f0e6", "subtext": "#b9b0c6", "accent": "#9b6fc4",
            "red": "#c53d43", "green": "#6a9a5b", "yellow": "#f2c14e",
            "blue": "#4a6fa5", "cyan": "#6aa6b8", "teal": "#5a9a8a",
            "orange": "#e0813a", "pink": "#d98ea6", "lavender": "#b9a3dc",
            "star_cyan": "#f2c14e", "star_pink": "#c53d43", "star_blue": "#745399",
        },
        "label": "#a8322f", "clock_label": "#f2c14e",
        "css": {
            "L_BG": "linear-gradient(90deg, #4b2a6e, #745399)", "L_FG": "#f5f0e6",
            "L_BORDER": "alpha(#f2c14e, 0.6)",
            "C_BG": "#17151f", "C_BORDER": "alpha(#9b6fc4, 0.7)",
            "WS_FG": "#d8c9ee", "WS_EMPTY": "alpha(#d8c9ee, 0.35)",
            "WS_ACT_BG": "#f2c14e", "WS_ACT_FG": "#17151f",
            "R_BG": "linear-gradient(180deg, #e3c79c, #c9a46f)", "R_FG": "#2a1c14",
            "R_BORDER": "alpha(#fff3dc, 0.55)",
            "WARN": "#9a4a00", "CRIT": "#8f1d22",
        },
    },
    # 代々木 Yoyogi - the forest of Meiji Jingu: deep 深緑 forest pills with
    # 若葉 young-leaf text and 銀杏 ginkgo-gold labels, the unpainted 檜
    # cypress torii as the place sign, and a ginkgo clock.
    "tokyo-yoyogi": {
        "kanji": "代々木", "romaji": "MEIJI JINGU", "layout": "pills",
        "palette": {
            "base": "#0f1a14", "mantle": "#0a120e",
            "surface0": "#1a2b22", "surface1": "#253d30", "surface2": "#335241",
            "text": "#edf3e4", "subtext": "#a9bfa5", "accent": "#f2c12e",
            "red": "#c8553d", "green": "#8cc06b", "yellow": "#f2c12e",
            "blue": "#5f8fb0", "cyan": "#7cbfae", "teal": "#4f9a7a",
            "orange": "#e39a3b", "pink": "#e0a3a0", "lavender": "#a9a3cf",
            "star_cyan": "#8cc06b", "star_pink": "#f2c12e", "star_blue": "#4f9a7a",
        },
        "label": "#f2c12e", "clock_label": "#1d3a1f",
        "css": {
            "PILL_BG": "#1a2e23", "PILL_FG": "#dcebd0",
            "PILL_BORDER": "alpha(#8cc06b, 0.45)",
            "PILL_SHADOW": "0 1px 3px alpha(#000000, 0.45)",
            "PLACE_BG": "linear-gradient(90deg, #a8764a, #d4a26a)", "PLACE_FG": "#fff8ec",
            "PLACE_BORDER": "alpha(#fff3dc, 0.45)",
            "CLOCK_BG": "linear-gradient(90deg, #f5d04a, #e6a817)", "CLOCK_FG": "#1d2a16",
            "CLOCK_BORDER": "alpha(#fff3c4, 0.6)",
            "WS_FG": "#dcebd0", "WS_EMPTY": "alpha(#dcebd0, 0.3)",
            "WS_ACT_BG": "#f2c12e", "WS_ACT_FG": "#0f1a14",
            "WARN": "#f2c12e", "CRIT": "#e0553d",
        },
    },
    # 秋葉原 Akihabara - Electric Town: the yellow shop signs with red
    # lettering, a wall of candy-colored arcade/anime pills (山吹 gold,
    # 若緑 green, 空色 sky, 菖蒲 iris, 桃 peach-pink, 橙 orange) on 紺 navy,
    # a green LED digital clock and an anime-pink current desktop.
    "tokyo-akihabara": {
        "kanji": "秋葉原", "romaji": "ELECTRIC TOWN", "layout": "pills",
        "palette": {
            "base": "#14112b", "mantle": "#0d0b1d",
            "surface0": "#221c45", "surface1": "#30285e", "surface2": "#41377a",
            "text": "#f3f0ff", "subtext": "#aaa3d6", "accent": "#ff4fa3",
            "red": "#e60033", "green": "#39ff88", "yellow": "#ffd800",
            "blue": "#6cc8ff", "cyan": "#5fe3ff", "teal": "#3ad6b0",
            "orange": "#ff9a3c", "pink": "#ff8fc7", "lavender": "#b48cff",
            "star_cyan": "#5fe3ff", "star_pink": "#ff4fa3", "star_blue": "#6cc8ff",
        },
        "label": "#14112b", "clock_label": "#ffd800",
        "css": {
            "PILL_BG": "#221c45", "PILL_FG": "#f3f0ff",
            "PILL_BORDER": "alpha(#ffffff, 0.18)",
            "PILL_SHADOW": "0 1px 3px alpha(#000000, 0.5)",
            "PLACE_BG": "#ffd800", "PLACE_FG": "#e60033", "PLACE_BORDER": "#e60033",
            "CLOCK_BG": "#0d0b1d", "CLOCK_FG": "#39ff88", "CLOCK_BORDER": "alpha(#39ff88, 0.7)",
            "WS_FG": "#f3f0ff", "WS_EMPTY": "alpha(#f3f0ff, 0.3)",
            "WS_ACT_BG": "#ff4fa3", "WS_ACT_FG": "#14112b",
            "WARN": "#e60033", "CRIT": "#e60033",
        },
        # each stat its own arcade color, dark text on top
        "extra_css": """
#custom-weather { background: #ffd800; color: #14112b; }
#custom-hayabune { background: #ff6ad5; color: #14112b; }
#custom-claude-context { background: #5fe3ff; color: #14112b; }
#cpu { background: #7ee081; color: #14112b; }
#memory { background: #6cc8ff; color: #14112b; }
#disk { background: #3ad6b0; color: #14112b; }
#pulseaudio { background: #b48cff; color: #14112b; }
#network { background: #ff8fc7; color: #14112b; }
#battery { background: #ff9a3c; color: #14112b; }
#battery.warning:not(.charging),
#battery.critical:not(.charging) { background: #e60033; color: #ffffff; }
#clock { box-shadow: 0 0 5px alpha(#39ff88, 0.45); }
""",
    },
    # 銀座 Ginza - the silver mint turned luxury avenue: an 漆黒 lacquer-black
    # shop front with 金 gold trim, the 和光 clock tower's gold for the current
    # desktop, and brushed 銀 silver on the right with antique-gold labels.
    "tokyo-ginza": {
        "kanji": "銀座", "romaji": "GINZA", "layout": "capsules",
        "palette": {
            "base": "#141416", "mantle": "#0c0c0e",
            "surface0": "#212125", "surface1": "#313137", "surface2": "#46464e",
            "text": "#f1f1f3", "subtext": "#b3b5bd", "accent": "#d9b25f",
            "red": "#c8505a", "green": "#8aa886", "yellow": "#e3c272",
            "blue": "#7f95b5", "cyan": "#9dbcc6", "teal": "#86a8a4",
            "orange": "#cf9457", "pink": "#d3a3ab", "lavender": "#aaa6c4",
            "star_cyan": "#c0c6ce", "star_pink": "#d9b25f", "star_blue": "#7f95b5",
        },
        "label": "#634510", "clock_label": "#d9b25f",
        "css": {
            "L_BG": "linear-gradient(180deg, #2b2b30, #121214)", "L_FG": "#f1f1f3",
            "L_BORDER": "#d9b25f",
            "C_BG": "#141416", "C_BORDER": "alpha(#c0c6ce, 0.6)",
            "WS_FG": "#dfe2e7", "WS_EMPTY": "alpha(#dfe2e7, 0.35)",
            "WS_ACT_BG": "#d9b25f", "WS_ACT_FG": "#141416",
            "R_BG": "linear-gradient(180deg, #f2f3f5, #c9cdd4)", "R_FG": "#1b1b1f",
            "R_BORDER": "alpha(#ffffff, 0.7)",
            "WARN": "#7d3c00", "CRIT": "#a01525",
        },
    },
    # 原宿 Harajuku - Takeshita Street's kawaii fashion and rainbow candy
    # floss: every stat its own pastel (檸檬 lemon, 桃 peach, 藤 wisteria, 薄荷
    # mint, 空 sky, 杏 apricot) with 茄子紺 aubergine text.
    "tokyo-harajuku": {
        "kanji": "原宿", "romaji": "KAWAII", "layout": "pills",
        "palette": {
            "base": "#2d2140", "mantle": "#21182f",
            "surface0": "#3c2d54", "surface1": "#4e3b6b", "surface2": "#634d85",
            "text": "#fff3fb", "subtext": "#cdb9dc", "accent": "#ff8fc8",
            "red": "#ff6b8e", "green": "#a5ecc5", "yellow": "#ffeb99",
            "blue": "#a6ccff", "cyan": "#a9eef0", "teal": "#8fe3d0",
            "orange": "#ffc09a", "pink": "#ffb3d9", "lavender": "#d4bbff",
            "star_cyan": "#a9eef0", "star_pink": "#ff8fc8", "star_blue": "#a6ccff",
        },
        "label": "#8a1f6a", "clock_label": "#8a1f6a",
        "css": {
            "PILL_BG": "#fff3fb", "PILL_FG": "#3a2352",
            "PILL_BORDER": "alpha(#ffffff, 0.8)",
            "PILL_SHADOW": "0 1px 3px alpha(#000000, 0.35)",
            "PLACE_BG": "linear-gradient(90deg, #ffb3d9, #d4bbff, #a6ccff)",
            "PLACE_FG": "#3a2352", "PLACE_BORDER": "#ffffff",
            "CLOCK_BG": "#ffffff", "CLOCK_FG": "#3a2352", "CLOCK_BORDER": "#ff8fc8",
            "WS_FG": "#3a2352", "WS_EMPTY": "alpha(#3a2352, 0.35)",
            "WS_ACT_BG": "#ff8fc8", "WS_ACT_FG": "#3a2352",
            "WARN": "#8a3a00", "CRIT": "#a8002f",
        },
        "extra_css": """
#custom-weather { background: #ffeb99; color: #3a2352; }
#custom-hayabune { background: #ffc4e1; color: #3a2352; }
#custom-claude-context { background: #dccaff; color: #3a2352; }
#cpu { background: #b5f0d0; color: #3a2352; }
#memory { background: #b9e6ff; color: #3a2352; }
#disk { background: #a9eef0; color: #3a2352; }
#pulseaudio { background: #ffd0b3; color: #3a2352; }
#network { background: #e3f5a8; color: #3a2352; }
#battery { background: #ffc4e1; color: #3a2352; }
#custom-claude-context.critical,
#custom-claude-context.halfday { color: #a8002f; }
#battery.warning:not(.charging),
#battery.critical:not(.charging) { background: #ff6b8e; color: #2d0f1c; }
""",
    },
    # 芝公園 Shiba Park - Tokyo Tower lit up at night: 黄丹 international
    # orange with white trim on the left, orange lights on a 濃紺 night sky
    # everywhere else.
    "tokyo-shiba-koen": {
        "kanji": "芝公園", "romaji": "TOKYO TOWER", "layout": "capsules",
        "palette": {
            "base": "#0e1428", "mantle": "#080c1a",
            "surface0": "#18203c", "surface1": "#253052", "surface2": "#36436c",
            "text": "#fff4ea", "subtext": "#a9b2cf", "accent": "#ff6a1f",
            "red": "#f0413a", "green": "#6fc08b", "yellow": "#ffc857",
            "blue": "#5a82d6", "cyan": "#74bfe0", "teal": "#5cb5ad",
            "orange": "#ff6a1f", "pink": "#ff9f8a", "lavender": "#a7a3e0",
            "star_cyan": "#ffc857", "star_pink": "#ff6a1f", "star_blue": "#5a82d6",
        },
        "label": "#ff8a4a", "clock_label": "#fff0c2",
        "css": {
            "L_BG": "linear-gradient(90deg, #a82c00, #c43f08)", "L_FG": "#ffffff",
            "L_BORDER": "#ffffff",
            "C_BG": "#0e1428", "C_BORDER": "alpha(#ff6a1f, 0.7)",
            "WS_FG": "#ffd9c2", "WS_EMPTY": "alpha(#ffd9c2, 0.35)",
            "WS_ACT_BG": "#ff6a1f", "WS_ACT_FG": "#0e1428",
            "R_BG": "linear-gradient(90deg, #0e1428, #1f2b52)", "R_FG": "#fff4ea",
            "R_BORDER": "alpha(#ff6a1f, 0.7)",
            "WARN": "#ffc857", "CRIT": "#ff7d75",
        },
    },
    # お台場 Odaiba - the island in Tokyo Bay: 深海 deep-sea water on the left,
    # a sea-foam current desktop, and the Rainbow Bridge's lights in pale
    # colors across the right.
    "tokyo-odaiba": {
        "kanji": "お台場", "romaji": "TOKYO BAY", "layout": "capsules",
        "palette": {
            "base": "#0b2233", "mantle": "#071824",
            "surface0": "#123247", "surface1": "#1c455f", "surface2": "#2a5c7b",
            "text": "#eafaff", "subtext": "#9fc3d1", "accent": "#3fd6cf",
            "red": "#f0647a", "green": "#7fdca4", "yellow": "#ffe08a",
            "blue": "#58a6e8", "cyan": "#5fe0e6", "teal": "#3fd6cf",
            "orange": "#ffae78", "pink": "#ff9fc0", "lavender": "#b6a8f0",
            "star_cyan": "#5fe0e6", "star_pink": "#ff9fc0", "star_blue": "#58a6e8",
        },
        "label": "#0a5878", "clock_label": "#8ff5ee",
        "css": {
            "L_BG": "linear-gradient(90deg, #0a3a5c, #0a687a)", "L_FG": "#ffffff",
            "L_BORDER": "alpha(#8ff5ee, 0.5)",
            "C_BG": "#0b2233", "C_BORDER": "alpha(#3fd6cf, 0.6)",
            "WS_FG": "#bdf1ee", "WS_EMPTY": "alpha(#bdf1ee, 0.35)",
            "WS_ACT_BG": "#3fd6cf", "WS_ACT_FG": "#0b2233",
            "R_BG": "linear-gradient(90deg, #ffd3dd, #ffe3c4, #fdf6c3, #cdf3d4, #c6e9fb, #dcd3fa)",
            "R_FG": "#0b2233", "R_BORDER": "alpha(#ffffff, 0.7)",
            "WARN": "#8a3f00", "CRIT": "#a8122f",
        },
    },
    # 築地 Tsukiji - the fish market: crushed-ice pills with 藍 indigo text, an
    # indigo 暖簾 noren curtain for the sign and the clock, and 鮭 salmon for
    # the labels and the current desktop.
    "tokyo-tsukiji": {
        "kanji": "築地", "romaji": "FISH MARKET", "layout": "pills",
        "palette": {
            "base": "#13233a", "mantle": "#0d1929",
            "surface0": "#1d3350", "surface1": "#2a4669", "surface2": "#3b5c84",
            "text": "#eef6fa", "subtext": "#a9bfd1", "accent": "#fa8a6b",
            "red": "#e2504a", "green": "#86b98c", "yellow": "#f0cf7a",
            "blue": "#5b8ec4", "cyan": "#8fcbdc", "teal": "#6fb3b0",
            "orange": "#fa8a6b", "pink": "#f7b3a4", "lavender": "#a8afd8",
            "star_cyan": "#8fcbdc", "star_pink": "#fa8a6b", "star_blue": "#5b8ec4",
        },
        "label": "#b5381c", "clock_label": "#ffb59e",
        "css": {
            "PILL_BG": "linear-gradient(180deg, #f6fbfd, #dbe9f0)", "PILL_FG": "#16304f",
            "PILL_BORDER": "alpha(#ffffff, 0.8)",
            "PILL_SHADOW": "0 1px 3px alpha(#000000, 0.35)",
            "PLACE_BG": "#1d4477", "PLACE_FG": "#ffffff", "PLACE_BORDER": "#dbe9f0",
            "CLOCK_BG": "#1d4477", "CLOCK_FG": "#ffffff", "CLOCK_BORDER": "#dbe9f0",
            "WS_FG": "#16304f", "WS_EMPTY": "alpha(#16304f, 0.35)",
            "WS_ACT_BG": "#fa8a6b", "WS_ACT_FG": "#13233a",
            "WARN": "#8f4700", "CRIT": "#b01225",
        },
    },
    # 下北沢 Shimokitazawa - secondhand shops, record stores and tiny live
    # houses: worn 縹 denim pills with cream lettering, 芥子 mustard labels
    # like jeans stitching, and a rust-red 錆 shop sign.
    "tokyo-shimokitazawa": {
        "kanji": "下北沢", "romaji": "VINTAGE", "layout": "pills",
        "palette": {
            "base": "#1c2733", "mantle": "#141c26",
            "surface0": "#283747", "surface1": "#37495d", "surface2": "#4a6079",
            "text": "#f6ecd6", "subtext": "#bcbfb9", "accent": "#e3ab3f",
            "red": "#c4533a", "green": "#8fa262", "yellow": "#e3ab3f",
            "blue": "#6d93b8", "cyan": "#86b5b8", "teal": "#5f9d97",
            "orange": "#d97e3f", "pink": "#d99a8b", "lavender": "#a497b8",
            "star_cyan": "#86b5b8", "star_pink": "#c4533a", "star_blue": "#6d93b8",
        },
        "label": "#f7c65c", "clock_label": "#7a2f14",
        "css": {
            "PILL_BG": "linear-gradient(180deg, #3a5774, #2f4963)", "PILL_FG": "#f9f0dc",
            "PILL_BORDER": "alpha(#f7c65c, 0.55)",
            "PILL_SHADOW": "0 1px 3px alpha(#000000, 0.45)",
            "PLACE_BG": "#a63f24", "PLACE_FG": "#f9f0dc", "PLACE_BORDER": "#e3ab3f",
            "CLOCK_BG": "#e3ab3f", "CLOCK_FG": "#2a1c10", "CLOCK_BORDER": "#f9f0dc",
            "WS_FG": "#f9f0dc", "WS_EMPTY": "alpha(#f9f0dc, 0.35)",
            "WS_ACT_BG": "#e3ab3f", "WS_ACT_FG": "#1c2733",
            "WARN": "#ffd27a", "CRIT": "#ffc0b0",
        },
    },
    # 神楽坂 Kagurazaka - the old geisha quarter's stone lanes after dark:
    # 黒塀 black-fence pills edged in lamplight, a glowing 提灯 paper lantern
    # as the sign, and a 蘇芳 sappanwood-red clock.
    "tokyo-kagurazaka": {
        "kanji": "神楽坂", "romaji": "LANTERNS", "layout": "pills",
        "palette": {
            "base": "#1a1412", "mantle": "#110d0b",
            "surface0": "#2a211d", "surface1": "#3c302a", "surface2": "#54443b",
            "text": "#f7e9cf", "subtext": "#c2ab90", "accent": "#f2a541",
            "red": "#c04a50", "green": "#93a06a", "yellow": "#f6c667",
            "blue": "#7d8fb0", "cyan": "#92b3ae", "teal": "#7a9f94",
            "orange": "#f2a541", "pink": "#d99a94", "lavender": "#a891b0",
            "star_cyan": "#f6c667", "star_pink": "#c04a50", "star_blue": "#7d8fb0",
        },
        "label": "#f2a541", "clock_label": "#f6c667",
        "css": {
            "PILL_BG": "#1f1815", "PILL_FG": "#f7e9cf",
            "PILL_BORDER": "alpha(#f2a541, 0.5)",
            "PILL_SHADOW": "0 1px 4px alpha(#f2a541, 0.3)",
            "PLACE_BG": "linear-gradient(180deg, #fdebb8, #f2a541)", "PLACE_FG": "#3a1a0c",
            "PLACE_BORDER": "#fdebb8",
            "CLOCK_BG": "#7d2233", "CLOCK_FG": "#fbeedb", "CLOCK_BORDER": "alpha(#f6c667, 0.7)",
            "WS_FG": "#f7e9cf", "WS_EMPTY": "alpha(#f7e9cf, 0.3)",
            "WS_ACT_BG": "#f2a541", "WS_ACT_FG": "#1a1412",
            "WARN": "#f6c667", "CRIT": "#ff8a80",
        },
    },
    # 押上 Oshiage - Tokyo Skytree's two night lightings: 粋 iki (the pale
    # 水色 blue of the Sumida River) flowing into 雅 miyabi (江戸紫 Edo
    # purple) on the left, an iki-blue current desktop on the night sky, and
    # the tower's white steel on the right with Edo-purple labels.
    "tokyo-oshiage": {
        "kanji": "押上", "romaji": "SKYTREE", "layout": "capsules",
        "palette": {
            "base": "#0d1022", "mantle": "#080a17",
            "surface0": "#171b36", "surface1": "#23284c", "surface2": "#333a66",
            "text": "#eef4ff", "subtext": "#a6afd3", "accent": "#8fd3f4",
            "red": "#e0566b", "green": "#6cc39a", "yellow": "#f2d27a",
            "blue": "#5b8be0", "cyan": "#8fd3f4", "teal": "#5fbfb8",
            "orange": "#f09a5e", "pink": "#d99ad6", "lavender": "#a68be0",
            "star_cyan": "#8fd3f4", "star_pink": "#b07ad8", "star_blue": "#5b8be0",
        },
        "label": "#6b3fa0", "clock_label": "#cdeeff",
        "css": {
            "L_BG": "linear-gradient(90deg, #1f6fa8, #5e3f99)", "L_FG": "#ffffff",
            "L_BORDER": "alpha(#cdeeff, 0.45)",
            "C_BG": "#0d1022", "C_BORDER": "alpha(#8fd3f4, 0.6)",
            "WS_FG": "#cfe6ff", "WS_EMPTY": "alpha(#cfe6ff, 0.35)",
            "WS_ACT_BG": "#8fd3f4", "WS_ACT_FG": "#0d1022",
            "R_BG": "linear-gradient(90deg, #e6f5fd, #e2d8f4)", "R_FG": "#1a1638",
            "R_BORDER": "alpha(#ffffff, 0.6)",
            "WARN": "#9a4a00", "CRIT": "#b0122f",
        },
        "extra_css": """
#tk-left { box-shadow: 0 0 6px alpha(#8fd3f4, 0.35); }
""",
    },
    # 新橋 Shimbashi - after-work yakitori under the railway arches: a
    # 炭 binchotan-charcoal capsule glowing at the edge like embers, a
    # 赤提灯 red-lantern current desktop, and a mug of beer on the right
    # (泡 foam over 琥珀 amber) with soy-red labels.
    "tokyo-shimbashi": {
        "kanji": "新橋", "romaji": "YAKITORI", "layout": "capsules",
        "palette": {
            "base": "#161312", "mantle": "#0e0c0b",
            "surface0": "#24201e", "surface1": "#35302c", "surface2": "#4a433e",
            "text": "#f6ead6", "subtext": "#bfae98", "accent": "#ff6a1f",
            "red": "#d8312a", "green": "#8fa35a", "yellow": "#f2b33d",
            "blue": "#6f8fb0", "cyan": "#8fb8b5", "teal": "#6f9f8f",
            "orange": "#ff6a1f", "pink": "#e59a8a", "lavender": "#a593ad",
            "star_cyan": "#f2b33d", "star_pink": "#d8312a", "star_blue": "#6f8fb0",
        },
        "label": "#9b1c14", "clock_label": "#ff8a3d",
        "css": {
            "L_BG": "linear-gradient(180deg, #3a3532, #1a1715)", "L_FG": "#f6ead6",
            "L_BORDER": "alpha(#ff6a1f, 0.8)",
            "C_BG": "#161312", "C_BORDER": "alpha(#ff6a1f, 0.45)",
            "WS_FG": "#f0d9b8", "WS_EMPTY": "alpha(#f0d9b8, 0.35)",
            "WS_ACT_BG": "#d8312a", "WS_ACT_FG": "#fff4e6",
            "R_BG": "linear-gradient(180deg, #fffaf0 0%, #fff3d6 22%, #f6c24a 26%, #e39a1c 100%)",
            "R_FG": "#2a1606", "R_BORDER": "alpha(#fff6e0, 0.85)",
            "WARN": "#7a2a00", "CRIT": "#8f1010",
        },
        "extra_css": """
#tk-left { box-shadow: 0 0 6px alpha(#ff5a1f, 0.45); }
""",
    },
    # 祇園 Gion - the teahouse lanes of Kyoto's geisha district: pills of
    # 弁柄 bengara-red latticework with 簪 hairpin-gold labels, a sign in
    # 白粉 white face powder with 紅 lip-red letters, a black lacquer obi
    # clock, and a powder-white current desktop.
    "kyoto-gion": {
        "kanji": "祇園", "romaji": "MAIKO", "layout": "pills",
        "palette": {
            "base": "#1a0f0e", "mantle": "#120a09",
            "surface0": "#2a1816", "surface1": "#3e2420", "surface2": "#55332d",
            "text": "#fbf3ea", "subtext": "#cdb3a6", "accent": "#d7003a",
            "red": "#d7003a", "green": "#7f9a6a", "yellow": "#e8c46a",
            "blue": "#6c7fae", "cyan": "#8fb3b3", "teal": "#6f9a8c",
            "orange": "#d8783f", "pink": "#f0a6b4", "lavender": "#b29ac4",
            "star_cyan": "#e8c46a", "star_pink": "#d7003a", "star_blue": "#6c7fae",
        },
        "label": "#f0c96a", "clock_label": "#e8c46a",
        "css": {
            "PILL_BG": "repeating-linear-gradient(90deg, #8e3526 0px, #8e3526 6px, #74271b 6px, #74271b 7px)",
            "PILL_FG": "#fbf3ea", "PILL_BORDER": "alpha(#f0c96a, 0.4)",
            "PILL_SHADOW": "0 1px 3px alpha(#000000, 0.45)",
            "PLACE_BG": "#fbf6ef", "PLACE_FG": "#c8002f", "PLACE_BORDER": "#d7003a",
            "CLOCK_BG": "linear-gradient(180deg, #2a2222, #0f0b0b)", "CLOCK_FG": "#fbf3ea",
            "CLOCK_BORDER": "#e8c46a",
            "WS_FG": "#fbf3ea", "WS_EMPTY": "alpha(#fbf3ea, 0.4)",
            "WS_ACT_BG": "#fbf6ef", "WS_ACT_FG": "#9a1a22",
            "WARN": "#ffd27a", "CRIT": "#ffb8c0",
        },
    },
    # 伏見稲荷 Fushimi Inari - the tunnel of a thousand torii: every pill a
    # 朱 vermilion gate with its black 笠木 top beam and the donors' names
    # inked in 墨 black for labels, a 白狐 white-fox sign and a 苔 moss
    # clock from the mountain path.
    "kyoto-fushimi-inari": {
        "kanji": "伏見稲荷", "romaji": "SENBON TORII", "layout": "pills",
        "palette": {
            "base": "#1b1411", "mantle": "#120d0b",
            "surface0": "#2a1f1a", "surface1": "#3d2d25", "surface2": "#554035",
            "text": "#fff3e8", "subtext": "#d1b6a2", "accent": "#e8461a",
            "red": "#e8461a", "green": "#6f8f4a", "yellow": "#f2c14e",
            "blue": "#5f7fa8", "cyan": "#7fb0a8", "teal": "#5f9a80",
            "orange": "#f07a2a", "pink": "#f0a08a", "lavender": "#a894b8",
            "star_cyan": "#f2c14e", "star_pink": "#e8461a", "star_blue": "#5f7fa8",
        },
        "label": "#1c1210", "clock_label": "#ffb07a",
        "css": {
            "PILL_BG": "linear-gradient(180deg, #1c1210 0%, #1c1210 17%, #ea5320 18%, #c93c12 100%)",
            "PILL_FG": "#fff6ec", "PILL_BORDER": "alpha(#1c1210, 0.85)",
            "PILL_SHADOW": "0 1px 3px alpha(#000000, 0.5)",
            "PLACE_BG": "#f6f1e6", "PLACE_FG": "#c93c12", "PLACE_BORDER": "#ea5320",
            "CLOCK_BG": "linear-gradient(180deg, #4f6b3a, #34492a)", "CLOCK_FG": "#f6f1e6",
            "CLOCK_BORDER": "alpha(#ea5320, 0.7)",
            "WS_FG": "#fff6ec", "WS_EMPTY": "alpha(#fff6ec, 0.45)",
            "WS_ACT_BG": "#1c1210", "WS_ACT_FG": "#ffb07a",
            "WARN": "#ffe48a", "CRIT": "#ffe14a",
        },
        "extra_css": """
#battery.warning:not(.charging),
#battery.critical:not(.charging) { background: #1c1210; color: #ff7a4a; }
""",
    },
    # 道頓堀 Dotonbori - Osaka's canal of signs, where you 食い倒れ eat until
    # you drop: the giant crab's 蟹 red-orange on the left, dark canal water
    # with neon reflections for the desktops (a yellow-neon current one), and
    # the running man's 空色 sky blue on the right with crab-red labels.
    "osaka-dotonbori": {
        "kanji": "道頓堀", "romaji": "KUIDAORE", "layout": "capsules",
        "palette": {
            "base": "#0b1a2e", "mantle": "#071222",
            "surface0": "#12263f", "surface1": "#1c3554", "surface2": "#2a4a6f",
            "text": "#f2f6ff", "subtext": "#a5b6cf", "accent": "#ffd23f",
            "red": "#e8352a", "green": "#5fd38a", "yellow": "#ffd23f",
            "blue": "#3fa0e8", "cyan": "#6fd6f2", "teal": "#3fc0b0",
            "orange": "#ff8a2a", "pink": "#ff7ab0", "lavender": "#a88cf0",
            "star_cyan": "#6fd6f2", "star_pink": "#e8352a", "star_blue": "#3fa0e8",
        },
        "label": "#c8102e", "clock_label": "#ffd23f",
        "css": {
            "L_BG": "linear-gradient(90deg, #c8241c, #ee5a1c)", "L_FG": "#fff6e8",
            "L_BORDER": "alpha(#ffd23f, 0.75)",
            "C_BG": "#0b1a2e", "C_BORDER": "alpha(#6fd6f2, 0.6)",
            "WS_FG": "#cfe8ff", "WS_EMPTY": "alpha(#cfe8ff, 0.35)",
            "WS_ACT_BG": "#ffd23f", "WS_ACT_FG": "#0b1a2e",
            "R_BG": "linear-gradient(90deg, #a6e0fa, #eef9ff)", "R_FG": "#0b1a2e",
            "R_BORDER": "alpha(#ffffff, 0.75)",
            "WARN": "#8a3a00", "CRIT": "#a0101f",
        },
        "extra_css": """
#tk-left { box-shadow: 0 0 6px alpha(#ff5a1f, 0.5); }
#workspaces { box-shadow: 0 0 5px alpha(#6fd6f2, 0.35); }
""",
    },
    # 富士山 Fuji from Lake Kawaguchi, as Hokusai printed it: the Great
    # Wave's ベロ藍 Prussian blue with foam-white trim on the left, 和紙
    # washi-paper desktops with an 赤富士 red-Fuji current one, and the
    # dawn sky warming into the red mountain on the right.
    "fuji-kawaguchiko": {
        "kanji": "富士山", "romaji": "KAWAGUCHIKO", "layout": "capsules",
        "palette": {
            "base": "#10203a", "mantle": "#0a172b",
            "surface0": "#1a2f50", "surface1": "#264068", "surface2": "#355584",
            "text": "#f4ecd8", "subtext": "#b9b9b0", "accent": "#c4452f",
            "red": "#c4452f", "green": "#6f9a6a", "yellow": "#e8c27a",
            "blue": "#2f5f9a", "cyan": "#8fb8d0", "teal": "#5f9a98",
            "orange": "#d9763a", "pink": "#e0a08f", "lavender": "#9a98c8",
            "star_cyan": "#8fb8d0", "star_pink": "#c4452f", "star_blue": "#2f5f9a",
        },
        "label": "#1a3f7a", "clock_label": "#e8c27a",
        "css": {
            "L_BG": "linear-gradient(90deg, #0e2a55, #2f5f9a)", "L_FG": "#f6f1e2",
            "L_BORDER": "#f6f1e2",
            "C_BG": "#efe3c8", "C_BORDER": "alpha(#1a3f7a, 0.6)",
            "WS_FG": "#1a3f7a", "WS_EMPTY": "alpha(#1a3f7a, 0.4)",
            "WS_ACT_BG": "#c4452f", "WS_ACT_FG": "#f6f1e2",
            "R_BG": "linear-gradient(90deg, #f3e2b8, #eab08a)", "R_FG": "#2a1a14",
            "R_BORDER": "alpha(#fff6e0, 0.7)",
            "WARN": "#8a2a00", "CRIT": "#a0101f",
        },
    },
    # ねぶた Nebuta - Aomori's summer festival of giant paper warriors lit
    # from inside: glowing 和紙 paper pills outlined in 墨 ink like the
    # floats' painted lines, a bold 紅 red sign, a 群青 ultramarine clock,
    # and a red current desktop.
    "aomori-nebuta": {
        "kanji": "ねぶた", "romaji": "AOMORI", "layout": "pills",
        "palette": {
            "base": "#0c0d1a", "mantle": "#07080f",
            "surface0": "#171a2e", "surface1": "#232843", "surface2": "#33395c",
            "text": "#fff8e6", "subtext": "#b8b6c8", "accent": "#e0262b",
            "red": "#e0262b", "green": "#2f9a4f", "yellow": "#f6c12a",
            "blue": "#1f5fb8", "cyan": "#3fb0d8", "teal": "#2fa08a",
            "orange": "#f07a1a", "pink": "#f07aa0", "lavender": "#8f6fd0",
            "star_cyan": "#f6c12a", "star_pink": "#e0262b", "star_blue": "#1f5fb8",
        },
        "label": "#d0141f", "clock_label": "#ffe48a",
        "css": {
            "PILL_BG": "linear-gradient(180deg, #fffbea, #ffe9a6)", "PILL_FG": "#15110c",
            "PILL_BORDER": "#15110c",
            "PILL_SHADOW": "0 0 7px alpha(#ffcf5a, 0.65)",
            "PLACE_BG": "#e0262b", "PLACE_FG": "#fff8e6", "PLACE_BORDER": "#15110c",
            "CLOCK_BG": "#1f4fb0", "CLOCK_FG": "#fff8e6", "CLOCK_BORDER": "#15110c",
            "WS_FG": "#15110c", "WS_EMPTY": "alpha(#15110c, 0.35)",
            "WS_ACT_BG": "#e0262b", "WS_ACT_FG": "#fff8e6",
            "WARN": "#a04a00", "CRIT": "#c0101a",
        },
    },
    # 地獄 Jigoku - Beppu's "hells", hot springs too hot to bathe in: pills
    # of the 海地獄 sea hell's cobalt water, the 血の池地獄 blood-pond hell's
    # red as the sign, a clock of 湯気 steam, and steam rising off every pill.
    "beppu-jigoku": {
        "kanji": "地獄", "romaji": "BEPPU ONSEN", "layout": "pills",
        "palette": {
            "base": "#0a1a2e", "mantle": "#06111f",
            "surface0": "#10263f", "surface1": "#183554", "surface2": "#24496f",
            "text": "#f2f8fc", "subtext": "#a8bccf", "accent": "#2f8fe0",
            "red": "#b8241c", "green": "#6fc0a0", "yellow": "#f0d080",
            "blue": "#2f8fe0", "cyan": "#7fd0f0", "teal": "#4fb8b8",
            "orange": "#e8704a", "pink": "#f0a0a0", "lavender": "#a0a8e0",
            "star_cyan": "#7fd0f0", "star_pink": "#b8241c", "star_blue": "#2f8fe0",
        },
        "label": "#ffc4b4", "clock_label": "#b8241c",
        "css": {
            "PILL_BG": "linear-gradient(180deg, #2f9ae6, #1a6cc0)", "PILL_FG": "#ffffff",
            "PILL_BORDER": "alpha(#e8f6ff, 0.55)",
            "PILL_SHADOW": "0 0 7px alpha(#e8f6ff, 0.35)",
            "PLACE_BG": "linear-gradient(180deg, #c42a1e, #8f1712)", "PLACE_FG": "#fff0ea",
            "PLACE_BORDER": "alpha(#e8f6ff, 0.7)",
            "CLOCK_BG": "linear-gradient(180deg, #ffffff, #dce8f0)", "CLOCK_FG": "#0a2a4a",
            "CLOCK_BORDER": "alpha(#ffffff, 0.8)",
            "WS_FG": "#ffffff", "WS_EMPTY": "alpha(#ffffff, 0.45)",
            "WS_ACT_BG": "#f2f8fc", "WS_ACT_FG": "#1a5fb0",
            "WARN": "#ffe08a", "CRIT": "#ffd0c4",
        },
        "extra_css": """
#battery.warning:not(.charging),
#battery.critical:not(.charging) { background: #b8241c; color: #ffffff; }
""",
    },
    # 神保町 Jimbocho - the secondhand book town: pills of 古紙 aged paper
    # with sepia ink and 千歳緑 bookcloth-green labels, an 臙脂 oxblood
    # cloth binding with gilt letters for the sign, a leather clock.
    "tokyo-jimbocho": {
        "kanji": "神保町", "romaji": "BOOK TOWN", "layout": "pills",
        "palette": {
            "base": "#1e1812", "mantle": "#15110c",
            "surface0": "#2c241b", "surface1": "#3e3326", "surface2": "#554636",
            "text": "#f3e8cf", "subtext": "#c4b293", "accent": "#e8c87a",
            "red": "#9a3434", "green": "#4f7a52", "yellow": "#e8c87a",
            "blue": "#5f7a9a", "cyan": "#7fa5a0", "teal": "#5f8f7a",
            "orange": "#c9803f", "pink": "#c99a8f", "lavender": "#9a8fae",
            "star_cyan": "#e8c87a", "star_pink": "#9a3434", "star_blue": "#4f7a52",
        },
        "label": "#2f5a3c", "clock_label": "#e8c87a",
        "css": {
            "PILL_BG": "linear-gradient(180deg, #f1e5c6, #e0cca0)", "PILL_FG": "#3a2a18",
            "PILL_BORDER": "alpha(#8a6a3e, 0.55)",
            "PILL_SHADOW": "0 1px 3px alpha(#000000, 0.4)",
            "PLACE_BG": "linear-gradient(180deg, #7a3030, #5c2222)", "PLACE_FG": "#f0d48a",
            "PLACE_BORDER": "#e8c87a",
            "CLOCK_BG": "linear-gradient(180deg, #3e2e22, #261b13)", "CLOCK_FG": "#f3e8cf",
            "CLOCK_BORDER": "alpha(#e8c87a, 0.6)",
            "WS_FG": "#3a2a18", "WS_EMPTY": "alpha(#3a2a18, 0.35)",
            "WS_ACT_BG": "#2f5a3c", "WS_ACT_FG": "#f3e8cf",
            "WARN": "#8a4a00", "CRIT": "#9a1a1a",
        },
    },
    # 丸の内 Marunouchi - Tokyo Station's 1914 red-brick front: a 煉瓦 brick
    # capsule trimmed in white stone, a slate dome with a 青緑 verdigris
    # current desktop, and white granite on the right with brick labels.
    "tokyo-marunouchi": {
        "kanji": "丸の内", "romaji": "TOKYO STATION", "layout": "capsules",
        "palette": {
            "base": "#161b21", "mantle": "#0f1318",
            "surface0": "#212831", "surface1": "#2f3843", "surface2": "#414c59",
            "text": "#f6f1e6", "subtext": "#b2b4b4", "accent": "#7fb8a8",
            "red": "#b5502f", "green": "#7fb8a8", "yellow": "#e8c98a",
            "blue": "#6a8cb0", "cyan": "#8fc4c0", "teal": "#6fa89a",
            "orange": "#d07a4a", "pink": "#d8a090", "lavender": "#a0a0c4",
            "star_cyan": "#7fb8a8", "star_pink": "#b5502f", "star_blue": "#6a8cb0",
        },
        "label": "#9a3b22", "clock_label": "#f6e3b0",
        "css": {
            "L_BG": "linear-gradient(180deg, #b8532f, #8c3820)", "L_FG": "#fdf8ee",
            "L_BORDER": "#f2eee4",
            "C_BG": "#2b3640", "C_BORDER": "alpha(#7fb8a8, 0.6)",
            "WS_FG": "#dfe6e6", "WS_EMPTY": "alpha(#dfe6e6, 0.35)",
            "WS_ACT_BG": "#7fb8a8", "WS_ACT_FG": "#161b21",
            "R_BG": "linear-gradient(180deg, #f7f4ed, #e0dbd0)", "R_FG": "#2b2620",
            "R_BORDER": "alpha(#ffffff, 0.7)",
            "WARN": "#8a4000", "CRIT": "#a0101f",
        },
    },
    # 六本木 Roppongi - the art district at midnight: a 牡丹 peony-magenta to
    # violet capsule, black-glass desktops with a 銀 silver current one, and
    # dark tower glass on the right with magenta labels.
    "tokyo-roppongi": {
        "kanji": "六本木", "romaji": "MIDNIGHT", "layout": "capsules",
        "palette": {
            "base": "#0b0b10", "mantle": "#060609",
            "surface0": "#16161e", "surface1": "#23232f", "surface2": "#343445",
            "text": "#eef0f6", "subtext": "#a4a7b8", "accent": "#ff4fb0",
            "red": "#ff4f6a", "green": "#5fd8a8", "yellow": "#ffd86a",
            "blue": "#6a8cff", "cyan": "#6fd8f0", "teal": "#4fc0b0",
            "orange": "#ff9a5a", "pink": "#ff4fb0", "lavender": "#9a7aff",
            "star_cyan": "#dfe3ea", "star_pink": "#ff4fb0", "star_blue": "#6a5aff",
        },
        "label": "#ff4fb0", "clock_label": "#ffd6ef",
        "css": {
            "L_BG": "linear-gradient(90deg, #c8146f, #5a2bd0)", "L_FG": "#ffffff",
            "L_BORDER": "alpha(#ffffff, 0.3)",
            "C_BG": "#0b0b10", "C_BORDER": "alpha(#dfe3ea, 0.55)",
            "WS_FG": "#dfe3ea", "WS_EMPTY": "alpha(#dfe3ea, 0.35)",
            "WS_ACT_BG": "#dfe3ea", "WS_ACT_FG": "#0b0b10",
            "R_BG": "linear-gradient(90deg, #15161c, #241a2c)", "R_FG": "#eef0f6",
            "R_BORDER": "alpha(#ff4fb0, 0.6)",
            "WARN": "#ffd86a", "CRIT": "#ff6a7a",
        },
    },
    # 高円寺 Koenji - punk live houses and photocopied flyers: square-cornered
    # 墨 black pills taped in safety yellow, a yellow sign with black letters
    # and a torn-poster 紅 red clock.
    "tokyo-koenji": {
        "kanji": "高円寺", "romaji": "PUNK", "layout": "pills",
        "palette": {
            "base": "#111111", "mantle": "#0a0a0a",
            "surface0": "#1c1c1c", "surface1": "#2a2a2a", "surface2": "#3c3c3c",
            "text": "#f2f0ea", "subtext": "#b0aea6", "accent": "#ffd400",
            "red": "#e0201c", "green": "#7ac74f", "yellow": "#ffd400",
            "blue": "#4f8fe0", "cyan": "#5fc8d8", "teal": "#4fb0a0",
            "orange": "#ff8a1c", "pink": "#ff6a9a", "lavender": "#a08ad8",
            "star_cyan": "#ffd400", "star_pink": "#e0201c", "star_blue": "#f2f0ea",
        },
        "label": "#ffd400", "clock_label": "#ffd400",
        "css": {
            "PILL_BG": "#141414", "PILL_FG": "#f2f0ea",
            "PILL_BORDER": "#ffd400",
            "PILL_SHADOW": "2px 2px 0 alpha(#ffd400, 0.35)",
            "PLACE_BG": "#ffd400", "PLACE_FG": "#111111", "PLACE_BORDER": "#111111",
            "CLOCK_BG": "#e0201c", "CLOCK_FG": "#ffffff", "CLOCK_BORDER": "#111111",
            "WS_FG": "#f2f0ea", "WS_EMPTY": "alpha(#f2f0ea, 0.35)",
            "WS_ACT_BG": "#ffd400", "WS_ACT_FG": "#111111",
            "WARN": "#ff8a1c", "CRIT": "#ff4a44",
        },
        "extra_css": TOKYO_PILL_SEL + """ { border-radius: 3px; }
#workspaces button { border-radius: 2px; }
""",
    },
    # 池袋 Ikebukuro - Otome Road's anime shops and idol concerts: dark
    # concert-hall pills, each edged by a different glowing ペンライト
    # penlight, a pink sign, a cyan clock.
    "tokyo-ikebukuro": {
        "kanji": "池袋", "romaji": "OTOME ROAD", "layout": "pills",
        "palette": {
            "base": "#140f24", "mantle": "#0d0a19",
            "surface0": "#1f1836", "surface1": "#2d2449", "surface2": "#3f3462",
            "text": "#fdf0fa", "subtext": "#b9aed0", "accent": "#ff5fb0",
            "red": "#ff4f7a", "green": "#5ff0a0", "yellow": "#ffe24f",
            "blue": "#5f8fff", "cyan": "#3fe0ff", "teal": "#3fd0c0",
            "orange": "#ffa04f", "pink": "#ff5fb0", "lavender": "#b07aff",
            "star_cyan": "#3fe0ff", "star_pink": "#ff5fb0", "star_blue": "#b07aff",
        },
        "label": "#ff9fd8", "clock_label": "#7a1f5a",
        "css": {
            "PILL_BG": "#1a1430", "PILL_FG": "#fdf0fa",
            "PILL_BORDER": "alpha(#ff5fb0, 0.8)",
            "PILL_SHADOW": "0 0 6px alpha(#ff5fb0, 0.5)",
            "PLACE_BG": "linear-gradient(90deg, #ff4fa8, #ff9fd8)", "PLACE_FG": "#ffffff",
            "PLACE_BORDER": "#ffd6ef",
            "CLOCK_BG": "#3fe0ff", "CLOCK_FG": "#140f24", "CLOCK_BORDER": "#d6f8ff",
            "WS_FG": "#fdf0fa", "WS_EMPTY": "alpha(#fdf0fa, 0.35)",
            "WS_ACT_BG": "#ff5fb0", "WS_ACT_FG": "#140f24",
            "WARN": "#ffe24f", "CRIT": "#ff4f7a",
        },
        "extra_css": """
#custom-weather { border-color: #ffe24f; box-shadow: 0 0 6px alpha(#ffe24f, 0.55); }
#custom-hayabune { border-color: #ff5fb0; box-shadow: 0 0 6px alpha(#ff5fb0, 0.55); }
#custom-claude-context { border-color: #b07aff; box-shadow: 0 0 6px alpha(#b07aff, 0.55); }
#cpu { border-color: #3fe0ff; box-shadow: 0 0 6px alpha(#3fe0ff, 0.55); }
#memory { border-color: #5ff0a0; box-shadow: 0 0 6px alpha(#5ff0a0, 0.55); }
#disk { border-color: #ffffff; box-shadow: 0 0 6px alpha(#ffffff, 0.55); }
#pulseaudio { border-color: #ffa04f; box-shadow: 0 0 6px alpha(#ffa04f, 0.55); }
#network { border-color: #5f8fff; box-shadow: 0 0 6px alpha(#5f8fff, 0.55); }
#battery { border-color: #ff4f7a; box-shadow: 0 0 6px alpha(#ff4f7a, 0.55); }
""",
    },
    # 嵐山 Arashiyama - the bamboo grove: a 若竹 young-bamboo capsule, the
    # deep grove for the desktops with a shaft of light for the current
    # one, and sunlight filtered through leaves on the right.
    "kyoto-arashiyama": {
        "kanji": "嵐山", "romaji": "BAMBOO GROVE", "layout": "capsules",
        "palette": {
            "base": "#0f1a0c", "mantle": "#0a1208",
            "surface0": "#182814", "surface1": "#233a1c", "surface2": "#304f27",
            "text": "#f0f6e0", "subtext": "#adc09a", "accent": "#9cc75a",
            "red": "#c8553d", "green": "#9cc75a", "yellow": "#e8e07a",
            "blue": "#5f8fa0", "cyan": "#7fc0a8", "teal": "#5fa87a",
            "orange": "#d8964a", "pink": "#d8a09a", "lavender": "#a0a8c8",
            "star_cyan": "#e8f2b0", "star_pink": "#9cc75a", "star_blue": "#5fa87a",
        },
        "label": "#3d6b1f", "clock_label": "#f0f8c8",
        "css": {
            "L_BG": "linear-gradient(90deg, #355e22, #74a23a)", "L_FG": "#f4f8e6",
            "L_BORDER": "alpha(#d8ecb0, 0.5)",
            "C_BG": "#0f1a0c", "C_BORDER": "alpha(#9cc75a, 0.5)",
            "WS_FG": "#c8e0a0", "WS_EMPTY": "alpha(#c8e0a0, 0.35)",
            "WS_ACT_BG": "#e8f2b0", "WS_ACT_FG": "#0f1a0c",
            "R_BG": "linear-gradient(90deg, #eef6d6, #cde3a0)", "R_FG": "#1e2e12",
            "R_BORDER": "alpha(#ffffff, 0.6)",
            "WARN": "#8a4a00", "CRIT": "#a0201a",
        },
    },
    # 龍安寺 Ryoanji - the zen rock garden: pills of raked white gravel, a
    # sign in the 油土塀 oil-clay wall's ochre, a dark-stone clock and 苔
    # moss for the labels and the current desktop.
    "kyoto-ryoanji": {
        "kanji": "龍安寺", "romaji": "ZEN GARDEN", "layout": "pills",
        "palette": {
            "base": "#1c1c1a", "mantle": "#131312",
            "surface0": "#282826", "surface1": "#383835", "surface2": "#4c4c48",
            "text": "#ecebe6", "subtext": "#b3b1a8", "accent": "#7a9a5a",
            "red": "#a8553d", "green": "#7a9a5a", "yellow": "#d8c48a",
            "blue": "#7a8ca0", "cyan": "#8fa8a5", "teal": "#6f9080",
            "orange": "#b8844a", "pink": "#c4a09a", "lavender": "#a09aae",
            "star_cyan": "#d9d6cf", "star_pink": "#8a6a4a", "star_blue": "#7a9a5a",
        },
        "label": "#4a6a32", "clock_label": "#9fbf7a",
        "css": {
            "PILL_BG": "repeating-linear-gradient(180deg, #dedbd3 0px, #dedbd3 3px, #cdc9c0 3px, #cdc9c0 4px)",
            "PILL_FG": "#2c2a26", "PILL_BORDER": "alpha(#ffffff, 0.5)",
            "PILL_SHADOW": "0 1px 3px alpha(#000000, 0.45)",
            "PLACE_BG": "linear-gradient(180deg, #a07a52, #82603e)", "PLACE_FG": "#f6efe2",
            "PLACE_BORDER": "alpha(#f6efe2, 0.4)",
            "CLOCK_BG": "linear-gradient(180deg, #45433e, #2c2b28)", "CLOCK_FG": "#ecebe6",
            "CLOCK_BORDER": "alpha(#dedbd3, 0.5)",
            "WS_FG": "#2c2a26", "WS_EMPTY": "alpha(#2c2a26, 0.35)",
            "WS_ACT_BG": "#5a7a42", "WS_ACT_FG": "#f6efe2",
            "WARN": "#8a4a00", "CRIT": "#9a1a1a",
        },
    },
    # 宇治 Uji - matcha and the tea ceremony: a 楽 raku-black tea bowl rimmed
    # in green on the left, whisked 抹茶 matcha desktops with a froth-white
    # current one, and the cream of the tea whisk's bamboo on the right.
    "kyoto-uji": {
        "kanji": "宇治", "romaji": "MATCHA", "layout": "capsules",
        "palette": {
            "base": "#1b1714", "mantle": "#12100e",
            "surface0": "#27221d", "surface1": "#383129", "surface2": "#4d4438",
            "text": "#f4f0e0", "subtext": "#bdb69a", "accent": "#9cb84a",
            "red": "#b0503a", "green": "#9cb84a", "yellow": "#e0cf7a",
            "blue": "#6a8a9a", "cyan": "#8fb0a0", "teal": "#6f9a7a",
            "orange": "#c4884a", "pink": "#cfa090", "lavender": "#a09ab0",
            "star_cyan": "#d7e6a0", "star_pink": "#9cb84a", "star_blue": "#6f9a7a",
        },
        "label": "#4f6e12", "clock_label": "#b8d46a",
        "css": {
            "L_BG": "linear-gradient(180deg, #342b24, #15110e)", "L_FG": "#f4f0e0",
            "L_BORDER": "#9cb84a",
            "C_BG": "linear-gradient(180deg, #8aa83e, #6f8c2c)", "C_BORDER": "alpha(#eef6c4, 0.6)",
            "WS_FG": "#1b1714", "WS_EMPTY": "alpha(#1b1714, 0.45)",
            "WS_ACT_BG": "#eef6c4", "WS_ACT_FG": "#1b1714",
            "R_BG": "linear-gradient(90deg, #f4eed8, #ddcaa0)", "R_FG": "#2a1c0c",
            "R_BORDER": "alpha(#ffffff, 0.6)",
            "WARN": "#8a4000", "CRIT": "#9a1a1a",
        },
    },
    # 春日 Kasuga - Nara's deer park and the bronze lanterns of Kasuga
    # Taisha: 緑青 verdigris pills with deer-fawn labels, a 鹿 fawn sign and
    # a cedar-dark clock lit like a lantern.
    "nara-kasuga": {
        "kanji": "春日", "romaji": "NARA PARK", "layout": "pills",
        "palette": {
            "base": "#141c1a", "mantle": "#0e1412",
            "surface0": "#1f2a27", "surface1": "#2c3b37", "surface2": "#3d504b",
            "text": "#f2ece0", "subtext": "#b2b9a8", "accent": "#e0a868",
            "red": "#c0503a", "green": "#7fa88a", "yellow": "#ffd890",
            "blue": "#6a8ca0", "cyan": "#8fc0b4", "teal": "#5f9a8a",
            "orange": "#e0a868", "pink": "#d8a49a", "lavender": "#a09ab4",
            "star_cyan": "#8fc0b4", "star_pink": "#e0a868", "star_blue": "#5f9a8a",
        },
        "label": "#f0c48a", "clock_label": "#ffd890",
        "css": {
            "PILL_BG": "linear-gradient(180deg, #4f7f72, #3a6358)", "PILL_FG": "#f2ece0",
            "PILL_BORDER": "alpha(#a8d4c4, 0.45)",
            "PILL_SHADOW": "0 1px 3px alpha(#000000, 0.45)",
            "PLACE_BG": "linear-gradient(180deg, #d9a066, #b9783e)", "PLACE_FG": "#2a1608",
            "PLACE_BORDER": "alpha(#fff3dc, 0.6)",
            "CLOCK_BG": "linear-gradient(180deg, #33291c, #211a11)", "CLOCK_FG": "#f2ece0",
            "CLOCK_BORDER": "alpha(#ffd890, 0.6)",
            "WS_FG": "#f2ece0", "WS_EMPTY": "alpha(#f2ece0, 0.4)",
            "WS_ACT_BG": "#e0a868", "WS_ACT_FG": "#141c1a",
            "WARN": "#ffd890", "CRIT": "#ffb0a0",
        },
    },
    # 宮島 Miyajima - the Itsukushima shrine gate standing in the sea: the
    # Seto Inland Sea on the left, a 朱 vermilion torii for the current
    # desktop, and the sunset behind the gate on the right.
    "hiroshima-miyajima": {
        "kanji": "宮島", "romaji": "ITSUKUSHIMA", "layout": "capsules",
        "palette": {
            "base": "#0e2236", "mantle": "#091828",
            "surface0": "#163049", "surface1": "#20425f", "surface2": "#2e5779",
            "text": "#f6f0ea", "subtext": "#a9bccc", "accent": "#e2512a",
            "red": "#e2512a", "green": "#6fb89a", "yellow": "#f6c28a",
            "blue": "#2a86a8", "cyan": "#7fc8d8", "teal": "#4fa8a0",
            "orange": "#f08a6a", "pink": "#e89aba", "lavender": "#a8a0d8",
            "star_cyan": "#7fc8d8", "star_pink": "#e2512a", "star_blue": "#2a86a8",
        },
        "label": "#12406a", "clock_label": "#ffd0a8",
        "css": {
            "L_BG": "linear-gradient(90deg, #12507a, #2a86a8)", "L_FG": "#f6f0ea",
            "L_BORDER": "alpha(#bfe6f0, 0.5)",
            "C_BG": "#0e2236", "C_BORDER": "alpha(#e2512a, 0.6)",
            "WS_FG": "#cfe2ee", "WS_EMPTY": "alpha(#cfe2ee, 0.35)",
            "WS_ACT_BG": "#e2512a", "WS_ACT_FG": "#ffffff",
            "R_BG": "linear-gradient(90deg, #f8d29a, #f3a07e, #e08aa8)", "R_FG": "#241020",
            "R_BORDER": "alpha(#fff0e0, 0.7)",
            "WARN": "#6a2a00", "CRIT": "#8a0a1a",
        },
    },
    # 雪まつり Sapporo Snow Festival - snow sculptures lit up at night:
    # packed-snow pills, each glowing in a different festival light, a lit
    # ice sign, a night-sky clock and ice-blue for the current desktop.
    "sapporo-yuki-matsuri": {
        "kanji": "雪まつり", "romaji": "SAPPORO", "layout": "pills",
        "palette": {
            "base": "#101a33", "mantle": "#0a1224",
            "surface0": "#182646", "surface1": "#23355c", "surface2": "#324877",
            "text": "#f4f8ff", "subtext": "#a9b8d6", "accent": "#5fb0f0",
            "red": "#e8506a", "green": "#6fd0a8", "yellow": "#ffd87a",
            "blue": "#4f8ae0", "cyan": "#8fd8f8", "teal": "#5fc0c0",
            "orange": "#ffa86a", "pink": "#ff9fd0", "lavender": "#a890f0",
            "star_cyan": "#8fd8f8", "star_pink": "#ff9fd0", "star_blue": "#4f8ae0",
        },
        "label": "#5a3fb0", "clock_label": "#8fd8f8",
        "css": {
            "PILL_BG": "linear-gradient(180deg, #ffffff, #e2ecf6)", "PILL_FG": "#1a2a44",
            "PILL_BORDER": "alpha(#ffffff, 0.9)",
            "PILL_SHADOW": "0 0 6px alpha(#bfe6ff, 0.5)",
            "PLACE_BG": "linear-gradient(90deg, #5a3fb0, #2a8fd0)", "PLACE_FG": "#ffffff",
            "PLACE_BORDER": "#e2ecf6",
            "CLOCK_BG": "#101a33", "CLOCK_FG": "#f4f8ff", "CLOCK_BORDER": "#8fd8f8",
            "WS_FG": "#1a2a44", "WS_EMPTY": "alpha(#1a2a44, 0.35)",
            "WS_ACT_BG": "#2a6fb8", "WS_ACT_FG": "#ffffff",
            "WARN": "#8a4000", "CRIT": "#a8102a",
        },
        "extra_css": """
#custom-weather { box-shadow: 0 0 7px alpha(#ffd87a, 0.7); }
#custom-hayabune { box-shadow: 0 0 7px alpha(#ff9fd0, 0.7); }
#custom-claude-context { box-shadow: 0 0 7px alpha(#a890f0, 0.7); }
#cpu { box-shadow: 0 0 7px alpha(#8fd8f8, 0.7); }
#memory { box-shadow: 0 0 7px alpha(#6fd0a8, 0.7); }
#disk { box-shadow: 0 0 7px alpha(#ff6a8a, 0.7); }
#pulseaudio { box-shadow: 0 0 7px alpha(#ffa86a, 0.7); }
#network { box-shadow: 0 0 7px alpha(#4f8ae0, 0.7); }
#battery { box-shadow: 0 0 7px alpha(#ff9fd0, 0.7); }
""",
    },
    # 富良野 Furano - Hokkaido's lavender fields in July: a ラベンダー
    # lavender capsule, dark field-soil desktops with a 芥子 poppy-red current
    # one, and a pale lavender haze on the right with poppy labels.
    "hokkaido-furano": {
        "kanji": "富良野", "romaji": "LAVENDER", "layout": "capsules",
        "palette": {
            "base": "#1d1726", "mantle": "#140f1b",
            "surface0": "#2a2236", "surface1": "#3a3049", "surface2": "#4e4262",
            "text": "#f6f0ff", "subtext": "#bcb0d0", "accent": "#a98be0",
            "red": "#e0403a", "green": "#8fbf6a", "yellow": "#f6d860",
            "blue": "#7a8ae0", "cyan": "#8fc8d8", "teal": "#6fb0a0",
            "orange": "#f09a5a", "pink": "#f0a0c8", "lavender": "#a98be0",
            "star_cyan": "#f6d860", "star_pink": "#e0403a", "star_blue": "#a98be0",
        },
        "label": "#c22a24", "clock_label": "#fff2a8",
        "css": {
            "L_BG": "linear-gradient(90deg, #6f50ae, #a585dc)", "L_FG": "#ffffff",
            "L_BORDER": "alpha(#ffffff, 0.35)",
            "C_BG": "#1d1726", "C_BORDER": "alpha(#a98be0, 0.6)",
            "WS_FG": "#e0d4f6", "WS_EMPTY": "alpha(#e0d4f6, 0.35)",
            "WS_ACT_BG": "#e0403a", "WS_ACT_FG": "#ffffff",
            "R_BG": "linear-gradient(90deg, #efe8fc, #d6c8f2)", "R_FG": "#2a1f3a",
            "R_BORDER": "alpha(#ffffff, 0.65)",
            "WARN": "#8a4000", "CRIT": "#a0101a",
        },
    },
    # 白川郷 Shirakawa-go - thatched 合掌造り gassho farmhouses lit up under
    # snow: thatch pills with snow on their roofs, warm window-amber labels,
    # a snowy-night sign and a lamplit clock.
    "gifu-shirakawa-go": {
        "kanji": "白川郷", "romaji": "GASSHO", "layout": "pills",
        "palette": {
            "base": "#121a2c", "mantle": "#0c121f",
            "surface0": "#1c263d", "surface1": "#283550", "surface2": "#384868",
            "text": "#fbf1dc", "subtext": "#b8b4ae", "accent": "#ffc35a",
            "red": "#c8503a", "green": "#7fa07a", "yellow": "#ffcf6a",
            "blue": "#6a8ac0", "cyan": "#9fc4e0", "teal": "#6fa0a0",
            "orange": "#f0a940", "pink": "#e0a8a0", "lavender": "#a8a8d0",
            "star_cyan": "#dfeaff", "star_pink": "#ffc35a", "star_blue": "#6a8ac0",
        },
        "label": "#ffcf6a", "clock_label": "#7a3a0a",
        "css": {
            "PILL_BG": "linear-gradient(180deg, #f4f8ff 0%, #f4f8ff 20%, #8a6a3e 23%, #67492a 100%)",
            "PILL_FG": "#fbf1dc", "PILL_BORDER": "alpha(#dfeaff, 0.6)",
            "PILL_SHADOW": "0 1px 3px alpha(#000000, 0.5)",
            "PLACE_BG": "#1c2c4a", "PLACE_FG": "#ffffff", "PLACE_BORDER": "#dfeaff",
            "CLOCK_BG": "linear-gradient(180deg, #ffd98a, #f0a940)", "CLOCK_FG": "#2a1606",
            "CLOCK_BORDER": "alpha(#fff3d0, 0.8)",
            "WS_FG": "#fbf1dc", "WS_EMPTY": "alpha(#fbf1dc, 0.4)",
            "WS_ACT_BG": "#ffc35a", "WS_ACT_FG": "#2a1606",
            "WARN": "#ffe08a", "CRIT": "#ffb0a0",
        },
    },
    # 地獄谷 Jigokudani - the snow monkeys' hot spring: the steaming pool's
    # 青磁 celadon water on the left, dark volcanic rock with a monkey-face
    # pink current desktop, and snow and grey fur on the right.
    "nagano-jigokudani": {
        "kanji": "地獄谷", "romaji": "SNOW MONKEYS", "layout": "capsules",
        "palette": {
            "base": "#1a1d1f", "mantle": "#121416",
            "surface0": "#262a2d", "surface1": "#353a3e", "surface2": "#484e53",
            "text": "#f4f2ef", "subtext": "#b4b2ac", "accent": "#f0a29a",
            "red": "#b84a4a", "green": "#7fb09a", "yellow": "#e8d08a",
            "blue": "#6a90a8", "cyan": "#8fc8c4", "teal": "#5fa3a0",
            "orange": "#d8906a", "pink": "#f0a29a", "lavender": "#a8a4c0",
            "star_cyan": "#8fc8c4", "star_pink": "#f0a29a", "star_blue": "#5fa3a0",
        },
        "label": "#b84a4a", "clock_label": "#ffd8d0",
        "css": {
            "L_BG": "linear-gradient(90deg, #3a7378, #5fa3a0)", "L_FG": "#ffffff",
            "L_BORDER": "alpha(#ffffff, 0.45)",
            "C_BG": "#1a1d1f", "C_BORDER": "alpha(#8fc8c4, 0.5)",
            "WS_FG": "#dcdad6", "WS_EMPTY": "alpha(#dcdad6, 0.35)",
            "WS_ACT_BG": "#f0a29a", "WS_ACT_FG": "#1a1d1f",
            "R_BG": "linear-gradient(90deg, #f6f4f1, #d6cdc2)", "R_FG": "#2a221c",
            "R_BORDER": "alpha(#ffffff, 0.7)",
            "WARN": "#8a4000", "CRIT": "#9a1a1a",
        },
        "extra_css": """
#tk-left { box-shadow: 0 0 7px alpha(#ffffff, 0.3); }
""",
    },
    # 首里 Shuri - the Ryukyu kingdom's castle and its 紅型 bingata dyes:
    # coral-sea pills with bingata-yellow labels, a Shuri Castle red sign
    # with gold letters, a bingata-yellow clock and a coral current desktop.
    "okinawa-shuri": {
        "kanji": "首里", "romaji": "RYUKYU", "layout": "pills",
        "palette": {
            "base": "#0c2328", "mantle": "#08181c",
            "surface0": "#12333a", "surface1": "#1b4750", "surface2": "#275e69",
            "text": "#f4fbfa", "subtext": "#a5c4c4", "accent": "#1fb0b8",
            "red": "#c8281e", "green": "#5fc890", "yellow": "#ffe14a",
            "blue": "#3f8fd0", "cyan": "#3fd0d8", "teal": "#1fb0b8",
            "orange": "#ff9a4a", "pink": "#ff8a7a", "lavender": "#a8a0e0",
            "star_cyan": "#3fd0d8", "star_pink": "#ff8a7a", "star_blue": "#ffe14a",
        },
        "label": "#ffe14a", "clock_label": "#a81e16",
        "css": {
            "PILL_BG": "linear-gradient(180deg, #23b8c0, #138c9c)", "PILL_FG": "#ffffff",
            "PILL_BORDER": "alpha(#d8fbfa, 0.55)",
            "PILL_SHADOW": "0 1px 3px alpha(#000000, 0.4)",
            "PLACE_BG": "linear-gradient(180deg, #d0301f, #a81e16)", "PLACE_FG": "#f6d36a",
            "PLACE_BORDER": "#f2c94a",
            "CLOCK_BG": "#f6c93a", "CLOCK_FG": "#2a1a06", "CLOCK_BORDER": "#fff2b0",
            "WS_FG": "#ffffff", "WS_EMPTY": "alpha(#ffffff, 0.45)",
            "WS_ACT_BG": "#ff8a7a", "WS_ACT_FG": "#2a0e0a",
            "WARN": "#ffe14a", "CRIT": "#ffd0c8",
        },
        "extra_css": """
#battery.warning:not(.charging),
#battery.critical:not(.charging) { background: #c8281e; color: #ffffff; }
""",
    },
    # 阿波 Awa - Tokushima's 藍染 indigo dyeing: layered-indigo pills with
    # white 刺し子 sashiko stitching for borders, a sign left white by the
    # resist, and a 甕覗 "peek into the vat" palest-indigo clock.
    "tokushima-awa": {
        "kanji": "阿波", "romaji": "AIZOME", "layout": "pills",
        "palette": {
            "base": "#0e1630", "mantle": "#090f22",
            "surface0": "#162142", "surface1": "#203058", "surface2": "#2d4272",
            "text": "#eef2fa", "subtext": "#a8b6d4", "accent": "#9fc0e8",
            "red": "#c8505a", "green": "#6fa89a", "yellow": "#e8d48a",
            "blue": "#3f5fa8", "cyan": "#9fc0e8", "teal": "#5f98a8",
            "orange": "#d8905a", "pink": "#d8a0b0", "lavender": "#a0a0d8",
            "star_cyan": "#cfe3ee", "star_pink": "#9fc0e8", "star_blue": "#3f5fa8",
        },
        "label": "#9fc0e8", "clock_label": "#1b2a6e",
        "css": {
            "PILL_BG": "linear-gradient(180deg, #26396c, #1b2a54)", "PILL_FG": "#eef2fa",
            "PILL_BORDER": "alpha(#eef2fa, 0.75)",
            "PILL_SHADOW": "0 1px 3px alpha(#000000, 0.45)",
            "PLACE_BG": "#f4f6fb", "PLACE_FG": "#1b2a6e", "PLACE_BORDER": "#1b2a6e",
            "CLOCK_BG": "#cfe3ee", "CLOCK_FG": "#0e1a3a", "CLOCK_BORDER": "#1b2a6e",
            "WS_FG": "#eef2fa", "WS_EMPTY": "alpha(#eef2fa, 0.4)",
            "WS_ACT_BG": "#eef2fa", "WS_ACT_FG": "#1b2a6e",
            "WARN": "#ffe08a", "CRIT": "#ffb8c0",
        },
        "extra_css": TOKYO_PILL_SEL + """ { border-style: dashed; }
""",
    },
}

TOKYO_STATS = ["custom/weather", "custom/hayabune", "custom/claude-context", "cpu", "memory", "disk", "pulseaudio",
               "network",
               "battery", "bluetooth", "custom/power-profile",
               "custom/notification-silencing-indicator", "custom/caffeine",
               "custom/update"]

# Shared by both layouts: the base font, tooltips, the desktop buttons and the
# battery states. @@KEY@@ = a value from the theme's "css" dict (plus TEXT /
# BASE / ACC from its palette). No `*` rule (see PALETTE_CSS_TEMPLATE).
TOKYO_CSS_COMMON = """@import "../omarchy/current/theme/waybar.css";

window#waybar {
  background: transparent;
  color: @@TEXT@@;
  /* Propo, not plain "Nerd Font": in the plain variant every icon reserves
     one cell but draws wider, spilling into the right padding, so an icon
     sits off-centre in its pill. Propo reserves the icon's real width (same
     letters, from the same JetBrainsMono.zip the installers unpack). */
  font-family: "JetBrainsMono Nerd Font Propo", "JetBrainsMono Nerd Font",
               "Noto Sans CJK JP", sans-serif;
  font-size: 13px;
  font-weight: bold;
}
tooltip {
  background: @@BASE@@;
  border: 1px solid @@ACC@@;
  border-radius: 12px;
}
tooltip label {
  color: @@TEXT@@;
}
#workspaces button {
  background: transparent;
  border: none;
  box-shadow: none;
  min-height: 0;
  min-width: 0;
  padding: 0 7px;
  margin: 3px 1px;
  border-radius: 20px;
  color: @@WS_FG@@;
}
#workspaces button label {
  color: @@WS_FG@@;
}
#workspaces button.empty label {
  color: @@WS_EMPTY@@;
}
#workspaces button.active,
#workspaces button.focused {
  background: @@WS_ACT_BG@@;
}
#workspaces button.active label,
#workspaces button.focused label {
  color: @@WS_ACT_FG@@;
}
#workspaces button:hover {
  background: alpha(@@WS_ACT_BG@@, 0.4);
}
#battery.warning:not(.charging) {
  color: @@WARN@@;
}
#battery.critical:not(.charging) {
  color: @@CRIT@@;
}
#custom-place {
  font-size: 14px;
}
#custom-tray-arrow {
  font-size: 16px;
}
#custom-claude-context.critical,
#custom-claude-context.halfday {
  color: @@CRIT@@;
}
"""

TOKYO_CSS_CAPSULES = """
#tk-left,
#tk-right,
#workspaces,
#custom-tray-arrow,
#tray {
  margin: 4px 5px;
  padding: 0 6px;
  border-radius: 20px;
}
#tk-left {
  background: @@L_BG@@;
  border: 1px solid @@L_BORDER@@;
}
#custom-place,
#clock,
#mpris {
  padding: 0 9px;
  color: @@L_FG@@;
  background: transparent;
}
#workspaces {
  background: @@C_BG@@;
  border: 1px solid @@C_BORDER@@;
  padding: 0 4px;
}
#tk-right {
  background: @@R_BG@@;
  border: 1px solid @@R_BORDER@@;
}
#tk-right label {
  color: @@R_FG@@;
}
#custom-weather,
#custom-hayabune,
#custom-claude-context,
#cpu,
#memory,
#disk,
#pulseaudio,
#network,
#battery,
#bluetooth,
#custom-power-profile,
#custom-notification-silencing-indicator,
#custom-update {
  padding: 0 7px;
  background: transparent;
}
#custom-tray-arrow,
#tray {
  background: @@C_BG@@;
  color: @@WS_FG@@;
  border: 1px solid @@C_BORDER@@;
  padding: 0 10px;
}
"""

TOKYO_CSS_PILLS = """
.modules-left {
  margin-left: 4px;
}
.modules-right {
  margin-right: 4px;
}
#custom-place,
#workspaces,
#mpris,
#clock,
#custom-weather,
#custom-hayabune,
#custom-claude-context,
#cpu,
#memory,
#disk,
#pulseaudio,
#network,
#battery,
#bluetooth,
#custom-power-profile,
#custom-notification-silencing-indicator,
#custom-caffeine,
#custom-update,
#custom-tray-arrow,
#tray {
  background: @@PILL_BG@@;
  color: @@PILL_FG@@;
  border: 1px solid @@PILL_BORDER@@;
  border-radius: 12px;
  margin: 4px 3px;
  padding: 0 11px;
  box-shadow: @@PILL_SHADOW@@;
}
#workspaces {
  padding: 0 3px;
}
#workspaces button {
  border-radius: 9px;
}
#custom-place {
  background: @@PLACE_BG@@;
  color: @@PLACE_FG@@;
  border-color: @@PLACE_BORDER@@;
}
#clock {
  background: @@CLOCK_BG@@;
  color: @@CLOCK_FG@@;
  border-color: @@CLOCK_BORDER@@;
}
"""

# Appended after the universal workspace/caffeine block (which pins the
# caffeine widget's padding) so a Tokyo pill keeps its own padding.
TOKYO_CSS_TAIL = """/* --- Tokyo theme: keep the pill padding on the caffeine widget --- */
window#waybar #custom-caffeine {
  padding: 0 @@CAF_PAD@@;
}
"""


def _tokyo_fill(template, vals):
    out = template
    for k, v in vals.items():
        out = out.replace("@@%s@@" % k, v)
    left = re.findall(r"@@\w+@@", out)
    if left:
        raise ValueError("unfilled tokyo css keys: %s" % sorted(set(left)))
    return out


def tokyo_css(name):
    t = TOKYO_THEMES[name]
    vals = dict(t["css"], TEXT=t["palette"]["text"], BASE=t["palette"]["base"],
                ACC=t["palette"]["accent"])
    if "PILL_BG" not in vals:            # capsules: the stats sit on R_BG
        vals.setdefault("WS_EMPTY", vals["WS_FG"])
    layout = TOKYO_CSS_CAPSULES if t["layout"] == "capsules" else TOKYO_CSS_PILLS
    # optional per-theme rules (e.g. Akihabara's per-pill colors), last so
    # they win over the layout's shared pill colors at equal specificity
    return _tokyo_fill(TOKYO_CSS_COMMON + layout + t.get("extra_css", ""), vals)


def tokyo_config(cfg, name):
    """Lay out one Tokyo bar and give its modules Japanese formats. Module
    definitions not listed here (exec paths, click actions) stay the parent's."""
    t = TOKYO_THEMES[name]
    pal = t["palette"]

    def k(ch, col=t["label"]):
        return "<span color='%s'>%s</span>" % (col, ch)

    cfg["custom/place"] = {
        "format": "%s <span size='small' weight='normal'>%s</span>" % (t["kanji"], t["romaji"]),
        "tooltip": False,
        "on-click": "~/.local/bin/app-menu.sh",
    }
    clk = cfg.setdefault("clock", {})
    # Time only, to keep the bar within a 1920 px screen with many desktops
    # open; a click shows the date too, the tooltip has the calendar.
    clk["format"] = k("時", t["clock_label"]) + " {:%H:%M}"
    clk["format-alt"] = k("時", t["clock_label"]) + " {:%Y年%m月%d日  %H:%M:%S}"
    clk["interval"] = 1
    clk.setdefault("calendar", {})["format"] = {
        "months": "<span color='%s'><b>{}</b></span>" % pal["text"],
        "weekdays": "<span color='%s'><b>{}</b></span>" % pal["yellow"],
        "today": "<span color='%s'><b><u>{}</u></b></span>" % pal["accent"],
    }
    cfg.setdefault("cpu", {})["format"] = k("算") + " {usage}%"
    mem = cfg.setdefault("memory", {})
    mem["format"] = k("記") + " {percentage}%"
    # Disk: 庫 (storehouse) and the root filesystem's use; the warning colour
    # from 80% used, like the disk gauge on the other themes (3f2b)
    cfg["disk"] = {
        "interval": 30,
        "path": "/",
        "format": k("庫") + " {percentage_used}%",
        "tooltip-format": "{path}: {used} of {total} used ({percentage_used}%), {free} free",
        "states": {"warning": 80},
    }
    pa = cfg.setdefault("pulseaudio", {})
    pa["format"] = k("音") + " {volume}%"
    pa["format-bluetooth"] = k("音") + " {volume}%"
    pa["format-muted"] = k("音") + " 消音"
    net = cfg.setdefault("network", {})
    for key in ("format", "format-wifi"):
        net[key] = k("網") + " {essid}"
    net["format-ethernet"] = k("網") + " 有線"
    net["format-disconnected"] = k("網") + " 切断"
    # No max-length: it makes the label ellipsizable, and in the pill row
    # GTK then hands it its MINIMUM width - the network name showed as a bare
    # "…" however much room the bar had (verified A/B in a headless render).
    net.pop("max-length", None)
    bat = cfg.setdefault("battery", {})
    for key in ("format", "format-discharging"):
        bat[key] = k("電") + " {capacity}%"
    bat["format-charging"] = k("電") + " 充 {capacity}%"
    bat["format-plugged"] = k("電") + " {capacity}%"
    bat["format-full"] = k("電") + " 満"
    # Music: play/pause icon and time only, to save width; the tooltip has the
    # artist and title. {dynamic} (not {position}/{length}) leaves the time out
    # for players that don't report one.
    mp = cfg.setdefault("mpris", {})
    mp.pop("max-length", None)
    mp.pop("dynamic-len", None)
    mp["format"] = mp["format-paused"] = mp["format-stopped"] = "{status_icon} {dynamic}"
    mp["status-icons"] = {"playing": "\U000f040a", "paused": "\U000f03e4", "stopped": "\U000f04db"}
    mp["dynamic-order"] = mp["dynamic-importance-order"] = ["position", "length"]
    # Claude: plan limits used, 5-hour · 7-day (claude-context.sh --percent;
    # the tooltip adds the live session's context window)
    cfg["custom/claude-context"] = {
        "exec": "~/.local/bin/claude-context.sh --percent",
        "return-type": "json",
        "interval": 10,
        "format": k("用") + " {}",
        "tooltip": True,
    }
    # Hayabune: 便 (mail) pill, plain text - the kanji is the label
    hb = cfg.setdefault("custom/hayabune", {})
    hb["exec"] = "~/.local/bin/hayabune-waybar --plain 2>/dev/null"
    hb["format"] = k("便") + " {}"
    for wk in ("sway/workspaces", "niri/workspaces"):
        if isinstance(cfg.get(wk), dict):
            cfg[wk]["persistent-workspaces"] = {"*": 5}
            cfg[wk]["format"] = "{icon}"
            cfg[wk]["format-icons"] = dict(JP_NUM)
    ws = "niri/workspaces" if "niri/workspaces" in cfg else "sway/workspaces"
    # The tray hides behind an arrow at the right end and slides out to its
    # left while the pointer is on it (a drawer can only open along the bar).
    cfg["custom/tray-arrow"] = {"format": "\U000f0141", "tooltip": False}
    cfg["group/tk-tray"] = {
        "orientation": "horizontal",
        "modules": ["custom/tray-arrow", "tray"],
        "drawer": {"transition-duration": 300, "transition-left-to-right": False},
    }
    if t["layout"] == "capsules":
        cfg["group/tk-left"] = {"orientation": "horizontal",
                                "modules": ["custom/place", "clock", "mpris"]}
        cfg["group/tk-right"] = {"orientation": "horizontal", "modules": list(TOKYO_STATS)}
        cfg["modules-left"] = ["group/tk-left"]
        cfg["modules-center"] = [ws]
        cfg["modules-right"] = ["group/tk-right", "group/tk-tray"]
    else:
        # No modules-center: with a centre box GTK keeps it exactly centred
        # and caps each side at half the remaining width, which squeezed the
        # long row of right-hand pills (the network name shrank to "…").
        # The clock leads the right-hand row instead.
        cfg["modules-left"] = ["custom/place", ws, "mpris"]
        cfg.pop("modules-center", None)
        cfg["modules-right"] = ["clock"] + list(TOKYO_STATS) + ["group/tk-tray"]
    cfg["margin-top"] = 0
    cfg["margin-left"] = 0
    cfg["margin-right"] = 0


for _tn, _t in TOKYO_THEMES.items():
    CUSTOM_THEMES[_tn] = TOKYO_PARENT
    CUSTOM_PALETTES[_tn] = _t["palette"]
    THEME_CSS_PATCHES[_tn] = TOKYO_CSS_TAIL.replace(
        "@@CAF_PAD@@", "8px" if _t["layout"] == "capsules" else "11px")
    # The universal "meeting soon" colour (yellow) is unreadable on the light
    # pills: keep the pill's own text colour there; the minutes say enough.
    _hb_fg = re.search(r"#custom-hayabune \{[^}]*(?<![-\w])color: ([^;]+);", _t.get("extra_css", ""))
    _hb_fg = _hb_fg.group(1) if _hb_fg else _t["css"].get("R_FG", _t["css"].get("PILL_FG"))
    if _hb_fg:
        THEME_CSS_PATCHES[_tn] += (
            "window#waybar #custom-hayabune.soon,\n"
            "window#waybar #custom-hayabune.now {\n  color: %s;\n}\n" % _hb_fg)
    # The universal disk gauge (WORKSPACE_STATES_CSS) colours #disk with the
    # palette text, which vanishes on the light pills and capsules: keep the
    # pill's own text colour, and this theme's WARN from 80% used.
    _dk_fg = re.search(r"#disk \{[^}]*(?<![-\w])color: ([^;]+);", _t.get("extra_css", ""))
    _dk_fg = _dk_fg.group(1) if _dk_fg else _t["css"].get("R_FG", _t["css"].get("PILL_FG"))
    THEME_CSS_PATCHES[_tn] += (
        "window#waybar #disk {\n  color: %s;\n}\n"
        "window#waybar #disk.warning,\n"
        "window#waybar #disk.critical {\n  color: %s;\n}\n" % (_dk_fg, _t["css"]["WARN"]))


# ------------------------------------------------------------------- soft --
# Soft themes (category Soft, their own picker submenu): soft UI /
# neumorphism. Everything is one material, so depth comes from paired shadows
# alone (a highlight up-left, a shade down-right): raised cards hold the
# readouts, pressed-in wells hold the desktops and the clock. Slate for
# ordinary fills, and a single orange kept for what is on or needs attention.
# Like the Japan themes: own layout and stylesheet, module definitions from v7.2.
# The look is inspired by a dashboard design in a video by ux_surgery; the bar
# layout, the code and the dark version are this repo's own.
SOFT_PARENT = "v7.2"

SOFT_THEMES = {
    "soft-light": {
        "palette": {
            "base": "#ebebf0", "mantle": "#dddee3",
            "surface0": "#d3d5dc", "surface1": "#c4c7d2", "surface2": "#a8abb6",
            "text": "#232328", "subtext": "#5f6068", "accent": "#cf4410",
            "red": "#b8292f", "green": "#35704a", "yellow": "#8a6000",
            "blue": "#3a5f9e", "cyan": "#25707f", "teal": "#2a7468",
            "orange": "#cf4410", "pink": "#a03f72", "lavender": "#665aa3",
            # prompt segments carry the terminal's dark text: keep them pale
            "star_cyan": "#c9d3dc", "star_pink": "#f0c6b7", "star_blue": "#b7bac5",
        },
        "css": {
            "PANEL": "linear-gradient(180deg, #e1e2e7, #d8d9df)",
            "PANEL_EDGE": "#eeeef3",
            "CARD": "#ebebf0", "HI": "#fafafd", "LO": "#b2b5c0",
            "WELL": "#dcdde3", "WELL_LO": "#b0b3be", "WELL_HI": "#f8f8fb",
            "FILL_A": "#a9adba", "FILL_B": "#8f93a1",
            "HOT_A": "#ff9a3d", "HOT_B": "#f05a22", "GLOW": "alpha(#f05a22, 0.45)",
            "MUTED": "#84858e",
        },
    },
    "soft-dark": {
        "palette": {
            "base": "#26272d", "mantle": "#1f2025",
            "surface0": "#32333b", "surface1": "#3e4049", "surface2": "#5a5d6a",
            "text": "#ececf1", "subtext": "#a3a5b0", "accent": "#ff7a3c",
            "red": "#f0626a", "green": "#7fc296", "yellow": "#e8bb62",
            "blue": "#86a6e0", "cyan": "#7cc0cf", "teal": "#7cc4b4",
            "orange": "#ff7a3c", "pink": "#e08bb4", "lavender": "#aba2e0",
            "star_cyan": "#4a5262", "star_pink": "#8a4526", "star_blue": "#4a4c58",
        },
        "css": {
            "PANEL": "linear-gradient(180deg, #292a31, #222329)",
            "PANEL_EDGE": "#383a43",
            "CARD": "#31323b", "HI": "#454753", "LO": "#121317",
            "WELL": "#202127", "WELL_LO": "#101115", "WELL_HI": "#383a44",
            "FILL_A": "#8a8e9c", "FILL_B": "#6b6f7d",
            "HOT_A": "#ff9a3d", "HOT_B": "#f05a22", "GLOW": "alpha(#ff6a2a, 0.5)",
            "MUTED": "#7f8290",
        },
    },
    # The Japanese pair: the same bar labelled like the Japan themes (see
    # TOKYO_THEMES), in nippon-iro. 和紙 washi paper, 墨 ink text, 藍鼠
    # indigo-grey fills and 朱 vermilion for the accent and the rising-sun dot.
    "soft-light-japan": {
        "japanese": True,
        "palette": {
            "base": "#f3ede1", "mantle": "#e8e0d1",
            "surface0": "#ddd3c1", "surface1": "#cdc2ae", "surface2": "#b3a792",
            "text": "#2b2622", "subtext": "#695f54", "accent": "#b8321a",
            "red": "#a8202c", "green": "#4a6b32", "yellow": "#855c00",
            "blue": "#2f5585", "cyan": "#2b6a75", "teal": "#2f6f5e",
            "orange": "#b04a12", "pink": "#9c3f63", "lavender": "#6a5590",
            "star_cyan": "#c9d4d3", "star_pink": "#eec3b2", "star_blue": "#c3c5cc",
        },
        "css": {
            "PANEL": "linear-gradient(180deg, #ebe3d5, #e2d9c8)",
            "PANEL_EDGE": "#f6f0e5",
            "CARD": "#f3ede1", "HI": "#fffaf0", "LO": "#c0b49d",
            "WELL": "#e6decf", "WELL_LO": "#bdb19b", "WELL_HI": "#fdf7ec",
            "FILL_A": "#8fa2aa", "FILL_B": "#6c848d",
            "HOT_A": "#ee6a4a", "HOT_B": "#cf3a1e", "GLOW": "alpha(#cf3a1e, 0.45)",
            "MUTED": "#94897b",
        },
    },
    # 墨 sumi: the same at night, on ink black.
    "soft-dark-japan": {
        "japanese": True,
        "palette": {
            "base": "#242120", "mantle": "#1c1918",
            "surface0": "#302c2a", "surface1": "#3e3936", "surface2": "#5d5650",
            "text": "#f1eadd", "subtext": "#b0a598", "accent": "#f26b4a",
            "red": "#ee6470", "green": "#9dbb7c", "yellow": "#e6b85c",
            "blue": "#8aaad4", "cyan": "#86bcc4", "teal": "#86bfa8",
            "orange": "#ee8a50", "pink": "#e295ae", "lavender": "#b3a3d8",
            "star_cyan": "#46565a", "star_pink": "#83402e", "star_blue": "#454b5a",
        },
        "css": {
            "PANEL": "linear-gradient(180deg, #292523, #211e1c)",
            "PANEL_EDGE": "#3b3633",
            "CARD": "#322e2b", "HI": "#48423e", "LO": "#110f0e",
            "WELL": "#1e1b1a", "WELL_LO": "#0e0c0b", "WELL_HI": "#3a3532",
            "FILL_A": "#8c9da5", "FILL_B": "#6c7f88",
            "HOT_A": "#f5835f", "HOT_B": "#dc4526", "GLOW": "alpha(#e84a28, 0.5)",
            "MUTED": "#8a8075",
        },
    },
}

# Fill tracks: cpu#bar, memory#bar and disk#bar are text-less twins of the
# modules, drawn entirely by CSS. waybar puts one "states" class on a module
# (the highest threshold reached), so ten of them give a track in 10 % steps.
SOFT_STEPS = {"f%d" % n: n for n in range(10, 101, 10)}

SOFT_CSS = """@import "../omarchy/current/theme/waybar.css";

window#waybar {
  background: transparent;
  color: @@TEXT@@;
  /* Red Hat Text for the words; the icons come from the Nerd Font. Both have
     fallbacks, so the bar also works where Red Hat Text isn't packaged. */
  font-family: "Red Hat Text", "Inter", "JetBrainsMono Nerd Font Propo",
               "JetBrainsMono Nerd Font", "Noto Sans CJK JP", sans-serif;
  font-feature-settings: "tnum";
  font-size: 13px;
  font-weight: 500;
}
#waybar > box {
  background: @@PANEL@@;
  border: 1px solid @@PANEL_EDGE@@;
  border-radius: 18px;
}
/* Its own window, so it inherits nothing from the bar: same font, size and
   weight again, and no text-shadow (the GTK theme's own tooltip rule can carry
   one, which reads as bold under dark text). The colour is an image on purpose:
   with an opaque background-color GTK declares the whole rectangle opaque and
   the compositor paints the rounded-off corners black. */
tooltip {
  background-color: transparent;
  background-image: linear-gradient(@@CARD@@, @@CARD@@);
  border: 1px solid @@PANEL_EDGE@@;
  border-radius: 14px;
  text-shadow: none;
}
tooltip label {
  font-family: "Red Hat Text", "Inter", "JetBrainsMono Nerd Font Propo",
               "JetBrainsMono Nerd Font", "Noto Sans CJK JP", sans-serif;
  font-feature-settings: "tnum";
  font-size: 13px;
  font-weight: 500;
  color: @@TEXT@@;
  text-shadow: none;
}

/* raised: cards and round buttons */
#custom-launcher,
#mpris,
#sf-info,
#sf-load,
#sf-link,
#sf-keys,
#sf-tray {
  background: @@CARD@@;
  border-radius: 14px;
  margin: 5px 5px;
  padding: 0 6px;
  box-shadow: -2px -2px 4px @@HI@@, 2px 2px 5px @@LO@@;
}
/* pressed in: the desktop switcher and the clock */
#workspaces,
#clock {
  background: @@WELL@@;
  border-radius: 14px;
  margin: 5px 6px;
  box-shadow: inset 2px 2px 4px @@WELL_LO@@, inset -2px -2px 3px @@WELL_HI@@;
}

#custom-launcher {
  color: @@HOT_B@@;
  font-size: 15px;
  padding: 0 8px;
  margin-left: 8px;
  text-shadow: 0 0 5px @@GLOW@@;
}
#sf-tray {
  margin-right: 8px;
}
#mpris {
  padding: 0 12px;
}
#clock {
  padding: 0 14px;
}

#workspaces {
  padding: 0 3px;
}
#workspaces button {
  background: transparent;
  border: none;
  box-shadow: none;
  min-width: 0;
  min-height: 0;
  padding: 0 9px;
  margin: 3px 0;
  border-radius: 11px;
}
#workspaces button label {
  color: @@SUB@@;
}
#workspaces button.empty label {
  color: @@MUTED@@;
}
#workspaces button:hover label {
  color: @@TEXT@@;
}
#workspaces button.active,
#workspaces button.focused,
#workspaces button.visible {
  background: @@CARD@@;
  box-shadow: 1px 1px 3px @@LO@@;
}
#workspaces button.active label,
#workspaces button.focused label,
#workspaces button.visible label {
  color: @@ACC@@;
  font-weight: bold;
}
#workspaces button.urgent label {
  color: @@CARD@@;
}

#custom-weather,
#custom-hayabune,
#custom-claude-context,
#cpu,
#memory,
#disk,
#pulseaudio,
#network,
#battery,
#bluetooth,
#custom-power-profile,
#custom-notification-silencing-indicator,
#custom-update {
  background: transparent;
  padding: 0 6px;
}
#bluetooth,
#custom-power-profile,
#custom-notification-silencing-indicator,
#custom-caffeine,
#custom-tray-arrow {
  color: @@SUB@@;
}
#custom-tray-arrow {
  font-size: 15px;
  padding: 0 4px;
}
#tray {
  padding: 0 4px;
}
#bluetooth.connected,
#custom-power-profile.performance,
#custom-claude-context.critical,
#custom-claude-context.halfday,
#battery.warning:not(.charging),
#battery.critical:not(.charging) {
  color: @@ACC@@;
}

/* fill tracks */
#cpu.bar,
#memory.bar,
#disk.bar {
  font-size: 1px;
  min-width: 34px;
  min-height: 0;
  padding: 0;
  margin: 9px 6px 9px 0;
  border-radius: 4px;
  background-color: @@WELL@@;
  background-image: linear-gradient(180deg, @@FILL_A@@, @@FILL_B@@);
  background-repeat: no-repeat;
  background-size: 5% 100%;
  box-shadow: inset 1px 1px 2px @@WELL_LO@@, inset -1px -1px 1px @@WELL_HI@@;
}
@@STEPS@@
"""

# Appended after the universal block, whose window#waybar rules outrank the
# stylesheet above. Caffeine on = the lit orange switch of the design.
SOFT_CSS_TAIL = """/* --- Soft theme: caffeine as a switch, warnings in the one accent --- */
window#waybar #custom-caffeine {
  padding: 0 7px;
  margin: 3px 2px;
  border-radius: 11px;
}
window#waybar #custom-caffeine.activated {
  color: #ffffff;
  background: linear-gradient(180deg, @@HOT_A@@, @@HOT_B@@);
  box-shadow: 0 0 5px @@GLOW@@;
}
window#waybar #disk.warning,
window#waybar #disk.critical,
window#waybar #custom-hayabune.soon,
window#waybar #custom-hayabune.now {
  color: @@ACC@@;
}
"""


def _soft_vals(name):
    t = SOFT_THEMES[name]
    pal = t["palette"]
    steps = []
    for cls, n in SOFT_STEPS.items():
        sel = ",\n".join("#%s.bar.%s" % (m, cls) for m in ("cpu", "memory", "disk"))
        rule = "  background-size: %d%% 100%%;\n" % n
        if n >= 80:
            rule += ("  background-image: linear-gradient(180deg, %s, %s);\n"
                     "  box-shadow: 0 0 4px %s;\n"
                     % (t["css"]["HOT_A"], t["css"]["HOT_B"], t["css"]["GLOW"]))
        steps.append("%s {\n%s}" % (sel, rule))
    return dict(t["css"], TEXT=pal["text"], SUB=pal["subtext"], ACC=pal["accent"],
                STEPS="\n".join(steps))


def soft_css(name):
    return _tokyo_fill(SOFT_CSS, _soft_vals(name))


def soft_config(cfg, name):
    """Lay out one Soft bar. Module definitions not listed here (exec paths,
    click actions) stay the parent's."""
    pal = SOFT_THEMES[name]["palette"]

    def k(label):
        return "<span color='%s'>%s</span>" % (pal["subtext"], label)

    cfg["custom/launcher"] = {
        "format": "\u25cf",
        "tooltip-format": "App menu",
        "on-click": "~/.local/bin/app-menu.sh",
    }
    clk = cfg.setdefault("clock", {})
    clk["format"] = "{:%a %d %b   <b>%H:%M</b>}"
    clk["format-alt"] = "{:%A %d %B %Y   <b>%H:%M:%S</b>}"
    clk["interval"] = 1
    # the calendar's columns only line up in a monospace font
    clk["tooltip-format"] = "<span font_family='JetBrainsMono Nerd Font'>{calendar}</span>"
    clk.setdefault("calendar", {})["format"] = {
        "months": "<span color='%s'><b>{}</b></span>" % pal["text"],
        "weekdays": "<span color='%s'>{}</span>" % pal["subtext"],
        "today": "<span color='%s'><b><u>{}</u></b></span>" % pal["accent"],
    }
    cfg.setdefault("cpu", {})["format"] = k("CPU") + " {usage}%"
    cfg.setdefault("memory", {})["format"] = k("Mem") + " {percentage}%"
    cfg["disk"] = {
        "interval": 30,
        "path": "/",
        "format": k("Disk") + " {percentage_used}%",
        "tooltip-format": "{path}: {used} of {total} used ({percentage_used}%), {free} free",
        "states": {"warning": 80},
    }
    for m in ("cpu", "memory", "disk"):
        # a blank, not "": waybar hides a module whose text is empty
        cfg[m + "#bar"] = dict(cfg[m], format=" ", states=dict(SOFT_STEPS))
    pa = cfg.setdefault("pulseaudio", {})
    pa["format"] = pa["format-bluetooth"] = k("Vol") + " {volume}%"
    pa["format-muted"] = k("Vol") + " off"
    net = cfg.setdefault("network", {})
    for key in ("format", "format-wifi"):
        net[key] = k("{icon}") + "  {essid}"
    net["format-ethernet"] = k("\U000f0200") + "  Wired"
    net["format-disconnected"] = k("\U000f092d") + "  Offline"
    net.pop("max-length", None)     # see tokyo_config: it collapses to "…"
    bat = cfg.setdefault("battery", {})
    for key in ("format", "format-discharging", "format-charging", "format-plugged"):
        bat[key] = k("{icon}") + "  {capacity}%"
    bat["format-full"] = k("{icon}") + "  Full"
    mp = cfg.setdefault("mpris", {})
    mp.pop("max-length", None)
    mp.pop("dynamic-len", None)
    mp["format"] = mp["format-paused"] = mp["format-stopped"] = "{status_icon} {dynamic}"
    mp["status-icons"] = {"playing": "\U000f040a", "paused": "\U000f03e4", "stopped": "\U000f04db"}
    mp["dynamic-order"] = mp["dynamic-importance-order"] = ["position", "length"]
    cfg["custom/claude-context"] = {
        "exec": "~/.local/bin/claude-context.sh --percent",
        "return-type": "json",
        "interval": 10,
        "format": k("Claude") + " {}",
        "tooltip": True,
    }
    hb = cfg.setdefault("custom/hayabune", {})
    hb["exec"] = "~/.local/bin/hayabune-waybar --plain 2>/dev/null"
    hb["format"] = k("\uf0e0") + " {}"
    ws = "niri/workspaces" if "niri/workspaces" in cfg else "sway/workspaces"
    cfg.setdefault(ws, {}).update({
        "persistent-workspaces": {"*": 5}, "format": "{icon}",
        "format-icons": {str(n): str(n) for n in range(1, 11)}})
    if SOFT_THEMES[name].get("japanese"):
        # the same labels as the Japan themes (tokyo_config explains them)
        clk["format"] = "{:%m月%d日   <b>%H:%M</b>}"
        clk["format-alt"] = "{:%Y年%m月%d日   <b>%H:%M:%S</b>}"
        cfg["cpu"]["format"] = k("算") + " {usage}%"
        cfg["memory"]["format"] = k("記") + " {percentage}%"
        cfg["disk"]["format"] = k("庫") + " {percentage_used}%"
        pa["format"] = pa["format-bluetooth"] = k("音") + " {volume}%"
        pa["format-muted"] = k("音") + " 消音"
        for key in ("format", "format-wifi"):
            net[key] = k("網") + " {essid}"
        net["format-ethernet"] = k("網") + " 有線"
        net["format-disconnected"] = k("網") + " 切断"
        for key in ("format", "format-discharging", "format-plugged"):
            bat[key] = k("電") + " {capacity}%"
        bat["format-charging"] = k("電") + " 充 {capacity}%"
        bat["format-full"] = k("電") + " 満"
        cfg["custom/claude-context"]["format"] = k("用") + " {}"
        hb["format"] = k("便") + " {}"
        cfg[ws]["format-icons"] = dict(JP_NUM)
    cfg["custom/tray-arrow"] = {"format": "\U000f0141", "tooltip": False}
    groups = {
        "sf-info": ["custom/weather", "custom/hayabune", "custom/claude-context"],
        "sf-load": ["cpu", "cpu#bar", "memory", "memory#bar", "disk", "disk#bar"],
        "sf-link": ["pulseaudio", "network", "battery"],
        "sf-keys": ["bluetooth", "custom/power-profile",
                    "custom/notification-silencing-indicator",
                    "custom/caffeine", "custom/update"],
        "sf-tray": ["custom/tray-arrow", "tray"],
    }
    for g, mods in groups.items():
        cfg["group/" + g] = {"orientation": "horizontal", "modules": mods}
    cfg["group/sf-tray"]["drawer"] = {"transition-duration": 300,
                                      "transition-left-to-right": False}
    # No modules-center: it would cap the right-hand row at half the width
    cfg["modules-left"] = ["custom/launcher", ws, "clock", "mpris"]
    cfg.pop("modules-center", None)
    cfg["modules-right"] = ["group/" + g for g in groups]
    # a panel floating on the wallpaper
    cfg["height"] = 38
    cfg["margin-top"] = 4
    cfg["margin-left"] = cfg["margin-right"] = 8


for _sn, _s in SOFT_THEMES.items():
    CUSTOM_THEMES[_sn] = SOFT_PARENT
    CUSTOM_PALETTES[_sn] = _s["palette"]
    THEME_CSS_PATCHES[_sn] = _tokyo_fill(SOFT_CSS_TAIL, _soft_vals(_sn))


def theme_category(name):
    """The picker submenu of a CUSTOM_THEMES entry."""
    if name in TOKYO_THEMES:
        return "Japan"
    return "Soft" if name in SOFT_THEMES else "Custom"



def process_theme(src_dir, name, category="HANCORE"):
    cfg_path = src_dir / "config.jsonc"
    raw = recolor(cfg_path.read_bytes().decode("utf-8", errors="replace"), name)
    cfg = json.loads(strip_jsonc(raw))
    cfg, _dropped = adapt_config(cfg, name)
    if name in TOKYO_THEMES:
        tokyo_config(cfg, name)
    elif name in SOFT_THEMES:
        soft_config(cfg, name)

    css_text = recolor((src_dir / "style.css").read_text(errors="replace"), name)
    if name in TOKYO_THEMES:
        css_text = tokyo_css(name)   # its own stylesheet, not the parent's
    elif name in SOFT_THEMES:
        css_text = soft_css(name)
    css_text = strip_gtk4_at_rules(css_text)

    # Fix a malformed comment in HANCORE's v2.9e style.css: a "/* remove comment
    # for cava color transmissions" block (meant to keep the #mpris cava rule
    # disabled by default) is never closed AND nests a /*optional*/ inline
    # comment inside it, so GTK rejects the whole stylesheet and the bar renders
    # unstyled. De-nest the inline note and close the block after the #mpris
    # rule, keeping it disabled as the author intended. Harmless no-op on every
    # other theme (the anchor strings don't occur).
    if "/* remove comment for cava color transmissions" in css_text:
        css_text = css_text.replace(
            "background-color: @red; /*optional use @red for omarchy logo "
            "consistencie or @fg to match other themes colors*/",
            "background-color: @red;")
        css_text = css_text.replace(
            "}\n\n\n#network.disconnected,", "}\n*/\n\n\n#network.disconnected,", 1)

    # power-profiles-daemon became custom/power-profile in the config (see
    # 3c2), so its widget id is now #custom-power-profile; rename the
    # selectors (the .balanced/.performance/.power-saver classes carry over
    # from the module's JSON "class").
    css_text = css_text.replace("#power-profiles-daemon", "#custom-power-profile")

    # per-theme geometry retunes (e.g. slim the v7.x pill bars to the v7.2 look)
    for find, repl in THEME_CSS_SUBS.get(name, []):
        css_text = css_text.replace(find, repl)

    # locally-imported css files (./rose-pine.css)
    imported = []
    for m in re.findall(r'@import\s+"([^"]+)"', css_text):
        p = (src_dir / m).resolve()
        if p.is_file():
            imported.append(recolor(p.read_text(errors="replace"), name))

    palette, dark, by_role = extract_palette(css_text, imported, raw)
    star_pin = {}
    if name in CUSTOM_PALETTES:
        own = dict(CUSTOM_PALETTES[name])
        star_pin = {k: own.pop(k) for k in list(own) if k.startswith("star_")}
        palette.update(own)
        dark = luminance(palette["base"]) < 0.5
    radius, font = extract_design(css_text)
    palette["radius"] = radius
    palette["elem_radius"] = max(0, radius - 4)
    # Soft: menus and notifications line up in columns, so they keep the
    # monospace font; only the bar is set in Red Hat Text.
    palette["font"] = "JetBrainsMono Nerd Font Propo" if name in SOFT_THEMES else font

    tdir = CONF / "waybar" / "themes" / name
    tdir.mkdir(parents=True, exist_ok=True)
    write_text(tdir / CATEGORY_FILE, category + "\n")

    out_cfg = json.dumps(cfg, indent=2, ensure_ascii=False) + "\n"
    # A few themes dim a module (e.g. mpris when paused) with a Pango
    # color='black' span. On these dark bars that text is all but invisible.
    # Repaint any hardcoded black Pango color with the theme's own foreground
    # so the dimmed text stays legible. (CSS color:#000/black is left alone -
    # there it sits on a light pill, e.g. #network.disconnected, and is correct.)
    for blk in ("color='black'", 'color="black"', "color='#000000'",
                "color='#000'", "color='#000000ff'"):
        out_cfg = out_cfg.replace(blk, "color='%s'" % palette["text"])
    write_text(tdir / "config.jsonc", out_cfg)
    # Replace the upstream "@import ../omarchy/current/theme/waybar.css"
    # with the palette INLINED: waybar's own css-import preprocessing pass
    # (its "[debug] Parsing imports" step) mangles the rest of the
    # stylesheet when the import is present - every rule after the import
    # line, including the workspace block appended below, silently never
    # applied. Inlining the @define-colors (and the base-text-color rule)
    # sidesteps waybar's importer entirely. Verified live: identical css
    # with the import line removed renders the focused-workspace
    # indicator; with it, nothing after it applies.
    palette_inline = re.sub(r"^/\*.*?\*/\s*", "",
                            PALETTE_CSS_TEMPLATE.format(name=name, **palette),
                            flags=re.S).rstrip("\n")
    css_text, n_palette = re.subn(r'^@import\s+"[^"]*omarchy[^"]*"\s*;?\s*$',
                                  palette_inline, css_text, count=1, flags=re.M)
    if n_palette == 0:
        # No omarchy @import to swap the palette into: these themes @import
        # a sibling palette (e.g. rose-pine.css) that only defines colors,
        # so the base text-color rule never landed and unstyled widget text
        # (the focused-window title, the idle DND bell) fell back to GTK's
        # near-black default - invisible on the dark bar. Append the palette
        # at the very end (last rule wins only for inherited defaults, so it
        # never shadows the theme's explicit per-widget colors).
        css_text = css_text.rstrip("\n") + "\n\n" + palette_inline
    ws_css = (WORKSPACE_STATES_CSS
              .replace("@ACCENT@", palette["accent"])
              .replace("@BASE@", palette["base"])
              .replace("@TEXT@", palette["text"])
              .replace("@WARNING@", palette["yellow"]))
    css_out = css_text.rstrip("\n") + "\n" + ws_css
    patch = THEME_CSS_PATCHES.get(name)
    if patch:
        css_out = css_out.rstrip("\n") + "\n" + patch
    write_text(tdir / "style.css", css_out)
    write_text(tdir / "palette.css", PALETTE_CSS_TEMPLATE.format(name=name, **palette))

    # bundled extras (scripts + imported css), screenshots excluded
    for f in src_dir.iterdir():
        if f.name.endswith(".png") or f.name in ("config.jsonc", "style.css"):
            continue
        if f.is_file():
            if f.name == "window_pill.py":
                write_text(tdir / f.name,
                           WINDOW_PILL_TEMPLATE.replace("@ACCENT@", palette["accent"]).replace("@TEXT@", palette["text"]))
            elif f.name.endswith(".css") and name in CUSTOM_RECOLOR:
                write_text(tdir / f.name, recolor(f.read_text(errors="replace"), name))
            else:
                shutil.copy2(f, tdir / f.name)
            if f.name.endswith((".py", ".sh")):
                (tdir / f.name).chmod(0o755)

    # Some themes (e.g. v1.9b, v1.9c) reference window_pill.py in their
    # config's exec but upstream never bundles the script in the theme dir,
    # so rewrite_cmd points exec at a path that doesn't exist and the module
    # stays dead. Synthesize the pill from the template whenever the config
    # asks for it but the bundled-extras copy above didn't produce it.
    if "window_pill.py" in out_cfg and not (tdir / "window_pill.py").exists():
        write_text(tdir / "window_pill.py",
                   WINDOW_PILL_TEMPLATE.replace("@ACCENT@", palette["accent"]).replace("@TEXT@", palette["text"]))
        (tdir / "window_pill.py").chmod(0o755)
    # cava.sh / scrolling-mpris.py have no template - if a config ever
    # references one without bundling it, surface the stale ref loudly.
    for _s in ("cava.sh", "scrolling-mpris.py"):
        if _s in out_cfg and not (tdir / _s).exists():
            print("WARNING theme %s references %s but it was not bundled"
                  % (name, _s), file=sys.stderr)

    p = palette
    write_text(CONF / "rofi" / "themes" / (name + ".rasi"),
               ROFI_TEMPLATE.format(**p))
    write_text(CONF / "rofi" / "themes" / (name + "-powermenu.rasi"),
               ROFI_POWERMENU_TEMPLATE.format(**p))
    write_text(CONF / "kitty" / "themes" / (name + ".conf"),
               KITTY_TEMPLATE.format(name=name, **p))
    write_text(CONF / "dunst" / "themes" / (name + ".dunstrc"),
               DUNST_TEMPLATE.format(**p))
    write_text(CONF / "starship" / "themes" / (name + ".toml"),
               STARSHIP_TEMPLATE.format(**dict(starship_colors(palette, by_role), **star_pin)))
    write_text(CONF / "sway" / "themes" / (name + ".conf"),
               BORDERS_TEMPLATE.format(**p))
    write_text(CONF / "polybar" / "themes" / (name + ".ini"),
               COLORS_INI_TEMPLATE.format(name=name, **p))
    return len(json.dumps(cfg)), dark


def main():
    src_conf = CLONE / "config"
    names = []
    for d in sorted(src_conf.iterdir()):
        if not d.is_dir() or d.name == "test" or not (d / "config.jsonc").is_file():
            continue
        names.append(d.name.lower())
    if not names:
        print("no themes found in %s" % src_conf)
        return 1

    ok, failed = [], []
    for d in sorted(src_conf.iterdir()):
        if not d.is_dir() or d.name == "test" or not (d / "config.jsonc").is_file():
            continue
        name = d.name.lower()
        try:
            process_theme(d, name)
            ok.append(name)
            print("theme %s: installed" % name)
        except Exception as e:
            failed.append(name)
            print("theme %s: FAILED (%s)" % (name, e))

    # rice-synthesized themes (built from an upstream theme's source)
    src_by_name = {d.name.lower(): d for d in src_conf.iterdir() if d.is_dir()}
    derived = [(n, p, "HANCORE") for n, p in DERIVED_THEMES.items()]
    derived += [(n, p, theme_category(n)) for n, p in CUSTOM_THEMES.items()]
    for name, parent, category in derived:
        d = src_by_name.get(parent)
        if d is None or not (d / "config.jsonc").is_file():
            print("theme %s: skipped (parent %s not in clone)" % (name, parent))
            continue
        try:
            process_theme(d, name, category)
            ok.append(name)
            print("theme %s: installed (%s, derived from %s)" % (name, category, parent))
        except Exception as e:
            failed.append(name)
            print("theme %s: FAILED (%s)" % (name, e))

    # seed the active theme everywhere the switcher looks: keep the user's
    # current pick across a re-run (current-theme-name, if that theme was
    # installed again), else the first theme
    if ok:
        name = ok[0]
        try:
            prev = (CONF / "waybar" / "current-theme-name").read_text().strip()
        except OSError:
            prev = ""
        if prev in ok:
            name = prev
        t = CONF / "waybar" / "themes" / name
        shutil.copy2(t / "config.jsonc", CONF / "waybar" / "config.jsonc")
        shutil.copy2(t / "style.css", CONF / "waybar" / "style.css")
        # copy any sibling .css the style.css @imports by relative path (e.g.
        # rose-pine.css / colors.css) so the import resolves from ~/.config/waybar/
        for extra in t.glob("*.css"):
            if extra.name != "style.css":
                shutil.copy2(extra, CONF / "waybar" / extra.name)
        om = CONF / "omarchy" / "current" / "theme"
        om.mkdir(parents=True, exist_ok=True)
        shutil.copy2(t / "palette.css", om / "waybar.css")
        (CONF / "sway").mkdir(parents=True, exist_ok=True)
        shutil.copy2(CONF / "sway" / "themes" / (name + ".conf"),
                     CONF / "sway" / "current-borders.conf")
        shutil.copy2(CONF / "rofi" / "themes" / (name + ".rasi"), CONF / "rofi" / "current.rasi")
        shutil.copy2(CONF / "rofi" / "themes" / (name + "-powermenu.rasi"),
                     CONF / "rofi" / "current-powermenu.rasi")
        shutil.copy2(CONF / "kitty" / "themes" / (name + ".conf"), CONF / "kitty" / "current.conf")
        shutil.copy2(CONF / "dunst" / "themes" / (name + ".dunstrc"), CONF / "dunst" / "dunstrc")
        st_toml = CONF / "starship.toml"
        if st_toml.is_symlink():
            # don't write through e.g. mybash's symlinked starship.toml
            st_toml.unlink()
        shutil.copy2(CONF / "starship" / "themes" / (name + ".toml"), st_toml)
        write_text(CONF / "waybar" / "current-theme-name", name + "\n")
        print("active theme seeded: %s" % name)

    print("done: %d installed, %d failed" % (len(ok), len(failed)))
    return 0 if not failed else 2


if __name__ == "__main__":
    sys.exit(main())
HANCOREGEN_EOF
  HANCORE_OUT="$(python3 -I "$HANCORE_TMP/hancore-theme-gen.py" "$HANCORE_TMP" "$HOME" 2>&1)" \
    || warn "Theme adaptation reported failures:$(printf '%s\n' "$HANCORE_OUT" | tail -5)"
  log "$(printf '%s\n' "$HANCORE_OUT" | tail -2 | head -1)"
  unset HANCORE_OUT
else
  warn "git clone of HANCORE-linux/waybar-themes failed (network issue?) - no bar themes installed; re-run this script later."
fi
rm -rf "$HANCORE_TMP"

# Desktop Theme picker previews: a picture of every bar, rendered in advance
# with demo data (niri-build/render-waybar-previews.py) and kept in the repo.
# waybar-theme-picker.py shows them; without them the picker is a plain rofi list.
if [ -d "$CONF/waybar/themes" ]; then
  # The picker is GTK 4 (PyGObject); without it waybar-theme.sh uses rofi.
  # --- picker deps (OpenMandriva) ---
  sudo dnf install -y --setopt=strict=0 python-gobject3 gtk4.0 lib64gtk-gir4.0 >/dev/null 2>&1 || true
  # --- end picker deps ---
  PREV="$HOME/.local/share/waybar-theme-previews"
  mkdir -p "$PREV"
  __pv_args=()
  for __pv_d in "$CONF/waybar/themes"/*/; do
    __pv_t="$(basename "$__pv_d")"
    __pv_args+=(-o "$PREV/$__pv_t.png.part" "https://raw.githubusercontent.com/ms4ndst/linux-postinstall/main/waybar-previews/$__pv_t.png")
  done
  [ ${#__pv_args[@]} -gt 0 ] && curl -fsSL --parallel --max-time 60 "${__pv_args[@]}" >/dev/null 2>&1 || true
  __pv_n=0
  for __pv_f in "$PREV"/*.png.part; do
    [ -f "$__pv_f" ] || continue
    # Keep only real PNGs (a theme with no preview yet just has none).
    if [ "$(head -c 8 "$__pv_f" | od -An -tx1 | tr -d ' \n')" = "89504e470d0a1a0a" ]; then
      mv -f "$__pv_f" "${__pv_f%.part}"; __pv_n=$((__pv_n + 1))
    else
      rm -f "$__pv_f"
    fi
  done
  log "Desktop Theme previews: $__pv_n downloaded (the picker falls back to a plain list without them)."
  unset __pv_args __pv_d __pv_t __pv_f __pv_n
fi

# Helper shims the adapted themes' modules exec by name - installed into
# ~/.local/bin, which waybar-launch.sh puts on the bar's PATH.
log "Writing theme helper shims (wttrbar, battery status, update check)..."
cat > "$BIN/wttrbar" <<'HANCORESHIM_EOF'
#!/usr/bin/env python3
"""wttrbar shim for the HANCORE waybar themes.

The real wttrbar (github.com/bjesus/wttrbar) is a Go binary not packaged for
Fedora or OpenMandriva. This implements the subset of its CLI the HANCORE configs use
(--nerd, --location <name>, --custom-indicator <json>, --fahrenheit) and its
JSON output shape, so the themes' custom/weather modules work as-is:
  {"text": "15°", "alt": "Sunny", "tooltip": "Sunny: 15°C (feels 14°)"}

Data source: open-meteo.com (free, no API key). The original wttr.in backend is
a single host that is frequently down or blocked on corporate networks (a
connection-refused there is what makes the widget show nothing); open-meteo is
reliable and reachable. Location is a city name resolved via open-meteo's
geocoding API (cached), or a literal "lat,lon"; pick it with --location, the
WEATHER_LOCATION env var, or ~/.config/weather/location. With none of those set
the location FOLLOWS THE PUBLIC IP (office egress -> Stockholm, home -> wherever
you are), cached 30 min so moving networks updates within the hour without
hitting the geo service every refresh; Stockholm is the last-ditch fallback.

Called by waybar every 60s; a fetch failure prints the last good value when
cached, else an empty placeholder so the module just hides.
"""
import json
import os
import re
import sys
import urllib.parse
import urllib.request

NERD_ICONS = [
    ("thunder", "󰖝"), ("lightning", "󰖝"), ("storm", "󰖝"),
    ("snow", "󰖜"), ("sleet", "󰖞"), ("blizzard", "󰖜"),
    ("rain", "󰖗"), ("drizzle", "󰖗"), ("shower", "󰖗"), ("pouring", "󰖗"),
    ("fog", "󰖔"), ("mist", "󰖔"), ("haze", "󰖔"),
    ("overcast", "󰖕"), ("cloudy", "󰖒"),
    ("sunny", "󰖳"), ("clear", "󰖳"),
]
FALLBACK_ICON = "󰖒"

# WMO weather code -> (description, icon keyword matched against NERD_ICONS).
WMO = {
    0: ("Clear", "clear"), 1: ("Mainly clear", "clear"),
    2: ("Partly cloudy", "cloudy"), 3: ("Overcast", "overcast"),
    45: ("Fog", "fog"), 48: ("Rime fog", "fog"),
    51: ("Light drizzle", "drizzle"), 53: ("Drizzle", "drizzle"),
    55: ("Heavy drizzle", "drizzle"),
    56: ("Freezing drizzle", "sleet"), 57: ("Freezing drizzle", "sleet"),
    61: ("Light rain", "rain"), 63: ("Rain", "rain"), 65: ("Heavy rain", "rain"),
    66: ("Freezing rain", "sleet"), 67: ("Freezing rain", "sleet"),
    71: ("Light snow", "snow"), 73: ("Snow", "snow"), 75: ("Heavy snow", "snow"),
    77: ("Snow grains", "snow"),
    80: ("Rain showers", "shower"), 81: ("Rain showers", "shower"),
    82: ("Violent showers", "pouring"),
    85: ("Snow showers", "snow"), 86: ("Snow showers", "snow"),
    95: ("Thunderstorm", "thunder"),
    96: ("Thunderstorm, hail", "thunder"), 99: ("Thunderstorm, hail", "thunder"),
}

CACHE_DIR = os.path.expanduser("~/.cache")
GEO_CACHE = os.path.join(CACHE_DIR, "weather-geocode.json")
LAST_CACHE = os.path.join(CACHE_DIR, "wttrbar-last.json")
IPGEO_CACHE = os.path.join(CACHE_DIR, "weather-ipgeo.json")
IPGEO_TTL = 1800  # 30 min: refresh as you move, but don't hit the geo service every 60s refresh


def parse_args(argv):
    opts = {"location": None, "nerd": False, "fahrenheit": False,
            "custom_indicator": None, "main_indicator": "weatherDesc"}
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--nerd":
            opts["nerd"] = True
        elif a == "--fahrenheit":
            opts["fahrenheit"] = True
        elif a in ("--location", "--loc") and i + 1 < len(argv):
            opts["location"] = argv[i + 1]; i += 1
        elif a.startswith("--location="):
            opts["location"] = a.split("=", 1)[1]
        elif a in ("--custom-indicator", "--custom-indicator-text") and i + 1 < len(argv):
            try:
                opts["custom_indicator"] = json.loads(argv[i + 1])
            except ValueError:
                pass
            i += 1
        elif a == "--main-indicator" and i + 1 < len(argv):
            opts["main_indicator"] = argv[i + 1]; i += 1
        i += 1
    return opts


def icon_for(keyword):
    k = keyword.lower()
    for key, glyph in NERD_ICONS:
        if key in k:
            return glyph
    return FALLBACK_ICON


def _get_json(url):
    req = urllib.request.Request(url, headers={"User-Agent": "wttrbar-shim"})
    with urllib.request.urlopen(req, timeout=10) as r:
        return json.load(r)


def _read_cache(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return {}


def _write_cache(path, obj):
    try:
        os.makedirs(CACHE_DIR, exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            json.dump(obj, f)
    except Exception:
        pass


def _label_from(city, country):
    label = (city or "").strip()
    if country:
        label = (label + ", " + country).strip(", ")
    return label or "Current location"


def ip_geolocate():
    """Best-effort locate by public IP -> (lat, lon, label), or None.

    Cached for IPGEO_TTL. Both providers are key-free; ipinfo.io is tried first
    (more accurate city), ip-api.com (plain http) is the corporate-net fallback.
    On a network failure we fall back to the last cached IP location if any."""
    import time
    cache = _read_cache(IPGEO_CACHE)
    now = time.time()
    if (cache.get("ts") and now - cache["ts"] < IPGEO_TTL
            and cache.get("lat") is not None):
        return cache["lat"], cache["lon"], cache["label"]
    try:
        j = _get_json("https://ipinfo.io/json")
        if j.get("loc"):
            lat, lon = (float(x) for x in j["loc"].split(",", 1))
            label = _label_from(j.get("city"), j.get("country"))
            _write_cache(IPGEO_CACHE, {"lat": lat, "lon": lon, "label": label, "ts": now})
            return lat, lon, label
    except Exception:
        pass
    try:
        j = _get_json("http://ip-api.com/json/?fields=status,city,country,lat,lon")
        if j.get("status") == "success" and j.get("lat") is not None:
            label = _label_from(j.get("city"), j.get("country"))
            _write_cache(IPGEO_CACHE, {"lat": j["lat"], "lon": j["lon"], "label": label, "ts": now})
            return j["lat"], j["lon"], label
    except Exception:
        pass
    if cache.get("lat") is not None:  # network down: reuse the last known IP location
        return cache["lat"], cache["lon"], cache["label"]
    return None


def resolve_location(opts):
    """Return (lat, lon, label). Accepts 'lat,lon' or a city name (geocoded);
    with nothing explicitly set, follows the public IP (see ip_geolocate)."""
    loc = opts["location"] or os.environ.get("WEATHER_LOCATION")
    if not loc:
        try:
            with open(os.path.expanduser("~/.config/weather/location"),
                      encoding="utf-8") as f:
                loc = f.read().strip()
        except Exception:
            loc = ""
    if not loc:
        ip = ip_geolocate()
        if ip:
            return ip
        loc = "Stockholm"

    m = re.match(r"^\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*$", loc)
    if m:
        return float(m.group(1)), float(m.group(2)), loc

    cache = _read_cache(GEO_CACHE)
    if loc in cache:
        c = cache[loc]
        return c[0], c[1], c[2]

    url = ("https://geocoding-api.open-meteo.com/v1/search?name="
           + urllib.parse.quote(loc) + "&count=1&language=en&format=json")
    res = _get_json(url)
    hit = (res.get("results") or [None])[0]
    if not hit:
        raise ValueError("no geocoding result for %r" % loc)
    label = hit.get("name", loc)
    if hit.get("country_code"):
        label = "%s, %s" % (label, hit["country_code"])
    lat, lon = hit["latitude"], hit["longitude"]
    cache[loc] = [lat, lon, label]
    _write_cache(GEO_CACHE, cache)
    return lat, lon, label


def main():
    opts = parse_args(sys.argv[1:])
    unit = "°F" if opts["fahrenheit"] else "°C"
    tunit = "fahrenheit" if opts["fahrenheit"] else "celsius"
    try:
        lat, lon, label = resolve_location(opts)
        url = ("https://api.open-meteo.com/v1/forecast?latitude=%s&longitude=%s"
               "&current=temperature_2m,apparent_temperature,weather_code"
               "&temperature_unit=%s&timezone=auto" % (lat, lon, tunit))
        cur = _get_json(url).get("current", {})
        code = int(cur.get("weather_code", -1))
        temp = round(cur.get("temperature_2m"))
        feels = round(cur.get("apparent_temperature"))
    except Exception:
        last = _read_cache(LAST_CACHE)
        if last.get("text"):
            print(json.dumps(last))
        else:
            print(json.dumps({"text": "", "alt": "", "tooltip": "weather unavailable"}))
        return

    desc, icon_key = WMO.get(code, ("Unknown", "cloudy"))
    glyph = icon_for(icon_key)
    if opts["custom_indicator"]:
        glyph = opts["custom_indicator"].get(desc, glyph)
    if not opts["nerd"]:
        glyph = ""  # non-nerd fonts would show a tofu box for the glyphs

    out = {
        "text": "%s %s%s" % (glyph, temp, unit),
        "alt": desc,
        "tooltip": "%s: %s%s (feels %s%s) — %s" % (desc, temp, unit, feels, unit, label),
    }
    print(json.dumps(out))
    _write_cache(LAST_CACHE, out)


if __name__ == "__main__":
    main()
HANCORESHIM_EOF
cat > "$BIN/hancore-battery-status" <<'HANCORESHIM_EOF'
#!/usr/bin/env bash
# hancore-battery-status shim: the HANCORE waybar themes' battery modules
# run this for their tooltip text (was: omarchy-battery-status, part of
# Omarchy). Prints a short upower summary of the first battery.
set -u
dev="$(upower -e 2>/dev/null | grep -m1 '_BAT')"
if [ -z "$dev" ]; then
  echo "No battery"
  exit 0
fi
upower -i "$dev" | awk -F: '
  /state|percentage|time to (full|empty)/ {
    gsub(/^[ \t]+|[ \t]+$/, "", $2); gsub(/^[ \t]+/, "", $1);
    printf "%s: %s\n", $1, $2
  }'
HANCORESHIM_EOF
cat > "$BIN/hancore-update-check" <<'HANCORESHIM_EOF'
#!/usr/bin/env bash
# hancore-update-check shim: the HANCORE waybar themes' custom/update
# module execs this (was: omarchy-update-available, which checks for
# Omarchy's own updates). Prints the pending-dnf-update COUNT once and
# exits (including "0" when there are none). The waybar module is the
# one that schedules it: an `interval` poll keeps the count roughly
# fresh, and a `signal` (SIGRTMIN+9) lets it be re-run on demand -
# software-update.sh fires that signal the instant an upgrade finishes,
# so the count drops to 0 immediately instead of lingering for a whole
# poll cycle (the old version looped internally on a 15-min sleep, so
# the indicator stayed stale for up to 15 min after installing updates).
# NOTE: this is one-shot on purpose - the module MUST set an interval,
# or waybar re-execs an instantly-exiting command in a tight loop.
#
# The module's on-click opens software-update.sh in a floating kitty
# (UpdatesTask window rule in the sway config).
set -u
count="$(timeout 10 dnf check-update -q 2>/dev/null | grep -cE '^\S+\.(x86_64|noarch|i686|aarch64|znver1|s390x|ppc64le)[[:space:]]')"
printf '󰂪 %s\n' "${count:-0}"
HANCORESHIM_EOF
cat > "$BIN/vscode-theme-sync" <<'HANCORESHIM_EOF'
#!/usr/bin/env bash
# vscode-theme-sync: point VS Code's workbench.colorTheme at this rice's
# generated extension theme for the ACTIVE desktop theme (label = the
# title-cased theme name, exactly how generate-vscode-themes.py
# contributes it) - for VS Code AND any installed forks (Cursor, and
# Antigravity - a Cursor-lineage fork; its data folder is ~/.antigravity,
# verified from its app.asar). Each installed app gets the same
# workbench.colorTheme and a copy of the extension, so their workbench
# chrome - title bar, tab bar, window control buttons - follows the
# desktop theme too instead of the fork's stock default.
# Run by app-theme-sync.sh on every theme switch; the apps watch
# settings.json and apply the new editor theme live.
#
# settings.json is JSONC - comments and trailing commas are legal there
# (jq chokes on both) and the file may have CRLF endings - so the edit is
# a line-level regex swap in python instead of a JSON round-trip.
set -u
name="$(cat "$HOME/.config/waybar/current-theme-name" 2>/dev/null || true)"
[ -n "$name" ] || exit 0
label="$(printf '%s' "$name" | tr '-' ' ' | awk '{for(i=1;i<=NF;i++) $i=toupper(substr($i,1,1)) tolower(substr($i,2))}1')"

MASTER_EXT="$HOME/.vscode/extensions/linux-postinstall-rice-themes"
MASTER_VER="$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "$MASTER_EXT/package.json" 2>/dev/null | head -1)"

# config-dir name | extensions dir  (an app counts as installed when
# ~/.config/<name> exists - the forks all create it on first run)
APPS=(
  "Code|$HOME/.vscode/extensions"
  "Cursor|$HOME/.cursor/extensions"
  "Antigravity|$HOME/.antigravity/extensions"
)

ver_of() { sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "$1/package.json" 2>/dev/null | head -1; }

for entry in "${APPS[@]}"; do
  conf="${entry%%|*}"
  extdir="${entry#*|}"
  [ -d "$HOME/.config/$conf" ] || continue   # app not installed

  # Keep a copy of the extension in every fork's extensions dir. The
  # master (maintained by generate-vscode-themes.py at section 15) is
  # the VS Code copy itself; forks get refreshed whenever its version
  # moves, so a theme regeneration reaches them on the next switch.
  if [ -n "$MASTER_VER" ] && [ "$extdir" != "$HOME/.vscode/extensions" ]; then
    if [ "$(ver_of "$extdir/linux-postinstall-rice-themes")" != "$MASTER_VER" ]; then
      mkdir -p "$extdir"
      rm -rf "$extdir/linux-postinstall-rice-themes"
      cp -a "$MASTER_EXT" "$extdir/linux-postinstall-rice-themes" 2>/dev/null || true
    fi
  fi

  settings="$HOME/.config/$conf/User/settings.json"
  mkdir -p "$(dirname "$settings")"
  python3 - "$settings" "$label" <<'VSEOF'
import re
import sys

path, label = sys.argv[1], sys.argv[2]
try:
    src = open(path, encoding="utf-8").read()
except OSError:
    src = "{}"

pat = re.compile(r'("workbench[.]colorTheme"\s*:\s*)"[^"]*"')
if pat.search(src):
    out = pat.sub(lambda m: m.group(1) + '"' + label + '"', src, count=1)
else:
    out = '{' + chr(10) + '    "workbench.colorTheme": "%s",' % label + src[1:]
open(path, "w", encoding="utf-8").write(out)
VSEOF
done
HANCORESHIM_EOF
chmod +x "$BIN/wttrbar" "$BIN/hancore-battery-status" "$BIN/hancore-update-check" "$BIN/vscode-theme-sync"

# Nerd Font widget glyphs for the helper scripts the sections below sed
# into $BIN (polybar-bluetooth/caffeine/dnd/layout). These were defined
# by the old theme-collection section that's gone now; carried over
# verbatim so the literal Private-Use-Area glyphs stay byte-exact.
ICO_BT=$''
ICO_COFFEE=$''      # nf-fa-coffee
ICO_BELL=$''      # nf-fa-bell
ICO_BELL_OFF=$''  # nf-fa-bell-slash
ICO_SPLIT_H=$'󰯌'   # nf-md-view_split_vertical (vertical divider -> side-by-side panes = sway splith)
ICO_SPLIT_V=$'󰯋'   # nf-md-view_split_horizontal (horizontal divider -> stacked panes = sway splitv)
ICO_STACKING=$'󰕪'  # nf-md-view_agenda (sway "stacked" layout)
ICO_TABBED=$'󰓩'    # nf-md-tab (sway "tabbed" layout)

# ----------------------------------------------------------------------------
# 6b. Multi-monitor helper script (polybar per output) + autorandr hotplug hook
# ----------------------------------------------------------------------------
log "Writing multi-monitor helper scripts..."
cat > "$BIN/waybar-launch.sh" <<'RICE_EOF'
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
RICE_EOF
chmod +x "$BIN/waybar-launch.sh"

# fresh-env: exec wrapper for the sway binds above - re-reads the CURRENT
# GTK_THEME from environment.d (waybar-theme.sh keeps it in step with the
# active desktop theme). Sway's own environment is a login-time snapshot,
# so apps launched from its binds would otherwise carry a stale theme
# name - and a GTK app whose inherited GTK_THEME no longer exists falls
# all the way back to stock Adwaita, ignoring the correct gsettings value.
cat > "$BIN/fresh-env" <<'EOF'
#!/usr/bin/env bash
set -u
gt="$(sed -n 's/^GTK_THEME=//p' "$HOME/.config/environment.d/gtk-theme.conf" 2>/dev/null || true)"
[ -n "$gt" ] && export GTK_THEME="$gt"
# Same for the cursor theme, so apps launched from sway's binds pick
# up a cursor-theme.sh switch without a re-login.
ct="$(sed -n 's/^XCURSOR_THEME=//p' "$HOME/.config/environment.d/cursor-theme.conf" 2>/dev/null || true)"
[ -n "$ct" ] && export XCURSOR_THEME="$ct"
exec "$@"
EOF
chmod +x "$BIN/fresh-env"

cat > "$BIN/swaybg-restore.sh" <<'RICE_EOF'
#!/usr/bin/env bash
# Restore the saved wallpaper with swaybg (replaces nitrogen --restore). Picks
# the NEWEST of three sources by mtime, so the most recent wallpaper change
# always wins no matter which tool set it:
#   1. ~/.config/sway/wallpaper-saved   - a bare path, written by the rofi picker
#   2. ~/.azotebg                       - azote's own restore script. azote
#      writes the LATEST pick HERE (one `swaybg -o <out> -i <path> -m <mode>`
#      line per output) under sway - it does NOT keep swaybg.json up to date, so
#      reading only the JSON restores a stale picture.
#   3. ~/.local/share/azote/swaybg.json - azote's older per-output JSON record.
# Falls back to the azote JSON, then ~/.config/sway/wallpaper.png (installer).
# exec_always re-runs this on reload, so kill any previous swaybg first to avoid
# stacking.
set -u
CFG="$HOME/.config/sway"
SAVED="$CFG/wallpaper-saved"
AZOTEBG="$HOME/.azotebg"
AZOTE_JSON="$HOME/.local/share/azote/swaybg.json"

# --- pick the newest existing source by mtime --------------------------------
newest=""; newest_t=0
consider() {
  local f="$1" t
  [ -e "$f" ] || return
  t="$(stat -c %Y "$f" 2>/dev/null)" || return
  if [ "$t" -gt "$newest_t" ]; then newest_t="$t"; newest="$f"; fi
}
consider "$SAVED"; consider "$AZOTEBG"; consider "$AZOTE_JSON"

# Parse the `swaybg ... -o <out> -i <img> -m <mode>` lines azote writes into
# ~/.azotebg (one per output; -o/-m may be absent on a single display).
azotebg_args() {
  local line out img mode
  while IFS= read -r line; do
    case "$line" in *swaybg*-i*) ;; *) continue ;; esac
    out="$(sed -n "s/.*-o '\\([^']*\\)'.*/\\1/p" <<<"$line")"
    [ -z "$out" ] && out="$(sed -n 's/.*-o "\([^"]*\)".*/\1/p' <<<"$line")"
    img="$(sed -n 's/.*-i "\([^"]*\)".*/\1/p' <<<"$line")"
    [ -z "$img" ] && img="$(sed -n "s/.*-i '\\([^']*\\)'.*/\\1/p" <<<"$line")"
    mode="$(sed -n 's/.*-m \([^ &]*\).*/\1/p' <<<"$line")"; [ -z "$mode" ] && mode="fill"
    [ -n "$img" ] && [ -f "$img" ] || continue
    if [ -n "$out" ]; then ARGS+=(-o "$out" -i "$img" -m "$mode")
    else ARGS+=(-i "$img" -m "$mode"); fi
  done < "$AZOTEBG"
}

# Per-output entries from azote's JSON.
azote_json_args() {
  command -v jq >/dev/null 2>&1 || return
  local out path
  while IFS=$'\t' read -r out path; do
    [ -n "$out" ] && [ -n "$path" ] && [ -f "$path" ] \
      && ARGS+=(-o "$out" -i "$path" -m fill)
  done < <(jq -r '.[] | select(.name and .path) | [.name, .path] | @tsv' \
             "$AZOTE_JSON" 2>/dev/null)
}

ARGS=()
case "$newest" in
  "$SAVED")
    IMG="$(cat "$SAVED" 2>/dev/null)"
    [ -n "$IMG" ] && [ -f "$IMG" ] && ARGS=(-i "$IMG" -m fill)
    ;;
  "$AZOTEBG")   azotebg_args ;;
  "$AZOTE_JSON") azote_json_args ;;
esac

# If the newest source produced nothing usable (vanished files, parse miss),
# fall through: azote JSON, then the installer-seeded wallpaper.
[ "${#ARGS[@]}" -eq 0 ] && [ -f "$AZOTE_JSON" ] && azote_json_args
[ "${#ARGS[@]}" -eq 0 ] && [ -f "$CFG/wallpaper.png" ] \
  && ARGS=(-i "$CFG/wallpaper.png" -m fill)
[ "${#ARGS[@]}" -eq 0 ] && exit 0

pkill -x swaybg 2>/dev/null
for _ in 1 2 3 4 5; do pgrep -x swaybg >/dev/null 2>&1 || break; sleep 0.1; done
swaybg "${ARGS[@]}" >/dev/null 2>&1 &
disown || true
RICE_EOF
chmod +x "$BIN/swaybg-restore.sh"
cat > "$BIN/swayidle-launch.sh" <<'RICE_EOF'
#!/usr/bin/env bash
# Idle management for the Sway rice via swayidle. Timings:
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
# all set-screensaver-timeout.sh; $mod+Shift+Escape = screensaver), which
# rewrites the file and re-runs this script to apply it immediately.
# Display-power stays a separate subsystem from the idle screensaver.
# exec_always re-runs this on reload, so single-instance it first.
# The idle context inherits sway's login-time PATH, which does NOT include
# ~/.local/bin - the pipx tools the lock/screensaver chain needs (tte) live
# there, so re-add it before exec.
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
  args+=( timeout "$((OFF_MIN * 60))" 'swaymsg "output * power off"' \
            resume 'swaymsg "output * power on"' )
fi
if [ "$KBD_SW" -eq 1 ]; then
  args+=( timeout "$KBD_SECS" "brightnessctl -q -d '*kbd_backlight*' -s set 0" \
          resume "brightnessctl -q -d '*kbd_backlight*' -r" )
fi
args+=( before-sleep "$HOME/.local/bin/lock.sh --now" )

exec swayidle "${args[@]}"
RICE_EOF
chmod +x "$BIN/swayidle-launch.sh"
cat > "$BIN/weather-float.sh" <<'EOF'
#!/usr/bin/env bash
# Toggle a floating weather window from the waybar weather widget. It matches
# the App Menu's Internet Speed Test window: an opaque kitty TUI in the active
# rice theme's colours (kitty current.conf + the rofi accent), with a title
# bar, the temperature in big block digits beside a wttr.in-style condition
# picture, rounded detail cards and a 4-day forecast. Data comes from
# open-meteo.com (free, no API key) - wttr.in itself is frequently down or
# blocked on corporate networks. r refreshes; q, Esc or any other key closes,
# and so does clicking the widget again.
#
# Location: a city name resolved via open-meteo geocoding, or a literal
# "lat,lon"; set WEATHER_LOCATION or ~/.config/weather/location. With neither
# set the location FOLLOWS THE PUBLIC IP (office egress -> Stockholm, home ->
# wherever you are), cached 30 min; Stockholm is the last-ditch fallback.
set -u

if [ "${1:-}" = "--show" ]; then
  # -c, not a heredoc on stdin: the TUI needs stdin to be the terminal.
  read -r -d '' WEATHER_PY <<'PYEOF'
import json, os, re, select, shutil, sys, termios, threading, time, tty
import urllib.parse, urllib.request
from datetime import datetime

HOME = os.path.expanduser("~")

# ------------------------------------------------------------ palette ----
# Same source as the speed test window: the active rice theme's kitty colours
# (~/.config/kitty/current.conf) plus the rofi accent.
def _hex(s):
    s = s.strip().lstrip("#")[:6]
    return tuple(int(s[i:i + 2], 16) for i in (0, 2, 4))

def load_palette():
    pal = {  # Catppuccin Mocha fallback
        "fg": "#cdd6f4", "bg": "#1e1e2e", "dim": "#6c7086", "accent": "#cba6f7",
        "c1": "#f38ba8", "c2": "#a6e3a1", "c3": "#f9e2af", "c4": "#89b4fa",
        "c5": "#f5c2e7", "c6": "#94e2d5", "c8": "#585b70",
    }
    try:
        with open(os.path.join(HOME, ".config/kitty/current.conf"), encoding="utf-8") as f:
            for line in f:
                m = re.match(r"\s*(foreground|background|color(\d+))\s+(#[0-9a-fA-F]{6})", line)
                if m:
                    key = {"foreground": "fg", "background": "bg"}.get(m.group(1), "c%s" % m.group(2))
                    pal[key] = m.group(3)
        pal["dim"] = pal.get("c8", pal["dim"])
    except OSError:
        pass
    try:
        with open(os.path.join(HOME, ".config/rofi/current.rasi"), encoding="utf-8") as f:
            m = re.search(r"\baccent:\s*(#[0-9a-fA-F]{6})", f.read())
            if m:
                pal["accent"] = m.group(1)
    except OSError:
        pass
    return {k: _hex(v) for k, v in pal.items()}

P = load_palette()
BOLD, RESET = "\033[1m", "\033[0m"

def fg(rgb):
    return "\033[38;2;%d;%d;%dm" % rgb

def mix(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))

def gradient(s, grad):
    n = max(1, len(s) - 1)
    return "".join(ch if ch == " " else fg(mix(grad[0], grad[1], i / n)) + ch
                   for i, ch in enumerate(s)) + RESET

def vlen(s):
    return len(re.sub(r"\033\[[0-9;]*m", "", s))

FONT = {
    "0": ("█▀█", "█ █", "█▄█"), "1": ("▀█ ", " █ ", "▄█▄"),
    "2": ("▀▀█", "█▀▀", "█▄▄"), "3": ("▀▀█", " ▀█", "▄▄█"),
    "4": ("█ █", "▀▀█", "  █"), "5": ("█▀▀", "▀▀█", "▄▄█"),
    "6": ("█▀▀", "█▀█", "█▄█"), "7": ("▀▀█", "  █", "  █"),
    "8": ("█▀█", "█▀█", "█▄█"), "9": ("█▀█", "▀▀█", "▄▄█"),
    "-": ("   ", "▀▀▀", "   "), " ": ("  ", "  ", "  "),
}

def big(text):
    rows = ["", "", ""]
    for ch in text:
        g = FONT.get(ch, FONT[" "])
        for i in range(3):
            rows[i] += "".join(c * 2 for c in g[i]) + " "
    return [r.rstrip() for r in rows]

def temp_grad(t):
    if t is None or t < 0:
        return (P["c4"], P["c6"])        # freezing: blue -> cyan
    if t < 15:
        return (P["c6"], P["c2"])        # cool: cyan -> green
    if t < 25:
        return (P["c3"], P["c2"])        # mild: yellow -> green
    return (P["c3"], P["c1"])            # warm: yellow -> red

# --------------------------------------------------------- weather art ----
# wego / wttr.in condition pictures (5 x 13), drawn in theme colours.
ART = {
 "sunny": ("c3", ["    \\   /    ","     .-.     ","  ― (   ) ―  ","     `-'     ","    /   \\    "]),
 "partly": ("fg", ["   \\  /      "," _ /\"\".-.    ","   \\_(   ).  ","   /(___(__) ","             "]),
 "cloudy": ("fg", ["             ","     .--.    ","  .-(    ).  "," (___.__)__) ","             "]),
 "overcast": ("dim", ["             ","     .--.    ","  .-(    ).  "," (___.__)__) ","             "]),
 "fog": ("dim", ["             "," _ - _ - _ - ","  _ - _ - _  "," _ - _ - _ - ","             "]),
 "rain": ("c4", ["     .-.     ","    (   ).   ","   (___(__)  ","    ‘ ‘ ‘ ‘  ","   ‘ ‘ ‘ ‘   "]),
 "heavyrain": ("c4", ["     .-.     ","    (   ).   ","   (___(__)  ","  ‚‘‚‘‚‘‚‘   ","  ‚’‚’‚’‚’   "]),
 "snow": ("fg", ["     .-.     ","    (   ).   ","   (___(__)  ","    *  *  *  ","   *  *  *   "]),
 "sleet": ("c6", ["     .-.     ","    (   ).   ","   (___(__)  ","    ‘ * ‘ *  ","   * ‘ * ‘   "]),
 "thunder": ("c3", ["     .-.     ","    (   ).   ","   (___(__)  ","   ϟ‘‘ϟ‘‘   ","   ‘ϟ‘‘ϟ‘   "]),
 "unknown": ("dim", ["    .-.      ","     __)     ","    (        ","     `-'     ","      •      "]),
}
def art(key):
    col, lines = ART.get(key, ART["unknown"])
    return [fg(P[col]) + ln + RESET for ln in lines]

WMO = {
 0:("Clear","sunny"),1:("Mainly clear","sunny"),2:("Partly cloudy","partly"),
 3:("Overcast","overcast"),45:("Fog","fog"),48:("Rime fog","fog"),
 51:("Light drizzle","rain"),53:("Drizzle","rain"),55:("Heavy drizzle","rain"),
 56:("Freezing drizzle","sleet"),57:("Freezing drizzle","sleet"),
 61:("Light rain","rain"),63:("Rain","rain"),65:("Heavy rain","heavyrain"),
 66:("Freezing rain","sleet"),67:("Freezing rain","sleet"),
 71:("Light snow","snow"),73:("Snow","snow"),75:("Heavy snow","snow"),
 77:("Snow grains","snow"),80:("Rain showers","rain"),81:("Rain showers","rain"),
 82:("Violent showers","heavyrain"),85:("Snow showers","snow"),86:("Snow showers","snow"),
 95:("Thunderstorm","thunder"),96:("Thunderstorm, hail","thunder"),99:("Thunderstorm, hail","thunder"),
}
# Nerd Font weather glyphs (the font the speed test's title icon needs too).
GLYPH = {"sunny": ("󰖙", "c3"), "partly": ("󰖕", "c3"), "cloudy": ("󰖐", "fg"),
         "overcast": ("󰖐", "dim"), "fog": ("󰖑", "dim"), "rain": ("󰖗", "c4"),
         "heavyrain": ("󰖖", "c4"), "snow": ("󰖘", "fg"), "sleet": ("󰙿", "c6"),
         "thunder": ("󰖓", "c3"), "unknown": ("󰖐", "dim")}
ARROWS = ["↓","↙","←","↖","↑","↗","→","↘"]
COMPASS = ["N","NE","E","SE","S","SW","W","NW"]

# ------------------------------------------------------------- data -------
IPGEO_CACHE = os.path.expanduser("~/.cache/weather-ipgeo.json")
IPGEO_TTL = 1800  # 30 min

def getj(u):
    req = urllib.request.Request(u, headers={"User-Agent": "wttrbar-shim"})
    with urllib.request.urlopen(req, timeout=12) as r:
        return json.load(r)

def _label(city, country):
    lbl = (city or "").strip()
    if country:
        lbl = (lbl + ", " + country).strip(", ")
    return lbl or "Current location"

def ip_geolocate():
    """Locate by public IP (cached IPGEO_TTL); None if unreachable."""
    try:
        cache = json.load(open(IPGEO_CACHE))
    except Exception:
        cache = {}
    now = time.time()
    if cache.get("ts") and now - cache["ts"] < IPGEO_TTL and cache.get("lat") is not None:
        return cache["lat"], cache["lon"], cache["label"]
    for url, kind in (("https://ipinfo.io/json", "ipinfo"),
                      ("http://ip-api.com/json/?fields=status,city,country,lat,lon", "ipapi")):
        try:
            j = getj(url)
            if kind == "ipinfo" and j.get("loc"):
                lat, lon = (float(x) for x in j["loc"].split(",", 1))
                label = _label(j.get("city"), j.get("country"))
            elif kind == "ipapi" and j.get("status") == "success" and j.get("lat") is not None:
                lat, lon, label = j["lat"], j["lon"], _label(j.get("city"), j.get("country"))
            else:
                continue
            try:
                json.dump({"lat": lat, "lon": lon, "label": label, "ts": now}, open(IPGEO_CACHE, "w"))
            except Exception:
                pass
            return lat, lon, label
        except Exception:
            continue
    if cache.get("lat") is not None:
        return cache["lat"], cache["lon"], cache["label"]
    return None

def resolve():
    loc = os.environ.get("WEATHER_LOCATION")
    if not loc:
        try:
            loc = open(os.path.expanduser("~/.config/weather/location")).read().strip()
        except Exception:
            loc = ""
    if not loc:
        ip = ip_geolocate()
        if ip:
            return ip
        loc = "Stockholm"
    m = re.match(r"^\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*$", loc)
    if m:
        return float(m.group(1)), float(m.group(2)), loc
    r = getj("https://geocoding-api.open-meteo.com/v1/search?name="
             + urllib.parse.quote(loc) + "&count=1&language=en&format=json")
    hit = (r.get("results") or [None])[0]
    if not hit:
        raise ValueError("unknown location: %r" % loc)
    label = hit["name"] + ((", " + hit["country_code"]) if hit.get("country_code") else "")
    return hit["latitude"], hit["longitude"], label

class Fetch:
    def __init__(self):
        self.state, self.data, self.label, self.error, self.when = "loading", None, "", None, None

    def run(self):
        try:
            lat, lon, self.label = resolve()
            self.data = getj(
                "https://api.open-meteo.com/v1/forecast?latitude=%s&longitude=%s"
                "&current=temperature_2m,apparent_temperature,weather_code,"
                "wind_speed_10m,wind_direction_10m,precipitation,relative_humidity_2m"
                "&daily=weather_code,temperature_2m_max,temperature_2m_min,"
                "precipitation_probability_max"
                "&forecast_days=4&wind_speed_unit=kmh&timezone=auto" % (lat, lon))
            self.when = time.strftime("%H:%M")
            self.state = "done"
        except Exception as e:
            self.error, self.state = str(e) or e.__class__.__name__, "error"

# ----------------------------------------------------------- drawing ------
SPIN = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"

def card(title, value, unit, sub, color, w):
    d = fg(P["dim"])
    head = "╭─ " + title + " " + "─" * max(0, w - len(title) - 5) + "╮"
    v = BOLD + fg(color) + value + RESET + " " + d + unit + RESET
    sub = sub[: w - 4]
    line1 = d + "│ " + RESET + v + " " * max(0, w - 4 - vlen(v)) + d + " │" + RESET
    line2 = d + "│ " + sub + " " * max(0, w - 4 - len(sub)) + " │" + RESET
    return [d + head + RESET, line1, line2, d + "╰" + "─" * (w - 2) + "╯" + RESET]

def day_card(title, key, pic, hi, lo, sub, w):
    """Forecast card: title in the border, the condition picture, hi/lo, text."""
    d, inner = fg(P["dim"]), w - 4
    def row(s):
        pad = max(0, inner - vlen(s))
        return d + "│ " + RESET + " " * (pad // 2) + s + " " * (pad - pad // 2) + d + " │" + RESET
    head = d + "╭─ " + title + " " + "─" * max(0, w - len(title) - 5) + "╮" + RESET
    body = [row(p) for p in pic] if pic else []
    gl, gc = GLYPH.get(key, GLYPH["unknown"])
    temps = fg(P[gc]) + gl + "  " + RESET + BOLD + fg(temp_grad(hi)[1]) + "%d°" % hi + RESET + d + " / " + RESET + fg(P["fg"]) + "%d°" % lo + RESET
    return [head] + body + [row(temps), row(d + sub[:inner] + RESET), d + "╰" + "─" * (w - 2) + "╯" + RESET]

def frame_out(lines):
    cols, rows = shutil.get_terminal_size((80, 28))
    top = max(0, (rows - len(lines)) // 2)
    sys.stdout.write("\033[H" + "\n" * top + "\n".join(s + "\033[K" for s in lines) + "\033[J")
    sys.stdout.flush()

def layout():
    cols, rows = shutil.get_terminal_size((80, 28))
    W = max(48, min(cols - 2, 76))
    return W, " " * max(0, (cols - W) // 2), rows

def render(f, frame):
    W, pad, rows = layout()
    out = []
    def line(s=""):
        out.append(pad + s)
    def center(s):
        line(" " * max(0, (W - vlen(s)) // 2) + s)
    acc, dim, txt = fg(P["accent"]), fg(P["dim"]), fg(P["fg"])

    title = BOLD + acc + "󰖐  WEATHER" + RESET
    where = f.label[: max(0, W - 16)]
    line()
    line(" " + title + " " * max(1, W - 2 - vlen(title) - len(where)) + dim + where + RESET)
    line(dim + "─" * W + RESET)

    if f.state != "done":
        line()
        if f.state == "error":
            center(fg(P["c1"]) + "✗ Weather unavailable" + RESET)
            center(dim + f.error[: W - 4] + RESET)
            line()
            center(txt + "Set a city with WEATHER_LOCATION or ~/.config/weather/location." + RESET)
            line()
            center(dim + "r retry  ·  q close" + RESET)
        else:
            center(acc + SPIN[frame % len(SPIN)] + RESET + " " + txt + "Fetching weather…" + RESET)
            center(dim + "q cancel" + RESET)
        frame_out(out)
        return

    d = f.data
    cur, dy = d["current"], d["daily"]
    t = cur.get("temperature_2m")
    desc, key = WMO.get(int(cur.get("weather_code", -1)), ("Unknown", "unknown"))
    grad = temp_grad(t)

    # Hero: condition picture beside the temperature in big block digits.
    line()
    center(BOLD + fg(grad[0]) + desc.upper() + RESET)
    pic = art(key)
    digits = big("%d" % round(t) if t is not None else "--")
    dw = max(len(r) for r in digits)
    hero = []
    for i in range(5):
        g = ""
        if 1 <= i <= 3:
            r = digits[i - 1]
            g = gradient(r.ljust(dw), grad) + (("  " + dim + "°C" + RESET) if i == 3 else "    ")
        else:
            g = " " * (dw + 4)
        hero.append(pic[i] + "    " + g)
    for h in hero:
        center(h)
    line()

    # Detail cards, as in the speed test.
    cw = (W - 4) // 3
    wd = cur.get("wind_direction_10m", 0) or 0
    ix = int((wd % 360) / 45 + 0.5) % 8
    pp = (dy.get("precipitation_probability_max") or [None])[0]
    cards = zip(
        card("FEELS LIKE", "%d" % round(cur.get("apparent_temperature", 0)), "°C",
             "humidity %d%%" % round(cur.get("relative_humidity_2m", 0)), temp_grad(cur.get("apparent_temperature"))[0], cw),
        card("WIND", "%d" % round(cur.get("wind_speed_10m", 0)), "km/h",
             "%s from %s" % (ARROWS[ix], COMPASS[ix]), P["c6"], cw),
        card("PRECIP", "%.1f" % (cur.get("precipitation", 0.0) or 0.0), "mm",
             ("%d%% chance today" % pp) if pp is not None else "right now", P["c4"], cw))
    for a, b, c in cards:
        line(" " + a + " " + b + " " + c)
    line()

    # Forecast: one card per day; the pictures only when there's room.
    # Widths share out the same span as the detail cards above.
    n = len(dy["time"])
    span = 3 * cw + 2 - (n - 1)
    widths = [span // n + (1 if i < span % n else 0) for i in range(n)]
    show_pic = min(widths) - 4 >= 13 and rows >= 29
    cols = []
    for i, day in enumerate(dy["time"]):
        ddesc, dkey = WMO.get(int(dy["weather_code"][i]), ("Unknown", "unknown"))
        name = "TODAY" if i == 0 else datetime.strptime(day, "%Y-%m-%d").strftime("%a").upper()
        cols.append(day_card(name, dkey, art(dkey) if show_pic else None,
                             round(dy["temperature_2m_max"][i]), round(dy["temperature_2m_min"][i]),
                             ddesc, widths[i]))
    for r in range(len(cols[0])):
        line(" " + " ".join(c[r] for c in cols))
    line()

    center(fg(P["c2"]) + BOLD + "✓ Updated " + f.when + RESET + dim + "  ·  open-meteo.com" + RESET)
    center(dim + "r refresh  ·  q close" + RESET)
    frame_out(out)

def wait_key(fd, timeout=None):
    r, _, _ = select.select([fd], [], [], timeout)
    return os.read(fd, 16)[:1].lower() if r else b""

def main():
    if not sys.stdin.isatty():
        print("weather-float.sh --show needs a terminal", file=sys.stderr)
        return 1
    fd = sys.stdin.fileno()
    old = termios.tcgetattr(fd)
    sys.stdout.write("\033[?1049h\033[?25l\033[2J")
    try:
        tty.setcbreak(fd)
        while True:
            f = Fetch()
            threading.Thread(target=f.run, daemon=True).start()
            frame = 0
            while True:
                render(f, frame)
                frame += 1
                # Poll fast while loading (spinner), slowly after (re-layout on resize).
                k = wait_key(fd, 0.1 if f.state == "loading" else 0.5)
                if not k:
                    continue
                if k == b"r" and f.state != "loading":
                    break
                if k != b"r":
                    return 0   # q, Esc - or any other key - closes, as before
    except KeyboardInterrupt:
        return 130
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old)
        sys.stdout.write("\033[?25h\033[?1049l")
        sys.stdout.flush()

sys.exit(main())
PYEOF
  exec python3 -I -c "$WEATHER_PY"
fi

# Toggle: if a WeatherFloat window is open, close it; otherwise open one.
if swaymsg -t get_tree 2>/dev/null | grep -q '"WeatherFloat"'; then
  swaymsg '[app_id="WeatherFloat"] kill' >/dev/null 2>&1
else
  kitty --class WeatherFloat -o background_opacity=1 -e "$0" --show >/dev/null 2>&1 &
  disown 2>/dev/null || true
fi
EOF
chmod +x "$BIN/weather-float.sh"

cat > "$BIN/arrange-displays.sh" <<'EOF'
#!/usr/bin/env bash
# Lay out every ACTIVE output left-to-right at its best mode, so multiple
# monitors EXTEND instead of mirroring. When a monitor is toggled (wdisplays,
# swaymsg, hotplug) sway drops it back to position (0,0), overlapping the others
# = a mirror, sometimes in a junk fallback mode - this fixes both. Bound to
# Mod+Shift+o and the app menu's "Arrange Displays"; run it after enabling or
# disabling a monitor. Disabled outputs are left off (this only arranges the
# ones that are on).
set -u
if ! command -v jq >/dev/null 2>&1; then
  command -v notify-send >/dev/null && notify-send "Displays" "jq is required for arrange-displays"
  exit 1
fi

x=0
# name  bestWidth  bestHeight  bestRefreshHz  for each active output, widest first
while read -r name w h r; do
  # try the best mode + position; fall back to position-only if the mode string
  # is rejected (keeps the current mode but still de-mirrors)
  swaymsg output "$name" mode "${w}x${h}@${r}Hz" position "$x" 0 >/dev/null 2>&1 \
    || swaymsg output "$name" position "$x" 0 >/dev/null 2>&1
  # Positions are LOGICAL coordinates: advance by the output's laid-out width
  # (sway's rect - already divided by .scale, swapped for 90/270 rotation, and
  # from whichever mode actually applied), not the raw mode pixels.
  lw="$(swaymsg -t get_outputs | jq -r --arg n "$name" '.[] | select(.name == $n) | .rect.width')"
  case "$lw" in ''|null|0|*[!0-9]*) lw="$w" ;; esac
  case "$lw" in ''|*[!0-9]*) lw=0 ;; esac
  x=$((x + lw))
done < <(swaymsg -t get_outputs | jq -r '
  .[] | select(.active)
  | ((.modes | max_by([.width * .height, .refresh])) // .current_mode) as $m
  | "\(.name) \($m.width) \($m.height) \(($m.refresh / 1000))"')

n="$(swaymsg -t get_outputs | jq '[.[] | select(.active)] | length')"
command -v notify-send >/dev/null && notify-send "Displays" "Arranged $n active output(s) left-to-right"
EOF
chmod +x "$BIN/arrange-displays.sh"

cat > "$BIN/screenshot.sh" <<'RICE_EOF'
#!/usr/bin/env bash
# Region screenshot for the Sway rice. flameshot is X11-oriented and does NOT
# capture on sway/wlroots (its portal path hangs), so this uses the Wayland
# tools: slurp selects a region, grim captures it. If satty (a flameshot-style
# annotation editor, github.com/gabm/Satty) is installed, the shot is piped to
# it for arrows/text/blur + save/copy; satty's config.toml sets the save dir
# (~/Pictures/Screenshots), wl-copy as the copy command, and Enter = copy. If
# satty is missing, the shot is saved to ~/Pictures/Screenshots and copied to
# the clipboard directly. Pass `full` to capture the whole output.
set -u
# sway's exec PATH is bare (/usr/local/bin:/usr/bin) and omits ~/.local/bin,
# so a satty installed there (rather than system-wide) would be invisible and
# screenshot.sh would silently fall back to a plain save. Search both.
export PATH="$HOME/.local/bin:/usr/local/bin:$PATH"

# The App Menu's "Screenshot Tool" item (screenshot-tool.sh) stores the chosen
# default in ~/.config/sway/screenshot-tool. "greenshot" hands the Print key
# to the full Wayland Greenshot (github.com/ms4ndst/greenshot_for_linux - its
# own region picker with magnifier, its own annotation editor, tray and
# save/copy/destination handling; `greenshot capture ...` starts the single
# instance on demand). Any other value (or no file yet) keeps this script's
# built-in grim+slurp pipeline below.
if grep -qx greenshot "$HOME/.config/sway/screenshot-tool" 2>/dev/null \
  && command -v greenshot >/dev/null 2>&1; then
  if [ "${1:-region}" = "full" ]; then
    exec greenshot capture fullscreen
  else
    exec greenshot capture region
  fi
fi

DIR="$HOME/Pictures/Screenshots"
mkdir -p "$DIR"

if [ "${1:-region}" = "full" ]; then
  GEO=""
else
  GEO="$(slurp 2>/dev/null)" || exit 0   # Escape/cancel -> exit quietly
  [ -n "$GEO" ] || exit 0
fi

if command -v satty >/dev/null 2>&1; then
  # satty reads its save path (output-filename), copy command (wl-copy) and
  # key actions from ~/.config/satty/config.toml, so just pipe the capture in.
  # grim's ppm output is lossless and fast over the pipe (satty's own docs).
  if [ -n "$GEO" ]; then grim -g "$GEO" -t ppm - | satty --filename -; else grim -t ppm - | satty --filename -; fi
else
  OUT="$DIR/shot-$(date +%Y%m%d-%H%M%S).png"
  if [ -n "$GEO" ]; then grim -g "$GEO" "$OUT" || exit 1; else grim "$OUT" || exit 1; fi
  wl-copy --type image/png < "$OUT" 2>/dev/null || true
  command -v notify-send >/dev/null && notify-send "Screenshot" "Saved to $OUT and copied to clipboard"
fi
RICE_EOF
chmod +x "$BIN/screenshot.sh"
cat > "$BIN/screenshot-tool.sh" <<'RICE_EOF'
#!/usr/bin/env bash
# App Menu settings item: pick the default screenshot tool behind the Print
# key. The choice is written to ~/.config/sway/screenshot-tool and read by
# screenshot.sh at Print-key time, so the very next screenshot uses it - no
# sway reload needed. Offers:
#   greenshot - the full Wayland Greenshot
#               (github.com/ms4ndst/greenshot_for_linux): region picker with
#               magnifier, the classic Greenshot annotation editor, tray and
#               save/copy/OCR/printer/upload destinations. Not packaged by
#               any distro - built from source by the repo's post-install
#               scripts (needs the .NET 10 SDK) - so it's only listed when
#               actually installed.
#   classic   - this rice's built-in pipeline: slurp region select, grim
#               capture, satty annotation when installed (else a plain save
#               + wl-clipboard). Always available and always the fallback.
set -u
# sway's exec PATH is bare (/usr/local/bin:/usr/bin) and omits ~/.local/bin,
# where greenshot's packaging/install.sh links the `greenshot` command.
export PATH="$HOME/.local/bin:/usr/local/bin:$PATH"
STATE="$HOME/.config/sway/screenshot-tool"
mkdir -p "$(dirname "$STATE")"

LABELS=(); TOOLS=()
if command -v greenshot >/dev/null 2>&1; then
  LABELS+=("Greenshot  (region picker, full editor, tray)")
  TOOLS+=(greenshot)
fi
LABELS+=("Built-in  (slurp + grim + satty)")
TOOLS+=(classic)

# Pre-select the row that matches the current choice (rofi -selected-row).
SEL=0
CUR="$(cat "$STATE" 2>/dev/null)"
for i in "${!TOOLS[@]}"; do
  [ "${TOOLS[$i]}" = "$CUR" ] && SEL=$i
done

CHOSEN="$(printf '%s\n' "${LABELS[@]}" | rofi -dmenu -i -p "Screenshot Tool" -selected-row "$SEL" -theme ~/.config/rofi/current.rasi)"
[ -z "$CHOSEN" ] && exit 0

for i in "${!LABELS[@]}"; do
  if [ "${LABELS[$i]}" = "$CHOSEN" ]; then
    echo "${TOOLS[$i]}" > "$STATE"
    command -v notify-send >/dev/null && notify-send "Screenshot Tool" "Default set to: $CHOSEN"
    exit 0
  fi
done
RICE_EOF
chmod +x "$BIN/screenshot-tool.sh"
cat > "$BIN/set-boot-splash-text.sh" <<'RICE_EOF'
#!/usr/bin/env bash
# Set the boot splash (Plymouth) - what you see while the machine boots and at
# the LUKS decrypt prompt. Two choices, both using the same layout: a large
# pixel-art wordmark with a Catppuccin Mocha rainbow gradient in the middle of
# the screen, and the lock icon + password box directly beneath it.
#
#   1) Original splash - the wordmark is the distro name (e.g. "FEDORA")
#   2) Custom text     - the wordmark is whatever you type
#
# The theme ("rice-splash") is an Omarchy-style Plymouth *script* theme
# (github.com/basecamp/omarchy, MIT - its bullet/entry/lock/progress assets and
# .script logic are reused, recolored to Mocha). The wordmark is rendered fresh
# each time: JetBrains Mono ExtraBold at a small size, alpha-thresholded to kill
# anti-aliasing, upscaled nearest-neighbor for hard pixel edges, then filled
# with a mauve -> pink -> red -> peach -> yellow -> green -> teal -> sky ->
# blue -> lavender gradient.
#
# Needs root: Plymouth themes live under /usr/share and the splash is baked
# into the initramfs (dracut), so this calls sudo - run it from a terminal. The
# super+alt+space app menu launches it in kitty for exactly that reason.
#
# Usage:
#   set-boot-splash-text.sh               # interactive menu (1 original / 2 custom)
#   set-boot-splash-text.sh --default     # original splash (distro name)
#   set-boot-splash-text.sh "My Laptop"   # custom text
set -euo pipefail

THEMES=/usr/share/plymouth/themes
RICE="rice-splash"
RICE_DIR="$THEMES/$RICE"
CONF=/etc/plymouth/plymouthd.conf
STATE="$HOME/.config/rice/boot-splash-text"   # last text we rendered (for display)
MAX_W=1400                                    # cap the wordmark width (px)

note()  { printf '\033[1;35m[boot-splash]\033[0m %s\n' "$*"; }
warn()  { printf '\033[1;33m[boot-splash]\033[0m %s\n' "$*" >&2; }
die()   { printf '\033[1;31m[boot-splash]\033[0m %s\n' "$*" >&2; exit 1; }

# ImageMagick 7 is `magick`; 6 is `convert` (+ `identify`).
if command -v magick >/dev/null 2>&1; then IM=(magick); ID=(magick identify)
elif command -v convert >/dev/null 2>&1; then IM=(convert); ID=(identify)
else die "ImageMagick not found (need 'magick' or 'convert'). Install it and retry."; fi

command -v plymouth-set-default-theme >/dev/null 2>&1 \
  || die "plymouth-set-default-theme not found - is Plymouth installed?"

# "Fedora Linux" -> "FEDORA", "OpenMandriva Lx" -> "OPENMANDRIVA".
distro_word() {
  ( . /etc/os-release 2>/dev/null; n="${NAME:-Linux}"; n="${n%% *}"; printf '%s' "${n^^}" )
}

# JetBrains Mono ExtraBold (plain or Nerd), else any bold monospace.
FONT=""
for f in 'JetBrains Mono:style=ExtraBold' 'JetBrainsMono Nerd Font:style=ExtraBold' \
         'JetBrains Mono:style=Bold' 'monospace:style=Bold'; do
  c="$(fc-match -f '%{file}' "$f" 2>/dev/null || true)"
  if [ -n "$c" ] && [ -f "$c" ]; then FONT="$c"; break; fi
done

# Render <text> as the pixel-art gradient wordmark at <out>.
render_wordmark() {
  local text="$1" out="$2" t w h scale fontargs=()
  [ -n "$FONT" ] && fontargs=(-font "$FONT")
  t="$(mktemp -d)"
  "${IM[@]}" -background none "${fontargs[@]}" -fill white -pointsize 28 \
    label:"$text" -trim +repage -channel A -threshold 50% +channel "$t/small.png" \
    2>/dev/null || { rm -rf "$t"; die "ImageMagick failed to render the wordmark."; }
  w="$("${ID[@]}" -format '%w' "$t/small.png")"
  # 8x pixel scale like the original, smaller for long text so it fits.
  scale=$(( MAX_W / (w > 0 ? w : 1) )); [ "$scale" -gt 8 ] && scale=8; [ "$scale" -lt 2 ] && scale=2
  "${IM[@]}" "$t/small.png" -filter point -resize "$((scale * 100))%" +repage "$t/mask.png"
  read -r w h < <("${ID[@]}" -format '%w %h\n' "$t/mask.png")
  "${IM[@]}" xc:'#cba6f7' xc:'#f5c2e7' xc:'#f38ba8' xc:'#fab387' xc:'#f9e2af' \
    xc:'#a6e3a1' xc:'#94e2d5' xc:'#89dceb' xc:'#89b4fa' xc:'#b4befe' +append \
    -filter triangle -resize "${w}x${h}!" "$t/grad.png"
  "${IM[@]}" "$t/grad.png" "$t/mask.png" -compose CopyOpacity -composite +repage "$out"
  rm -rf "$t"
  [ -s "$out" ] || die "Rendered wordmark is empty."
}

# Write the full theme (always - also replaces the older two-step rice-splash).
write_theme() {   # <logo.png>
  local logo="$1" tmp
  tmp="$(mktemp -d)"
  cat > "$tmp/$RICE.plymouth" <<PLYEOF
[Plymouth Theme]
Name=$RICE
Description=Rice boot splash - pixel-art gradient wordmark with the password entry beneath it
ModuleName=script

[script]
ImageDir=$RICE_DIR
ScriptFile=$RICE_DIR/$RICE.script
ConsoleLogBackgroundColor=0x1e1e2e
MonospaceFont=Noto Sans 11
Font=Noto Sans 11
PLYEOF
  cat > "$tmp/$RICE.script" <<'SCRIPTEOF'
# Rice boot splash - Omarchy-style Plymouth script (MIT, github.com/basecamp/omarchy)

Window.SetBackgroundTopColor(0.118, 0.118, 0.180);
Window.SetBackgroundBottomColor(0.118, 0.118, 0.180);

logo.image = Image("logo.png");
logo.sprite = Sprite(logo.image);
logo.sprite.SetX(Window.GetWidth() / 2 - logo.image.GetWidth() / 2);
logo.sprite.SetY(Window.GetHeight() / 2 - logo.image.GetHeight() / 2);
logo.sprite.SetOpacity(1);

# Use these to adjust the progress bar timing
global.fake_progress_limit = 0.7;  # Target percentage for fake progress (0.0 to 1.0)
global.fake_progress_duration = 15.0;  # Duration in seconds to reach limit

# Progress bar animation variables
global.animation_frame = 0;
global.fake_progress = 0.0;
global.real_progress = 0.0;
global.fake_progress_active = 0;
global.fake_progress_start_time = 0.0;  # Track when fake progress started
global.password_shown = 0;  # Track if password dialog has been shown
global.max_progress = 0.0;  # Track the maximum progress reached to prevent backwards movement

fun refresh_callback() {
  global.animation_frame++;

  # Animate fake progress to limit over time with easing
  if (global.fake_progress_active == 1) {
    # Calculate elapsed time since start
    elapsed_time = global.animation_frame / 50.0;  # Convert frames to seconds (50 FPS)

    # Calculate linear progress ratio (0 to 1) based on time
    time_ratio = elapsed_time / global.fake_progress_duration;
    if (time_ratio > 1.0) time_ratio = 1.0;

    # Apply easing curve: ease-out quadratic
    # Formula: 1 - (1 - x)^2
    eased_ratio = 1 - ((1 - time_ratio) * (1 - time_ratio));

    # Calculate fake progress based on eased ratio
    global.fake_progress = eased_ratio * global.fake_progress_limit;

    # Update progress bar with fake progress
    update_progress_bar(global.fake_progress);
  }
}

Plymouth.SetRefreshFunction(refresh_callback);

#----------------------------------------- Helper Functions --------------------------------

fun update_progress_bar(progress) {
  # Only update if progress is moving forward
  if (progress > global.max_progress) {
    global.max_progress = progress;

    width = Math.Int(progress_bar.original_image.GetWidth() * progress);
    if (width < 1) width = 1;  # Ensure minimum width of 1 pixel

    progress_bar.image = progress_bar.original_image.Scale(width, progress_bar.original_image.GetHeight());
    progress_bar.sprite.SetImage(progress_bar.image);
  }
}

fun show_progress_bar() {
  progress_box.sprite.SetOpacity(1);
  progress_bar.sprite.SetOpacity(1);
}

fun hide_progress_bar() {
  progress_box.sprite.SetOpacity(0);
  progress_bar.sprite.SetOpacity(0);
}

fun show_password_dialog() {
  lock.sprite.SetOpacity(1);
  entry.sprite.SetOpacity(1);
}

fun hide_password_dialog() {
  lock.sprite.SetOpacity(0);
  entry.sprite.SetOpacity(0);

  for (index = 0; bullet.sprites[index]; index++) {
    bullet.sprites[index].SetOpacity(0);
  }
}

fun start_fake_progress() {
  global.fake_progress_active = 1;

  # Reset fake progress
  global.animation_frame = 0;
  global.max_progress = 0.0;
  global.fake_progress = 0.0;
  global.fake_progress_start_time = 0.0;
}

fun stop_fake_progress() {
  global.fake_progress_active = 0;
}

#----------------------------------------- Dialogue --------------------------------

lock.image = Image("lock.png");
entry.image = Image("entry.png");
bullet.image = Image("bullet.png");

entry.sprite = Sprite(entry.image);
entry.x = Window.GetWidth() / 2 - entry.image.GetWidth() / 2;
entry.y = logo.sprite.GetY() + logo.image.GetHeight() + 40;
entry.sprite.SetPosition(entry.x, entry.y, 10001);
entry.sprite.SetOpacity(0);

# Scale lock to be slightly shorter than entry field height
# Original lock is 84x96, entry height determines scale
lock_height = entry.image.GetHeight() * 0.8;
lock_scale = lock_height / 96;
lock_width = 84 * lock_scale;

scaled_lock = lock.image.Scale(lock_width, lock_height);
lock.sprite = Sprite(scaled_lock);
lock.x = entry.x - lock_width - 15;
lock.y = entry.y + entry.image.GetHeight() / 2 - lock_height / 2;
lock.sprite.SetPosition(lock.x, lock.y, 10001);
lock.sprite.SetOpacity(0);

# Bullet array
bullet.sprites = [];

fun display_normal_callback() {
  hide_password_dialog();

  # Get current mode
  mode = Plymouth.GetMode();

  # Only show progress bar for boot and resume modes
  if ((mode == "boot" || mode == "resume") && global.password_shown == 1) {
    show_progress_bar();
    start_fake_progress();
  }
}

fun display_password_callback(prompt, bullets) {
  global.password_shown = 1;  # Mark that password dialog has been shown

  # Stop fake progress when password dialog appears
  stop_fake_progress();
  hide_progress_bar();
  show_password_dialog();

  # Clear all bullets first
  for (index = 0; bullet.sprites[index]; index++) {
    bullet.sprites[index].SetOpacity(0);
  }

  # Create and show bullets for current password (max 21)
  max_bullets = 21;
  bullets_to_show = bullets;
  if (bullets_to_show > max_bullets) {
    bullets_to_show = max_bullets;
  }

  for (index = 0; index < bullets_to_show; index++) {
    if (!bullet.sprites[index]) {
      # Scale bullet image to 7x7 pixels
      scaled_bullet = bullet.image.Scale(7, 7);
      bullet.sprites[index] = Sprite(scaled_bullet);
      bullet.x = entry.x + 20 + index * (7 + 5);
      bullet.y = entry.y + entry.image.GetHeight() / 2 - 3.5;
      bullet.sprites[index].SetPosition(bullet.x, bullet.y, 10002);
    }

    bullet.sprites[index].SetOpacity(1);
  }
}

Plymouth.SetDisplayNormalFunction(display_normal_callback);
Plymouth.SetDisplayPasswordFunction(display_password_callback);

#----------------------------------------- Progress Bar --------------------------------

progress_box.image = Image("progress_box.png");
progress_box.sprite = Sprite(progress_box.image);

progress_box.x = Window.GetWidth() / 2 - progress_box.image.GetWidth() / 2;
progress_box.y = entry.y + entry.image.GetHeight() / 2 - progress_box.image.GetHeight() / 2;
progress_box.sprite.SetPosition(progress_box.x, progress_box.y, 0);
progress_box.sprite.SetOpacity(0);

progress_bar.original_image = Image("progress_bar.png");
progress_bar.sprite = Sprite();
progress_bar.image = progress_bar.original_image.Scale(1, progress_bar.original_image.GetHeight());

progress_bar.x = Window.GetWidth() / 2 - progress_bar.original_image.GetWidth() / 2;
progress_bar.y = progress_box.y + (progress_box.image.GetHeight() - progress_bar.original_image.GetHeight()) / 2;
progress_bar.sprite.SetPosition(progress_bar.x, progress_bar.y, 1);
progress_bar.sprite.SetOpacity(0);

fun progress_callback(duration, progress) {
  # Track when fake progress starts
  # Needed because duration and progress freeze during drive decryption
  if (global.fake_progress_start_time == 0.0) {
    global.fake_progress_start_time = duration;
  }

  global.real_progress = progress;

  # Use real progress once its unfrozen and exceeds fake progress
  if (duration > global.fake_progress_start_time && progress > global.fake_progress) {
    stop_fake_progress();
    update_progress_bar(progress);
  }
}

Plymouth.SetBootProgressFunction(progress_callback);

#----------------------------------------- Message --------------------------------

message_sprite = Sprite();
message_sprite.SetPosition(10, 10, 10000);

fun display_message_callback(text) {
  message = Image.Text(text, 1, 1, 1);
  message_sprite.SetImage(message);
  message_sprite.SetOpacity(1);
}

fun hide_message_callback(text) {
  message_sprite.SetOpacity(0);
}

Plymouth.SetDisplayMessageFunction(display_message_callback);
Plymouth.SetHideMessageFunction(hide_message_callback);
SCRIPTEOF
  base64 -d > "$tmp/bullet.png" <<'B64EOF'
iVBORw0KGgoAAAANSUhEUgAAAA4AAAAOBAMAAADtZjDiAAAAIGNIUk0AAHomAACAhAAA+gAAAIDo
AAB1MAAA6mAAADqYAAAXcJy6UTwAAAAkUExURc3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W
9M3W9P///1tQ9skAAAAKdFJOUwAaiNX5WvL+1Pi2UgdyAAAAAWJLR0QLH9fEwAAAAAd0SU1FB+oJ
BAwZKrDY/sgAAAAldEVYdGRhdGU6Y3JlYXRlADIwMjYtMDktMDRUMTI6MjM6NTQrMDA6MDCGuJGg
AAAAJXRFWHRkYXRlOm1vZGlmeQAyMDI2LTA5LTA0VDEyOjIzOjU0KzAwOjAw9+UpHAAAACh0RVh0
ZGF0ZTp0aW1lc3RhbXAAMjAyNi0wOS0wNFQxMjoyNTo0MiswMDowMAKUTSAAAABDSURBVAjXY2Bg
VHYxEmBgYAhbtWpVKgMDa9WqVauWBzCIrQKBRAYtML2IoQtMr2DwAtMrofQSuDhMHUwfzByYuVB7
AECVLwrIOLMnAAAAAElFTkSuQmCC
B64EOF
  base64 -d > "$tmp/entry.png" <<'B64EOF'
iVBORw0KGgoAAAANSUhEUgAAAR4AAAAwBAMAAAA1NggXAAAAIGNIUk0AAHomAACAhAAA+gAAAIDo
AAB1MAAA6mAAADqYAAAXcJy6UTwAAAAPUExURc3W9M3W9M3W9M3W9P///zoVMFEAAAADdFJOUyiV
Db6v0WQAAAABYktHRASPaNlRAAAAB3RJTUUH6gkEDBkqsNj+yAAAACV0RVh0ZGF0ZTpjcmVhdGUA
MjAyNi0wOS0wNFQxMjoyMzo1NCswMDowMIa4kaAAAAAldEVYdGRhdGU6bW9kaWZ5ADIwMjYtMDkt
MDRUMTI6MjM6NTQrMDA6MDD35SkcAAAAKHRFWHRkYXRlOnRpbWVzdGFtcAAyMDI2LTA5LTA0VDEy
OjI1OjQyKzAwOjAwApRNIAAAAFxJREFUWMPt2UEVgDAMRMHgAIgCcNBX/956pgJIDrMK5u31x3F1
2hk5O21EVl/y2Yi83z57eHh4eHh4eHh4eHh4eHgajIeHh4eHh4fnD091Ith7QXVC2XpKs960AMBz
eeQ4rySWAAAAAElFTkSuQmCC
B64EOF
  base64 -d > "$tmp/lock.png" <<'B64EOF'
iVBORw0KGgoAAAANSUhEUgAAAFQAAABgCAMAAAC0XqVIAAAAIGNIUk0AAHomAACAhAAA+gAAAIDo
AAB1MAAA6mAAADqYAAAXcJy6UTwAAAFNUExURc3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W
9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W
9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W
9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W
9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W
9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W
9M3W9M3W9M3W9M3W9M3W9P///wWUAcQAAABtdFJOUwACLlqAnq+7C12s7Sic9CGo/gZ798pF71f6
RyPyB82FrnlVRMRRteFMMbIRq50DFPtr3A3AQgj4t0FAb+IBlZm5YcU70SrgIF6m1PAKg93z8QTP
aN46lgzqNvw5okgeECRWZstuQ7ifKclNsBIPqNYOAAAAAWJLR0RuIg9RFwAAAAlwSFlzAAALEwAA
CxMBAJqcGAAAAAd0SU1FB+oJBAwZKrDY/sgAAAAldEVYdGRhdGU6Y3JlYXRlADIwMjYtMDktMDRU
MTI6MjM6NTQrMDA6MDCGuJGgAAAAJXRFWHRkYXRlOm1vZGlmeQAyMDI2LTA5LTA0VDEyOjIzOjU0
KzAwOjAw9+UpHAAAACh0RVh0ZGF0ZTp0aW1lc3RhbXAAMjAyNi0wOS0wNFQxMjoyNTo0MiswMDow
MAKUTSAAAAKeSURBVFjD7dhXV/JAEIDhVVQsWAARUVTsYkEFbETsKBi7Yu8FFJj/f+sRlUyAZBeY
m88vc8ub5+QEzK7LGH+qqk01tXVmc11tjam6SuAC7tQ3NDYBmqbGhvoKSUtzCxRMS7OlArK1zQpF
x9rWWiZps7eD5rTbbWXdpgN0x1HGzXY4gTPOjlLNThfPBHB1lmaarHwTwGoqxewSuM/svXaJm91u
MRPA3S1q9vSKmgC9PYJoX+EX7ekfGBwc6PcU/iT6xExL/gMdGs790G3DQ/mPVexPdkR91eiY+uOx
UfXnIyKmV33N+ER+MDGuLrwC6KTqiilfYeGbUiWTfHN6Bl/g8RVrfB7czExz0Vnc+wPFo4AfV7Nc
NIjzOa1qDldBnjm/gOpF7W4RZQvzHHQJ30JIuwvhbomDSqhdDmt34WUUShx0BbWreuEqClc46Bpq
1/XCdRSucdAN1G7qhZso3OCgW6iN6IURFG5x0G3U7uiFOyjcNlAD/YfRQDS265RlGe+h3LLO4E2M
VZZl524sql4n9vZlIBh5f08xvQcU5Ncc5Nbr0CGVCXD4s1pYjuhMgKPsNuj4hNIEODlmjJ3SmgCn
jIXPqNGzMItTmwBxZqdH7SxGj8aYmR41qzdkNBM00L+Fus7jFxfxc7H/gwXRy6vvt+TVJR16ffP7
Pr+5JkNvlZXnlgy9U9A7MvReQe/J0AcFfTBQAzXQ/wd9VNBHMvRJQZ/IULOCiuySBNeo6K8ZFakF
Uddz9uAn/Cy0nAqv+y+vb2+vL2Lt39uhGGgpaIIeTbAkPZpUHZgSjcTe6dF3xj6ozQ/GWIoaTX29
e9K0Zjr7jsz4Cajc+DM/51aEqj93QpYhewLpDDrtSjkIRHCk8s7lIlIyEaxgEkkpdzD+CVjoSax0
GuV9AAAAAElFTkSuQmCC
B64EOF
  base64 -d > "$tmp/progress_bar.png" <<'B64EOF'
iVBORw0KGgoAAAANSUhEUgAAASwAAAAKAQMAAAA0MfGpAAAAIGNIUk0AAHomAACAhAAA+gAAAIDo
AAB1MAAA6mAAADqYAAAXcJy6UTwAAAAGUExURc3W9P///wcemb4AAAABYktHRAH/Ai3eAAAAB3RJ
TUUH6gkEDBkqsNj+yAAAACV0RVh0ZGF0ZTpjcmVhdGUAMjAyNi0wOS0wNFQxMjoyMzo1NCswMDow
MIa4kaAAAAAldEVYdGRhdGU6bW9kaWZ5ADIwMjYtMDktMDRUMTI6MjM6NTQrMDA6MDD35SkcAAAA
KHRFWHRkYXRlOnRpbWVzdGFtcAAyMDI2LTA5LTA0VDEyOjI1OjQyKzAwOjAwApRNIAAAAA1JREFU
GNNjYBgFAw8AAYYAASpFXpwAAAAASUVORK5CYII=
B64EOF
  base64 -d > "$tmp/progress_box.png" <<'B64EOF'
iVBORw0KGgoAAAANSUhEUgAAASwAAAAKAQMAAAA0MfGpAAAAIGNIUk0AAHomAACAhAAA+gAAAIDo
AAB1MAAA6mAAADqYAAAXcJy6UTwAAAAGUExURSkuQv///8qWyvAAAAABYktHRAH/Ai3eAAAAB3RJ
TUUH6QcEFy0fdJZJQgAAAA1JREFUGNNjYBgFAw8AAYYAASpFXpwAAAAldEVYdGRhdGU6Y3JlYXRl
ADIwMjUtMDctMDRUMjM6NDU6MzErMDA6MDD7tkoMAAAAJXRFWHRkYXRlOm1vZGlmeQAyMDI1LTA3
LTA0VDIzOjQ1OjMxKzAwOjAwiuvysAAAACh0RVh0ZGF0ZTp0aW1lc3RhbXAAMjAyNS0wNy0wNFQy
Mzo0NTozMSswMDowMN3+028AAAAASUVORK5CYII=
B64EOF
  cp "$logo" "$tmp/logo.png"
  chmod 755 "$tmp"; chmod 644 "$tmp"/*
  sudo rm -rf "$RICE_DIR"
  sudo cp -r "$tmp" "$RICE_DIR"
  rm -rf "$tmp"
}

apply_theme() {
  # plymouthd.conf's [Daemon] Theme= overrides the default symlink; set it so
  # the choice is unambiguous.
  if [ -f "$CONF" ] && grep -q '^\s*Theme=' "$CONF"; then
    sudo sed -i "s/^\s*Theme=.*/Theme=$RICE/" "$CONF"
  else
    sudo sh -c "printf '[Daemon]\nTheme=%s\n' '$RICE' >> '$CONF'"
  fi
  note "Rebuilding the initramfs (this can take ~30-60s)..."
  sudo plymouth-set-default-theme -R "$RICE" >/dev/null 2>&1 \
    || { sudo plymouth-set-default-theme "$RICE" >/dev/null 2>&1 || true; sudo dracut -f >/dev/null 2>&1 || warn "dracut -f failed - run 'sudo dracut -f' yourself to apply."; }
}

set_splash() {   # <text>
  local text="$1" logo
  [ -n "$text" ] || die "No text given."
  ls /usr/lib*/plymouth/script.so >/dev/null 2>&1 \
    || warn "Plymouth's script plugin (plymouth-plugin-script) looks missing - install it or the splash won't show."
  logo="$(mktemp --suffix=.png)"
  render_wordmark "$text" "$logo"
  write_theme "$logo"
  rm -f "$logo"
  mkdir -p "$(dirname "$STATE")"; printf '%s\n' "$text" > "$STATE" 2>/dev/null || true
  apply_theme
  note "Boot splash set to: $text  (shows on the next boot)"
}

# -------- argument / interactive dispatch --------
case "${1:-}" in
  --default|-d|--stock|-s) set_splash "$(distro_word)"; exit 0 ;;
  "" ) : ;;
  * )  set_splash "$1"; exit 0 ;;
esac

current="$(cat "$STATE" 2>/dev/null || echo "?")"
printf '\n  Boot splash  -  current: %s\n\n' "$current"
printf '  1) Original splash (%s)\n' "$(distro_word)"
printf '  2) Custom text\n\n'
printf '  Choose [1/2]: '
read -r choice
case "$choice" in
  1) set_splash "$(distro_word)" ;;
  2) printf '  Enter the boot-splash text: '; read -r t
     if [ -n "$t" ]; then set_splash "$t"; else warn "Empty - nothing changed."; fi ;;
  *) note "No change." ;;
esac
RICE_EOF

cat > "$BIN/set-screensaver-timeout.sh" <<'RICE_EOF'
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
RICE_EOF
chmod +x "$BIN/set-screensaver-timeout.sh"
cat > "$BIN/set-kbd-backlight-timeout.sh" <<'RICE_EOF'
#!/usr/bin/env bash
# Set the keyboard-backlight idle timeout. Writes the chosen number of seconds
# to ~/.config/rice/kbd-backlight-timeout (0 = never turn off) and re-runs
# swayidle-launch.sh, which applies it immediately - no re-login needed.
# Reachable from the App Menu ("Keyboard Backlight Timeout").
#   set-kbd-backlight-timeout.sh            # rofi picker
#   set-kbd-backlight-timeout.sh <seconds>  # set directly, no prompt (0 = never)
#
# How it is applied (see swayidle-launch.sh):
#   - laptops whose driver exposes a firmware timeout (Dell: stop_timeout on
#     /sys/class/leds/*::kbd_backlight) get that firmware timer set directly;
#     it is root-owned, so a udev rule (installed by the rice installer, or
#     once from here via pkexec) gives the 'video' group write access.
#   - everything else: swayidle turns the backlight off after the timeout and
#     restores the previous level on the next key press / mouse move.
set -u
export PATH="$HOME/.local/bin:$PATH"

CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rice"
CONF="$CONF_DIR/kbd-backlight-timeout"
ROFI_THEME="$HOME/.config/rofi/current.rasi"
UDEV_RULE=/etc/udev/rules.d/90-rice-kbd-backlight.rules

note() { notify-send -h string:x-dunst-stack-tag:kbd-backlight "Keyboard backlight" "$1" 2>/dev/null || true; }

LED=""
for d in /sys/class/leds/*kbd_backlight*; do
  [ -e "$d/brightness" ] && { LED="$d"; break; }
done
if [ -z "$LED" ]; then
  note "No keyboard backlight found on this machine"
  exit 1
fi

fmt() {  # seconds -> "30 s" / "5 min" / "1 h"
  local s=$1
  if [ "$s" -eq 0 ]; then echo "never"
  elif [ $((s % 3600)) -eq 0 ]; then echo "$((s / 3600)) h"
  elif [ $((s % 60)) -eq 0 ]; then echo "$((s / 60)) min"
  else echo "${s} s"; fi
}

cur="firmware default"
if [ -r "$CONF" ]; then
  v=$(tr -dc '0-9' < "$CONF" | head -c 6)
  [ -n "$v" ] && cur=$(fmt "$((10#$v))")
fi

sanitize() { printf '%s' "$1" | tr -dc '0-9' | head -c 6; }

if [ "$#" -ge 1 ]; then
  secs=$(sanitize "$1")
  [ -z "$secs" ] && { echo "usage: $(basename "$0") <seconds>  (0 = never)" >&2; exit 1; }
  secs=$((10#$secs))
else
  OPTS=$'  10 seconds\n  30 seconds\n  1 minute\n  2 minutes\n  5 minutes\n  10 minutes\n  15 minutes\n  30 minutes\n  Never (always on)\n  Custom…'
  CHOSEN=$(printf '%s' "$OPTS" | rofi -dmenu -i -p "Keyboard backlight off after" \
            -mesg "Idle time before the keyboard backlight turns off. Currently: ${cur}." \
            -theme "$ROFI_THEME")
  [ -z "$CHOSEN" ] && exit 0
  case "$CHOSEN" in
    *"Never"*)   secs=0 ;;
    *"Custom"*)
      raw=$(printf '' | rofi -dmenu -p "Seconds (0 = never)" -theme "$ROFI_THEME")
      raw=$(sanitize "$raw")
      [ -z "$raw" ] && exit 0
      secs=$((10#$raw))
      ;;
    *"second"*) raw=$(sanitize "$CHOSEN"); secs=$((10#$raw)) ;;
    *"minute"*) raw=$(sanitize "$CHOSEN"); secs=$((10#$raw * 60)) ;;
    *) exit 0 ;;
  esac
fi

mkdir -p "$CONF_DIR"
printf '%s\n' "$secs" > "$CONF"

# Firmware timer present but root-owned (machine installed before the udev
# rule existed): install the rule once via polkit so the setting can reach it.
# Without it a firmware timer shorter than the chosen value would still win.
if [ -e "$LED/stop_timeout" ] && [ ! -w "$LED/stop_timeout" ] \
   && [ ! -e "$UDEV_RULE" ] && command -v pkexec >/dev/null 2>&1; then
  pkexec /bin/sh -c "
    printf '%s\n' '# Let the video group set keyboard-backlight triggers and the firmware timeout (rice).' \
      'ACTION==\"add\", SUBSYSTEM==\"leds\", KERNEL==\"*kbd_backlight\", RUN+=\"/bin/sh -c '\''chgrp video /sys%p/trigger /sys%p/stop_timeout 2>/dev/null; chmod g+w /sys%p/trigger /sys%p/stop_timeout 2>/dev/null; true'\''\"' \
      > '$UDEV_RULE' &&
    udevadm control --reload &&
    udevadm trigger --action=add --subsystem-match=leds &&
    udevadm settle --timeout=5" 2>/dev/null || true
fi

# Re-arm swayidle: it re-reads the file and applies the timeout.
if [ -x "$HOME/.local/bin/swayidle-launch.sh" ]; then
  "$HOME/.local/bin/swayidle-launch.sh" >/dev/null 2>&1 &
  disown 2>/dev/null || true
fi

if [ "$secs" -eq 0 ]; then
  note "Stays on while the session is active"
else
  note "Turns off after $(fmt "$secs") idle"
fi
if [ -e "$LED/stop_timeout" ] && [ ! -w "$LED/stop_timeout" ] \
   && ! id -nG | tr ' ' '\n' | grep -qx video; then
  note "Log out and back in once so the 'video' group can set the firmware timer"
fi
RICE_EOF
chmod +x "$BIN/set-kbd-backlight-timeout.sh"
cat > "$BIN/kbd-backlight-fx.sh" <<'RICE_EOF'
#!/usr/bin/env bash
# Keyboard-backlight effects. The mode is saved in ~/.config/rice/kbd-backlight-fx
# and re-applied at login by swayidle-launch.sh (--apply). Reachable from the
# App Menu ("Keyboard Backlight Effect").
#   kbd-backlight-fx.sh            # rofi picker
#   kbd-backlight-fx.sh <mode>     # set directly: off notify breathe caffeine
#                                  #               micmute capslock disk
#   kbd-backlight-fx.sh --apply    # re-apply the saved mode (no relaunches)
# Modes:
#   notify    3 quick blinks per normal/critical notification - a dunst drop-in
#             (~/.config/dunst/dunstrc.d/) runs kbd-backlight-flash.sh
#   breathe   steps up and down through the backlight levels (software loop)
#   caffeine  heartbeat pulse while Caffeine is on (software loop)
#   micmute / capslock / disk
#             kernel LED triggers: the backlight follows mic mute, Caps Lock or
#             disk I/O. They take over the LED, so the idle timeout's swayidle
#             fallback is skipped while one is active.
# The trigger file is root-only; a udev rule (installed by the rice installer,
# or once from here via pkexec) gives the 'video' group write access.
set -u
export PATH="$HOME/.local/bin:$PATH"

CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rice"
CONF="$CONF_DIR/kbd-backlight-fx"
LEVEL_FILE="${XDG_CACHE_HOME:-$HOME/.cache}/rice/kbd-backlight-level"
RUN_DIR="${XDG_RUNTIME_DIR:-/tmp}"
PIDFILE="$RUN_DIR/kbd-backlight-fx.pid"
DUNST_DROPIN="${XDG_CONFIG_HOME:-$HOME/.config}/dunst/dunstrc.d/90-kbd-backlight-flash.conf"
ROFI_THEME="$HOME/.config/rofi/current.rasi"
UDEV_RULE=/etc/udev/rules.d/90-rice-kbd-backlight.rules

note() { notify-send -h string:x-dunst-stack-tag:kbd-backlight "Keyboard backlight" "$1" 2>/dev/null || true; }

LED=""
for d in /sys/class/leds/*kbd_backlight*; do
  [ -e "$d/brightness" ] && { LED="$d"; break; }
done
if [ -z "$LED" ]; then
  [ "${1:-}" = "--apply" ] || note "No keyboard backlight found on this machine"
  exit 0
fi
DEV=$(basename "$LED")
MAX=$(cat "$LED/max_brightness" 2>/dev/null || echo 1)
[ "$MAX" -ge 1 ] 2>/dev/null || MAX=1

setlvl() { brightnessctl -q -d "$DEV" set "$1" >/dev/null 2>&1; }

saved_level() {
  local v=""
  [ -r "$LEVEL_FILE" ] && v=$(tr -dc '0-9' < "$LEVEL_FILE" | head -c 6)
  if [ -n "$v" ] && [ "$v" -gt 0 ] && [ "$v" -le "$MAX" ]; then echo "$v"; else echo "$MAX"; fi
}
save_level() {  # remember the user's level before an effect takes the LED
  local cur
  cur=$(cat "$LED/brightness" 2>/dev/null || echo 0)
  if [ "$cur" -gt 0 ] 2>/dev/null; then
    mkdir -p "$(dirname "$LEVEL_FILE")"
    printf '%s\n' "$cur" > "$LEVEL_FILE"
  fi
}

# ---- internal: the software effect loops --------------------------------------
if [ "${1:-}" = "--loop" ]; then
  mode="${2:-breathe}"
  trap 'setlvl "$(saved_level)"; exit 0' TERM INT
  # Level ramp 0..MAX in at most 6 steps, then back down.
  steps=$(( MAX < 6 ? MAX : 6 ))
  up=(); for ((i = 0; i <= steps; i++)); do up+=( $(( MAX * i / steps )) ); done
  ramp=( "${up[@]}" ); for ((i = steps - 1; i >= 1; i--)); do ramp+=( "${up[$i]}" ); done
  restored=1
  while :; do
    case "$mode" in
      breathe)
        for l in "${ramp[@]}"; do setlvl "$l"; sleep 0.35; done
        ;;
      caffeine)
        cpid="$RUN_DIR/caffeine.pid"
        if [ -f "$cpid" ] && kill -0 "$(cat "$cpid" 2>/dev/null)" 2>/dev/null; then
          restored=0
          setlvl "$MAX"; sleep 0.15; setlvl 0; sleep 0.15
          setlvl "$MAX"; sleep 0.15; setlvl 0; sleep 1.4
        else
          [ "$restored" -eq 0 ] && { setlvl "$(saved_level)"; restored=1; }
          sleep 2
        fi
        ;;
      *) exit 0 ;;
    esac
  done
fi

# ---- apply a mode ---------------------------------------------------------------
trigger_now() { sed -n 's/.*\[\([^]]*\)\].*/\1/p' "$LED/trigger" 2>/dev/null; }

ensure_trigger_access() {
  [ -w "$LED/trigger" ] && return 0
  if ! grep -qs trigger "$UDEV_RULE" && command -v pkexec >/dev/null 2>&1; then
    pkexec /bin/sh -c "
      printf '%s\n' '# Let the video group set keyboard-backlight triggers and the firmware timeout (rice).' \
        'ACTION==\"add\", SUBSYSTEM==\"leds\", KERNEL==\"*kbd_backlight\", RUN+=\"/bin/sh -c '\''chgrp video /sys%p/trigger /sys%p/stop_timeout 2>/dev/null; chmod g+w /sys%p/trigger /sys%p/stop_timeout 2>/dev/null; true'\''\"' \
        > '$UDEV_RULE' &&
      udevadm control --reload &&
      udevadm trigger --action=add --subsystem-match=leds &&
      udevadm settle --timeout=5" 2>/dev/null || true
  fi
  [ -w "$LED/trigger" ]
}

apply() {
  local mode="$1" had_loop=0 lpid
  # 1. stop any running loop (its TERM trap restores the saved level). Bash
  # runs that trap only after the loop's current `sleep` ends, so WAIT for it
  # to exit - reading the LED before then (save_level below) would store a
  # mid-ramp brightness as the user's level. The level file already holds
  # the real level while a loop runs, so it isn't re-saved afterwards.
  if [ -f "$PIDFILE" ]; then
    lpid=$(cat "$PIDFILE" 2>/dev/null)
    if [ -n "$lpid" ] && kill "$lpid" 2>/dev/null; then
      had_loop=1
      for _ in $(seq 1 60); do kill -0 "$lpid" 2>/dev/null || break; sleep 0.05; done
    fi
    rm -f "$PIDFILE"
  fi
  # 2. release a kernel trigger we may have set
  local t; t=$(trigger_now)
  if [ -n "$t" ] && [ "$t" != "none" ] && [ -w "$LED/trigger" ]; then
    printf 'none\n' > "$LED/trigger" 2>/dev/null
    setlvl "$(saved_level)"
  fi
  # 3. notification flash drop-in
  if [ "$mode" = "notify" ]; then
    mkdir -p "$(dirname "$DUNST_DROPIN")"
    cat > "$DUNST_DROPIN" <<EOF
# Written by kbd-backlight-fx.sh ("Flash on notifications"). Remove via the
# App Menu > Keyboard Backlight Effect > Normal.
[kbd_flash_normal]
    msg_urgency = normal
    script = $HOME/.local/bin/kbd-backlight-flash.sh

[kbd_flash_critical]
    msg_urgency = critical
    script = $HOME/.local/bin/kbd-backlight-flash.sh
EOF
    dunstctl reload >/dev/null 2>&1 || true
  elif [ -e "$DUNST_DROPIN" ]; then
    rm -f "$DUNST_DROPIN"
    dunstctl reload >/dev/null 2>&1 || true
  fi
  # 4. start the mode
  case "$mode" in
    breathe|caffeine)
      [ "$had_loop" = 1 ] || save_level
      setsid "$0" --loop "$mode" >/dev/null 2>&1 < /dev/null &
      echo $! > "$PIDFILE"
      ;;
    micmute|capslock|disk)
      local trig
      case "$mode" in
        micmute)  trig=audio-micmute ;;
        capslock) trig=kbd-capslock ;;
        disk)     trig=disk-activity ;;
      esac
      if ! ensure_trigger_access; then
        return 2
      fi
      if ! grep -qw -- "$trig" "$LED/trigger"; then
        return 3
      fi
      [ "$had_loop" = 1 ] || save_level
      printf '%s\n' "$trig" > "$LED/trigger" 2>/dev/null || return 2
      ;;
  esac
  return 0
}

if [ "${1:-}" = "--apply" ]; then
  mode=off
  [ -r "$CONF" ] && mode=$(tr -dc 'a-z' < "$CONF" | head -c 16)
  apply "${mode:-off}"
  exit 0
fi

label() {
  case "$1" in
    off) echo "Normal (no effect)" ;;      notify)   echo "Flash on notifications" ;;
    breathe) echo "Breathing" ;;           caffeine) echo "Pulse while Caffeine is on" ;;
    micmute) echo "Mic-mute indicator" ;;  capslock) echo "Caps Lock indicator" ;;
    disk) echo "Disk activity" ;;          *) echo "$1" ;;
  esac
}

cur=off
[ -r "$CONF" ] && cur=$(tr -dc 'a-z' < "$CONF" | head -c 16)
[ -n "$cur" ] || cur=off

if [ "$#" -ge 1 ]; then
  mode="$1"
else
  OPTS=$'  Normal (no effect)\n  Flash on notifications\n  Breathing\n  Pulse while Caffeine is on\n  Mic-mute indicator\n  Caps Lock indicator\n  Disk activity'
  CHOSEN=$(printf '%s' "$OPTS" | rofi -dmenu -i -p "Keyboard backlight" \
            -mesg "Currently: $(label "$cur")" -theme "$ROFI_THEME")
  [ -z "$CHOSEN" ] && exit 0
  case "$CHOSEN" in
    *Normal*)   mode=off ;;      *Flash*)    mode=notify ;;
    *Breathing*) mode=breathe ;; *Caffeine*) mode=caffeine ;;
    *Mic-mute*) mode=micmute ;;  *Caps*)     mode=capslock ;;
    *Disk*)     mode=disk ;;     *) exit 0 ;;
  esac
fi
case "$mode" in
  off|notify|breathe|caffeine|micmute|capslock|disk) ;;
  *) echo "usage: $(basename "$0") [off|notify|breathe|caffeine|micmute|capslock|disk|--apply]" >&2; exit 1 ;;
esac

case "$mode" in
  micmute|capslock|disk)
    if ! ensure_trigger_access; then
      note "No permission to change the backlight trigger (log out and back in once, then try again)"
      exit 1
    fi
    ;;
esac

mkdir -p "$CONF_DIR"
printf '%s\n' "$mode" > "$CONF"

# swayidle-launch.sh re-runs `--apply` and skips the idle-timeout fallback while
# an effect owns the LED, so go through it rather than applying here.
if [ -x "$HOME/.local/bin/swayidle-launch.sh" ]; then
  "$HOME/.local/bin/swayidle-launch.sh" >/dev/null 2>&1 &
  disown 2>/dev/null || true
  sleep 0.5
else
  apply "$mode"
fi

case "$mode" in
  micmute|capslock|disk)
    t=$(trigger_now)
    if [ "$t" = "none" ] || [ -z "$t" ]; then
      printf 'off\n' > "$CONF"
      note "This laptop's backlight doesn't support \"$(label "$mode")\""
      exit 1
    fi
    ;;
esac
note "Effect: $(label "$mode")"
RICE_EOF
chmod +x "$BIN/kbd-backlight-fx.sh"
cat > "$BIN/kbd-backlight-flash.sh" <<'RICE_EOF'
#!/usr/bin/env bash
# Blink the keyboard backlight 3 times, then put it back where it was. Run by
# dunst for each normal/critical notification when the "Flash on notifications"
# effect is on (kbd-backlight-fx.sh writes the dunst drop-in that calls this).
# dunst passes appname/summary/body/icon/urgency as arguments; they're unused.
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/kbd-backlight-flash.lock"
flock -n 9 || exit 0   # a burst of notifications gives one flash, not a pile-up

LED=""
for d in /sys/class/leds/*kbd_backlight*; do
  [ -e "$d/brightness" ] && { LED="$d"; break; }
done
[ -n "$LED" ] || exit 0
DEV=$(basename "$LED")
MAX=$(cat "$LED/max_brightness" 2>/dev/null || echo 1)
CUR=$(cat "$LED/brightness" 2>/dev/null || echo 0)

setlvl() { brightnessctl -q -d "$DEV" set "$1" >/dev/null 2>&1; }

for _ in 1 2 3; do
  setlvl 0;      sleep 0.12
  setlvl "$MAX"; sleep 0.12
done
setlvl "$CUR"
RICE_EOF
chmod +x "$BIN/kbd-backlight-flash.sh"
cat > "$BIN/power-profile.sh" <<'RICE_EOF'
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
RICE_EOF
chmod +x "$BIN/power-profile.sh"
cat > "$BIN/speedtest.py" <<'RICE_EOF'
#!/usr/bin/env python3
"""Internet speed test TUI for the App Menu ("Internet Speed Test").

Runs in a floating, opaque kitty window (app-id SpeedTest). Two engines, switchable with
`e` (the choice is remembered in ~/.config/rice/speedtest-engine):

  ookla       Ookla's official CLI (~/.local/bin/ookla-speedtest, installed by
              the rice installer) - the same servers speedtest.net uses, the
              nearest one picked automatically, so results match the website.
              Its licence must be accepted once; this screen asks first.
  cloudflare  speed.cloudflare.com with parallel connections. Open, no
              licence, but Cloudflare rate-limits big transfers (HTTP 429), so
              each run is capped at a data budget - rougher at gigabit speeds.

Reports idle ping + jitter, download / upload in Mbit/s, and ping under load.
Colors come from the active rice theme (~/.config/kitty/current.conf and the
accent from ~/.config/rofi/current.rasi). Keys: r run again, e switch engine,
q / Esc close. Stdlib only.
"""
import http.client
import json
import math
import os
import re
import select
import shutil
import signal
import ssl
import statistics
import subprocess
import sys
import termios
import threading
import time
import tty

HOME = os.path.expanduser("~")
CONF_DIR = os.path.join(os.environ.get("XDG_CONFIG_HOME", os.path.join(HOME, ".config")), "rice")
ENGINE_FILE = os.path.join(CONF_DIR, "speedtest-engine")
OOKLA_OK_FILE = os.path.join(CONF_DIR, "speedtest-ookla-license-accepted")
OOKLA_BIN = os.path.join(HOME, ".local/bin/ookla-speedtest")

CF_HOST = "speed.cloudflare.com"
STREAMS = 6
PHASE_SECS = 8.0
WARMUP_SECS = 1.0
CHUNK = 256 * 1024
DL_REQ = 25_000_000            # Cloudflare's per-request cap
UL_REQ = 10_000_000
DL_BUDGET = 400_000_000        # per run - stays clear of Cloudflare's 429s
UL_BUDGET = 300_000_000
UA = "rice-speedtest/1.0"

COLOS = {
    "ARN": "Stockholm", "GOT": "Gothenburg", "CPH": "Copenhagen", "OSL": "Oslo",
    "HEL": "Helsinki", "AMS": "Amsterdam", "FRA": "Frankfurt", "HAM": "Hamburg",
    "BER": "Berlin", "LHR": "London", "MAN": "Manchester", "CDG": "Paris",
    "WAW": "Warsaw", "VIE": "Vienna", "ZRH": "Zurich", "MAD": "Madrid",
    "MXP": "Milan", "DUB": "Dublin", "BRU": "Brussels", "PRG": "Prague",
    "RIX": "Riga", "TLL": "Tallinn", "VNO": "Vilnius", "IAD": "Ashburn",
    "EWR": "Newark", "ORD": "Chicago", "LAX": "Los Angeles", "SJC": "San Jose",
    "SEA": "Seattle", "DFW": "Dallas", "NRT": "Tokyo", "SIN": "Singapore",
    "SYD": "Sydney",
}


# ---------------------------------------------------------------- palette ----
def _hex(s):
    s = s.strip().lstrip("#")[:6]
    return tuple(int(s[i:i + 2], 16) for i in (0, 2, 4))


def load_palette():
    pal = {  # Catppuccin Mocha fallback
        "fg": "#cdd6f4", "bg": "#1e1e2e", "dim": "#6c7086", "accent": "#cba6f7",
        "c1": "#f38ba8", "c2": "#a6e3a1", "c3": "#f9e2af", "c4": "#89b4fa",
        "c5": "#f5c2e7", "c6": "#94e2d5", "c8": "#585b70",
    }
    try:
        with open(os.path.join(HOME, ".config/kitty/current.conf"), encoding="utf-8") as f:
            for line in f:
                m = re.match(r"\s*(foreground|background|color(\d+))\s+(#[0-9a-fA-F]{6})", line)
                if not m:
                    continue
                key = {"foreground": "fg", "background": "bg"}.get(m.group(1), "c%s" % m.group(2))
                pal[key] = m.group(3)
        pal["dim"] = pal.get("c8", pal["dim"])
    except OSError:
        pass
    try:
        with open(os.path.join(HOME, ".config/rofi/current.rasi"), encoding="utf-8") as f:
            m = re.search(r"\baccent:\s*(#[0-9a-fA-F]{6})", f.read())
            if m:
                pal["accent"] = m.group(1)
    except OSError:
        pass
    return {k: _hex(v) for k, v in pal.items()}


P = load_palette()
BOLD, RESET = "\033[1m", "\033[0m"


def fg(rgb):
    return "\033[38;2;%d;%d;%dm" % rgb


def mix(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


DL_GRAD = (P["accent"], P["c4"])
UL_GRAD = (P["c6"], P["c2"])
PING_GRAD = (P["c3"], P["c1"])

# ---------------------------------------------------------------- big font ---
FONT = {
    "0": ("█▀█", "█ █", "█▄█"), "1": ("▀█ ", " █ ", "▄█▄"),
    "2": ("▀▀█", "█▀▀", "█▄▄"), "3": ("▀▀█", " ▀█", "▄▄█"),
    "4": ("█ █", "▀▀█", "  █"), "5": ("█▀▀", "▀▀█", "▄▄█"),
    "6": ("█▀▀", "█▀█", "█▄█"), "7": ("▀▀█", "  █", "  █"),
    "8": ("█▀█", "█▀█", "█▄█"), "9": ("█▀█", "▀▀█", "▄▄█"),
    ".": (" ", " ", "▄"), "-": ("   ", "▀▀▀", "   "), " ": ("  ", "  ", "  "),
}


def big(text):
    """3 rows of double-width block digits."""
    rows = ["", "", ""]
    for ch in text:
        g = FONT.get(ch, FONT[" "])
        for i in range(3):
            rows[i] += "".join(c * 2 for c in g[i]) + " "
    return [r.rstrip() for r in rows]


def gradient(s, grad):
    n = max(1, len(s) - 1)
    return "".join(ch if ch == " " else fg(mix(grad[0], grad[1], i / n)) + ch
                   for i, ch in enumerate(s)) + RESET


def vlen(s):
    return len(re.sub(r"\033\[[0-9;]*m", "", s))


def fmt_speed(mbps):
    if mbps is None:
        return "--"
    return "%.0f" % mbps if mbps >= 1000 else "%.1f" % mbps


# ---------------------------------------------------------------- engines ----
class Test:
    """Shared state the renderer reads; engines fill it from a thread."""
    name = ""

    def __init__(self):
        self.phase = "connecting"   # connecting ping download upload done error
        self.error = None
        self.where = ""
        self.ping = self.jitter = self.live_ping = None
        self.dl = self.ul = None
        self.dl_loaded = self.ul_loaded = None
        self.live = 0.0
        self.hist = {"download": [], "upload": []}
        self.note = ""
        self.stop = threading.Event()
        self.cancel = threading.Event()

    def run(self):
        try:
            self._run()
            if not self.cancel.is_set() and self.phase != "error":
                self.phase = "done"
        except Exception as e:  # noqa: BLE001 - shown on screen, never a traceback
            self.error = str(e) or e.__class__.__name__
            self.phase = "error"
        finally:
            self.stop.set()

    def abort(self):
        self.cancel.set()
        self.stop.set()


class CloudflareTest(Test):
    name = "cloudflare"

    def __init__(self):
        super().__init__()
        self.ctx = ssl.create_default_context()
        self.counters = [0] * STREAMS
        self.budget_left = 0
        self.lock = threading.Lock()
        self.limited = False

    def conn(self):
        return http.client.HTTPSConnection(CF_HOST, timeout=10, context=self.ctx)

    def rtt(self, c):
        t0 = time.perf_counter()
        c.request("GET", "/__down?bytes=0", headers={"User-Agent": UA})
        r = c.getresponse()
        t1 = time.perf_counter()
        r.read()
        ms = (t1 - t0) * 1000
        m = re.search(r"dur=([\d.]+)", r.getheader("Server-Timing", "") or "")
        if m:
            ms -= float(m.group(1))
        return max(ms, 0.1)

    def take_budget(self, n):
        with self.lock:
            if self.budget_left < n:
                return False
            self.budget_left -= n
            return True

    def _run(self):
        c = self.conn()
        c.request("GET", "/cdn-cgi/trace", headers={"User-Agent": UA})
        body = c.getresponse().read().decode("utf-8", "replace")
        c.close()
        kv = dict(l.split("=", 1) for l in body.splitlines() if "=" in l)
        colo = kv.get("colo", "")
        self.where = "Cloudflare · %s" % COLOS.get(colo, colo or "?")

        # idle latency
        self.phase = "ping"
        c = self.conn()
        self.rtt(c)                        # warm up TLS first
        samples = []
        for _ in range(15):
            if self.cancel.is_set():
                return
            samples.append(self.rtt(c))
            self.live_ping = statistics.median(samples)
            time.sleep(0.08)
        c.close()
        self.ping = statistics.median(samples)
        diffs = [abs(a - b) for a, b in zip(samples, samples[1:])]
        self.jitter = statistics.mean(diffs) if diffs else 0.0

        for kind in ("download", "upload"):
            if self.cancel.is_set():
                return
            self.transfer(kind)
            if self.limited:
                self.error = "Cloudflare rate limit - try later, or press e for Ookla"
                self.phase = "error"
                return
            time.sleep(0.3)

    def loaded_pinger(self, out, stop):
        try:
            c = self.conn()
            while not stop.is_set():
                try:
                    out.append(self.rtt(c))
                except (OSError, http.client.HTTPException):
                    c.close()
                    c = self.conn()
                stop.wait(0.35)
            c.close()
        except (OSError, http.client.HTTPException):
            pass

    def dl_worker(self, i, stop, counters):
        while not stop.is_set():
            try:
                c = self.conn()
                while not stop.is_set() and self.take_budget(DL_REQ):
                    c.request("GET", "/__down?bytes=%d" % DL_REQ, headers={"User-Agent": UA})
                    r = c.getresponse()
                    if r.status == 429:
                        self.limited = True
                        stop.set()
                        break
                    while not stop.is_set():
                        b = r.read(CHUNK)
                        if not b:
                            break
                        counters[i] += len(b)
                    if stop.is_set():
                        break
                else:
                    c.close()
                    return
                c.close()
            except (OSError, http.client.HTTPException):
                time.sleep(0.2)

    def ul_worker(self, i, stop, counters):
        block = b"\0" * CHUNK
        while not stop.is_set():
            try:
                c = self.conn()
                while not stop.is_set() and self.take_budget(UL_REQ):
                    c.putrequest("POST", "/__up")
                    c.putheader("User-Agent", UA)
                    c.putheader("Content-Type", "application/octet-stream")
                    c.putheader("Content-Length", str(UL_REQ))
                    c.endheaders()
                    sent = 0
                    while sent < UL_REQ and not stop.is_set():
                        n = min(CHUNK, UL_REQ - sent)
                        c.send(block[:n])
                        sent += n
                        counters[i] += n
                    if stop.is_set():
                        break
                    if c.getresponse().status == 429:
                        self.limited = True
                        stop.set()
                        break
                else:
                    c.close()
                    return
                c.close()
            except (OSError, http.client.HTTPException):
                time.sleep(0.2)

    def transfer(self, kind):
        self.phase = kind
        # A fresh stop Event + counters per phase, handed to that phase's
        # workers: a download worker still blocked in r.read() when the upload
        # phase starts then sees its OWN (still set) stop and exits, instead of
        # a cleared shared one, and can't add bytes to the upload counters.
        stop = self.stop = threading.Event()
        counters = self.counters = [0] * STREAMS
        self.budget_left = DL_BUDGET if kind == "download" else UL_BUDGET
        self.live = 0.0
        loaded = []
        worker = self.dl_worker if kind == "download" else self.ul_worker
        threads = [threading.Thread(target=worker, args=(i, stop, counters), daemon=True)
                   for i in range(STREAMS)]
        pinger = threading.Thread(target=self.loaded_pinger, args=(loaded, stop), daemon=True)
        t0 = time.perf_counter()
        for t in threads:
            t.start()
        pinger.start()
        window = []                        # (t, bytes) for a 1 s sliding rate
        base_b = base_t = None
        last_b, last_t = 0, 0.0
        while True:
            now = time.perf_counter() - t0
            total = sum(counters)
            if total > last_b:
                last_b, last_t = total, now
            window.append((now, total))
            while window and now - window[0][0] > 1.0:
                window.pop(0)
            if len(window) > 1 and window[-1][0] > window[0][0]:
                self.live = (window[-1][1] - window[0][1]) * 8 / 1e6 / (window[-1][0] - window[0][0])
            self.hist[kind].append(self.live)
            if loaded:
                v = statistics.median(loaded[-5:])
                if kind == "download":
                    self.dl_loaded = v
                else:
                    self.ul_loaded = v
            if base_b is None and now >= WARMUP_SECS:
                base_b, base_t = total, now
            done = not any(t.is_alive() for t in threads)
            if now >= PHASE_SECS or done or self.cancel.is_set():
                break
            time.sleep(0.1)
        stop.set()
        total = sum(counters)
        end_t = last_t if last_t else time.perf_counter() - t0
        if base_b is None or end_t <= base_t or total <= base_b:
            result = None
        else:
            result = (total - base_b) * 8 / 1e6 / (end_t - base_t)
        lp = statistics.median(loaded) if loaded else None
        if kind == "download":
            self.dl, self.dl_loaded = result, lp
        else:
            self.ul, self.ul_loaded = result, lp
        if result is None and not self.cancel.is_set() and not self.limited:
            raise OSError("no data transferred")


class OoklaTest(Test):
    """Drives `ookla-speedtest --format=jsonl --progress=yes`."""
    name = "ookla"

    def __init__(self):
        super().__init__()
        self.proc = None

    def abort(self):
        super().abort()
        if self.proc and self.proc.poll() is None:
            try:
                self.proc.send_signal(signal.SIGINT)
            except OSError:
                pass

    def _run(self):
        cmd = [OOKLA_BIN, "--format=jsonl", "--progress=yes",
               "--accept-license", "--accept-gdpr"]
        self.proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                     text=True, bufsize=1)
        last_err = ""
        for raw in self.proc.stdout:
            if self.cancel.is_set():
                break
            try:
                ev = json.loads(raw)
            except ValueError:
                continue
            typ = ev.get("type")
            if typ == "testStart":
                s = ev.get("server") or {}
                name, loc = s.get("name", ""), s.get("location", "")
                self.where = "Ookla · %s%s" % (name, " (%s)" % loc if loc else "")
                self.phase = "ping"
            elif typ == "ping":
                p = ev.get("ping") or {}
                self.phase = "ping"
                self.live_ping = p.get("latency")
                self.jitter = p.get("jitter")
            elif typ in ("download", "upload"):
                d = ev.get(typ) or {}
                if self.phase == "ping" and self.live_ping is not None:
                    self.ping = self.live_ping
                self.phase = typ
                self.live = (d.get("bandwidth") or 0) * 8 / 1e6
                self.hist[typ].append(self.live)
                iqm = (d.get("latency") or {}).get("iqm")
                if typ == "download":
                    self.dl_loaded = iqm
                else:
                    if self.dl is None and self.hist["download"]:
                        self.dl = self.hist["download"][-1]
                    self.ul_loaded = iqm
            elif typ == "result":
                p, d, u = ev.get("ping") or {}, ev.get("download") or {}, ev.get("upload") or {}
                self.ping, self.jitter = p.get("latency"), p.get("jitter")
                self.dl = (d.get("bandwidth") or 0) * 8 / 1e6 or None
                self.ul = (u.get("bandwidth") or 0) * 8 / 1e6 or None
                self.dl_loaded = (d.get("latency") or {}).get("iqm")
                self.ul_loaded = (u.get("latency") or {}).get("iqm")
                loss = ev.get("packetLoss")
                isp = ev.get("isp") or ""
                bits = [isp] if isp else []
                if isinstance(loss, (int, float)):
                    bits.append("packet loss %.1f%%" % loss)
                self.note = " · ".join(bits)
            elif typ == "log" and ev.get("level") == "error":
                last_err = ev.get("message", "")
            elif typ == "error" or ev.get("error"):
                last_err = ev.get("error") or ev.get("message") or "Ookla error"
        rc = self.proc.wait()
        if self.cancel.is_set():
            return
        if rc != 0 or self.dl is None:
            err = last_err or (self.proc.stderr.read() or "").strip().splitlines()[-1:] or ["ookla-speedtest failed"]
            raise OSError(err if isinstance(err, str) else err[0])


# ---------------------------------------------------------------- render -----
SPARK = "▁▂▃▄▅▆▇█"
SPIN = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"


def spark(values, width, grad, top):
    vals = values[-width:]
    if not vals:
        return fg(P["dim"]) + "·" * width + RESET
    top = max(top, 1e-9)
    s = "".join(SPARK[min(7, int(v / top * 7.999))] if v > 0 else " " for v in vals)
    return gradient(s.ljust(width), grad)


def gauge(mbps, width, grad, maxv):
    frac = 0.0 if not mbps or mbps <= 1 else min(1.0, math.log10(mbps) / math.log10(maxv))
    filled = int(round(frac * width))
    out = gradient("━" * filled, grad) if filled else ""
    if filled < width:
        out += fg(P["dim"]) + "─" * (width - filled) + RESET
    return out


def scale_row(width, maxv):
    row = [" "] * (width + 6)
    for t in [1, 10, 100, 1000] + ([10000] if maxv > 1000 else []):
        pos = int(round(math.log10(t) / math.log10(maxv) * width)) if t > 1 else 0
        lab = "1G" if t == 1000 else "10G" if t == 10000 else str(t)
        pos = max(0, min(width - len(lab) + 1, pos - len(lab) // 2))
        for k, ch in enumerate(lab):
            row[pos + k] = ch
    return fg(P["dim"]) + "".join(row).rstrip() + RESET


def card(title, value, unit, sub, color, w):
    d = fg(P["dim"])
    head = "╭─ " + title + " " + "─" * max(0, w - len(title) - 5) + "╮"
    v = BOLD + fg(color) + value + RESET + " " + d + unit + RESET
    line1 = d + "│ " + RESET + v + " " * max(0, w - 4 - vlen(v)) + d + " │" + RESET
    line2 = d + "│ " + sub + " " * max(0, w - 4 - len(sub)) + " │" + RESET
    return [d + head + RESET, line1, line2, d + "╰" + "─" * (w - 2) + "╯" + RESET]


def frame_out(lines):
    cols, rows = shutil.get_terminal_size((72, 22))
    top = max(0, (rows - len(lines)) // 2)
    sys.stdout.write("\033[H" + "\n" * top + "\n".join(s + "\033[K" for s in lines) + "\033[J")
    sys.stdout.flush()


def layout():
    cols, rows = shutil.get_terminal_size((72, 22))
    W = max(48, min(cols - 2, 76))
    return W, " " * max(0, (cols - W) // 2), rows


def render(t, frame, engine):
    W, pad, rows = layout()
    out = []

    def line(s=""):
        out.append(pad + s)

    def center(s):
        line(" " * max(0, (W - vlen(s)) // 2) + s)

    acc, dim, txt = fg(P["accent"]), fg(P["dim"]), fg(P["fg"])
    title = BOLD + acc + "󰓅  SPEED TEST" + RESET
    where = t.where[: max(0, W - 18)]
    line()
    line(" " + title + " " * max(1, W - 2 - vlen(title) - len(where)) + dim + where + RESET)
    line(dim + "─" * W + RESET)

    ph = t.phase
    if ph in ("connecting", "ping"):
        label, grad, unit = "PING", PING_GRAD, "ms"
        value = "%.1f" % t.live_ping if t.live_ping else "--"
    elif ph == "upload":
        label, grad, value, unit = "UPLOAD  ↑", UL_GRAD, fmt_speed(t.live), "Mbps"
    elif ph == "download":
        label, grad, value, unit = "DOWNLOAD  ↓", DL_GRAD, fmt_speed(t.live), "Mbps"
    else:
        label, grad, value, unit = "DOWNLOAD  ↓", DL_GRAD, fmt_speed(t.dl), "Mbps"
    line()
    center(BOLD + fg(grad[0]) + label + RESET)
    digits = big(value)
    dw = max(len(r) for r in digits)
    for i, r in enumerate(digits):
        u = ("  " + dim + unit + RESET) if i == 2 else " " * (len(unit) + 2)
        center(gradient(r.ljust(dw), grad) + u)
    line()

    peak = max([1.0] + t.hist["download"] + t.hist["upload"])
    maxv = 10000 if peak > 1000 else 1000
    gw = W - 6
    gval = t.live if ph in ("download", "upload") else (t.dl if ph == "done" else 0)
    line("   " + gauge(gval, gw, UL_GRAD if ph == "upload" else DL_GRAD, maxv))
    line("   " + scale_row(gw, maxv))
    if rows >= 25:
        line()
        sw = W - 8
        line("   " + fg(DL_GRAD[0]) + "↓ " + RESET + spark(t.hist["download"], sw, DL_GRAD, peak))
        line("   " + fg(UL_GRAD[0]) + "↑ " + RESET + spark(t.hist["upload"], sw, UL_GRAD, peak))
    line()

    cw = (W - 4) // 3
    busy = lambda p: "…" if ph == p else "--"  # noqa: E731
    pv = "%.1f" % t.ping if t.ping is not None else ("…" if ph in ("connecting", "ping") else "--")
    psub = "jitter %.1f ms" % t.jitter if t.jitter is not None else "idle latency"

    def loaded(v):
        return "loaded %.0f ms" % v if v is not None else "loaded --"

    cards = zip(
        card("PING", pv, "ms", psub, PING_GRAD[0], cw),
        card("DOWNLOAD", fmt_speed(t.dl) if t.dl is not None else busy("download"),
             "Mbps", loaded(t.dl_loaded), DL_GRAD[0], cw),
        card("UPLOAD", fmt_speed(t.ul) if t.ul is not None else busy("upload"),
             "Mbps", loaded(t.ul_loaded), UL_GRAD[0], cw))
    for a, b, c in cards:
        line(" " + a + " " + b + " " + c)
    line()

    other = "Cloudflare" if engine == "ookla" else "Ookla"
    keys = dim + "r again  ·  e %s  ·  q close" % other + RESET
    if ph == "error":
        center(fg(P["c1"]) + "✗ " + (t.error or "test failed")[: W - 4] + RESET)
        center(keys)
    elif ph == "done":
        note = (dim + "  ·  " + t.note[: W - 14] + RESET) if t.note else ""
        center(fg(P["c2"]) + BOLD + "✓ Done" + RESET + note)
        center(keys)
    else:
        msg = {"connecting": "Finding server…", "ping": "Measuring latency…",
               "download": "Downloading…", "upload": "Uploading…"}.get(ph, "")
        sp = acc + SPIN[frame % len(SPIN)] + RESET
        center(sp + " " + txt + msg + RESET)
        center(dim + "q cancel" + RESET)
    frame_out(out)


def render_license():
    W, pad, rows = layout()
    acc, dim, txt = fg(P["accent"]), fg(P["dim"]), fg(P["fg"])
    body = [
        "",
        BOLD + acc + "󰓅  SPEED TEST" + RESET + dim + "  ·  Ookla engine" + RESET,
        dim + "─" * W + RESET,
        "",
        txt + "Results that match speedtest.net come from Ookla's official" + RESET,
        txt + "speedtest CLI. It's free for personal, non-commercial use, but" + RESET,
        txt + "Ookla asks you to accept its terms once before the first test:" + RESET,
        "",
        "   " + acc + "EULA     " + RESET + dim + "https://www.speedtest.net/about/eula" + RESET,
        "   " + acc + "Terms    " + RESET + dim + "https://www.speedtest.net/about/terms" + RESET,
        "   " + acc + "Privacy  " + RESET + dim + "https://www.speedtest.net/about/privacy" + RESET,
        "",
        txt + "Ookla stores the test result (IP, ISP, speeds) under its privacy" + RESET,
        txt + "policy, as the website does." + RESET,
        "",
        BOLD + fg(P["c2"]) + "a" + RESET + txt + " accept and run   " + RESET
        + BOLD + fg(P["c4"]) + "c" + RESET + txt + " use Cloudflare instead   " + RESET
        + BOLD + fg(P["c1"]) + "q" + RESET + txt + " close" + RESET,
    ]
    frame_out([pad + " " + s for s in body])


def render_missing():
    W, pad, rows = layout()
    acc, dim, txt = fg(P["accent"]), fg(P["dim"]), fg(P["fg"])
    body = [
        "", BOLD + acc + "󰓅  SPEED TEST" + RESET, dim + "─" * W + RESET, "",
        txt + "Ookla's speedtest CLI isn't installed (~/.local/bin/ookla-speedtest)." + RESET,
        txt + "Re-run the rice installer, or switch to the Cloudflare engine." + RESET,
        "",
        BOLD + fg(P["c4"]) + "c" + RESET + txt + " use Cloudflare   " + RESET
        + BOLD + fg(P["c1"]) + "q" + RESET + txt + " close" + RESET,
    ]
    frame_out([pad + " " + s for s in body])


# ---------------------------------------------------------------- main -------
def read_engine():
    try:
        with open(ENGINE_FILE, encoding="utf-8") as f:
            e = f.read().strip()
            if e in ("ookla", "cloudflare"):
                return e
    except OSError:
        pass
    return "ookla" if os.access(OOKLA_BIN, os.X_OK) else "cloudflare"


def save(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text + "\n")


def wait_key(fd, timeout=None):
    r, _, _ = select.select([fd], [], [], timeout)
    return os.read(fd, 16)[:1].lower() if r else b""


def main():
    if not sys.stdin.isatty():
        print("speedtest.py needs a terminal", file=sys.stderr)
        return 1
    fd = sys.stdin.fileno()
    old = termios.tcgetattr(fd)
    sys.stdout.write("\033[?1049h\033[?25l\033[2J")
    engine = read_engine()
    try:
        tty.setcbreak(fd)
        while True:
            # Ookla gates: installed, licence accepted (asked here, once).
            if engine == "ookla" and not os.access(OOKLA_BIN, os.X_OK):
                render_missing()
                k = wait_key(fd)
                if k == b"c":
                    engine = "cloudflare"
                    save(ENGINE_FILE, engine)
                    continue
                return 0
            if engine == "ookla" and not os.path.exists(OOKLA_OK_FILE):
                render_license()
                k = wait_key(fd)
                if k == b"a":
                    save(OOKLA_OK_FILE, time.strftime("%Y-%m-%d"))
                elif k == b"c":
                    engine = "cloudflare"
                    save(ENGINE_FILE, engine)
                    continue
                else:
                    return 0
            t = OoklaTest() if engine == "ookla" else CloudflareTest()
            threading.Thread(target=t.run, daemon=True).start()
            frame, nxt = 0, None
            while nxt is None:
                render(t, frame, engine)
                frame += 1
                k = wait_key(fd, 0.1)
                if k in (b"q", b"\x1b"):
                    t.abort()
                    return 0
                if t.phase in ("done", "error"):
                    if k == b"r":
                        nxt = engine
                    elif k == b"e":
                        nxt = "cloudflare" if engine == "ookla" else "ookla"
            if nxt != engine:
                engine = nxt
                save(ENGINE_FILE, engine)
    except KeyboardInterrupt:
        return 130
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old)
        sys.stdout.write("\033[?25h\033[?1049l")
        sys.stdout.flush()


if __name__ == "__main__":
    sys.exit(main())
RICE_EOF
chmod +x "$BIN/speedtest.py"
cat > "$BIN/waybar-theme-picker.py" <<'RICE_EOF'
#!/usr/bin/env python3
r"""Desktop Theme picker with a preview of every bar (GTK 4).

Run by waybar-theme.sh in place of its plain rofi list. Each row shows the
theme's name and a picture of its waybar (rendered in advance with demo data,
see niri-build/render-waybar-previews.py; the installers put the pictures in
~/.local/share/waybar-theme-previews/). Prints the chosen theme name.

Themes are grouped in categories - "Desktop Themes \ HANCORE" (the upstream
HANCORE-linux collection) and "Desktop Themes \ Custom" (the user's own). A
theme's category is the first line of themes/<name>/category; a theme without
that file is HANCORE. The picker opens on the category list (the active
theme's category highlighted); Esc (or Backspace in an empty filter) goes
back to it.

Keys: type to filter, Up/Down (or Tab) to move, Enter or double-click to
open/apply, Esc to go back / cancel.
Exit status: 0 chosen (name on stdout), 1 cancelled, 3 GTK unavailable
(waybar-theme.sh then falls back to rofi).

Usage: waybar-theme-picker.py --themes DIR --previews DIR [--active NAME]
"""
import argparse, os, re, sys

try:
    import gi
    gi.require_version("Gtk", "4.0")
    gi.require_version("Gdk", "4.0")
    from gi.repository import Gdk, Gio, GLib, Gtk
except (ImportError, ValueError):
    sys.exit(3)


def rofi_palette():
    """Colours from the active rofi theme, so the picker matches the rice."""
    pal = {"base": "#1e1e2e", "mantle": "#181825", "text": "#cdd6f4",
           "subtext": "#a6adc8", "accent": "#cba6f7", "surface0": "#313244"}
    try:
        s = open(os.path.expanduser("~/.config/rofi/current.rasi"), encoding="utf-8").read()
        for k in pal:
            m = re.search(r"\b%s:\s*(#[0-9a-fA-F]{6})" % k, s)
            if m:
                pal[k] = m.group(1)
    except OSError:
        pass
    return pal


CSS = """
window, window label { background: %(base)s; color: %(text)s; }
window label { background: transparent; }
entry { background: %(mantle)s; color: %(text)s; border: none; border-radius: 14px;
        padding: 8px 12px; margin: 12px 12px 6px 12px; min-height: 24px; }
scrolledwindow, list { background: transparent; }
row { border-radius: 14px; padding: 8px 10px; margin: 2px 8px; background: transparent; }
row:selected { background: %(surface0)s; }
row:selected label.name { color: %(accent)s; }
.name { font-weight: bold; }
label.tag { color: %(subtext)s; }
label.hint { color: %(subtext)s; margin: 4px 14px 10px 14px; }
label.nopreview { color: %(subtext)s; font-style: italic; }
label.crumb { font-weight: bold; margin: 12px 14px 0 0; }
label.crumb-root { color: %(subtext)s; margin: 12px 0 0 14px; }
label.empty { color: %(subtext)s; margin: 40px; }
label.count { color: %(subtext)s; }
row.category { padding: 14px 14px; }
"""


ROW_WIDTH = 1220   # window 1280 minus row padding

ROOT = "Desktop Themes"
# Always listed, in this order (even while empty); any other category
# name found in a marker file is listed after them.
CATEGORIES = ("HANCORE", "Japan", "Soft", "Custom")
CATEGORY_INFO = {
    "HANCORE": "The original HANCORE-linux waybar theme collection",
    "Japan": "Bars inspired by places in Japan, Tokyo to Okinawa",
    "Soft": "Soft, tactile bars with raised cards and one orange accent, light and dark",
    "Custom": "Your own themes",
}
EMPTY_CUSTOM = ("No custom themes yet.\n\nA theme is listed here when its folder "
                "~/.config/waybar/themes/<name>/ holds a file named \"category\" "
                "with the word Custom in it.")


def theme_category(themes_dir, name):
    try:
        with open(os.path.join(themes_dir, name, "category"), encoding="utf-8") as f:
            cat = f.readline().strip()
    except OSError:
        return CATEGORIES[0]
    # match the known names case-insensitively ("custom" -> "Custom")
    for c in CATEGORIES:
        if cat.lower() == c.lower():
            return c
    return cat or CATEGORIES[0]


class Picker(Gtk.ApplicationWindow):
    def __init__(self, app, args):
        super().__init__(application=app, title="Desktop Theme")
        self.args, self.result = args, None
        self.set_default_size(1280, 760)
        names = sorted(n for n in os.listdir(args.themes)
                       if os.path.isfile(os.path.join(args.themes, n, "config.jsonc")))
        self.cat_of = {n: theme_category(args.themes, n) for n in names}
        found = set(self.cat_of.values())
        self.categories = list(CATEGORIES) + sorted(found - set(CATEGORIES))
        self.category = None              # None = the category list is showing

        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        crumbs = Gtk.Box()
        self.crumb_root = Gtk.Label(label=ROOT, xalign=0)
        self.crumb_root.add_css_class("crumb-root")
        self.crumb = Gtk.Label(xalign=0)
        self.crumb.add_css_class("crumb")
        crumbs.append(self.crumb_root)
        crumbs.append(self.crumb)
        box.append(crumbs)
        self.search = Gtk.SearchEntry()
        self.search.connect("search-changed", lambda *_: self.refilter())
        self.search.connect("activate", lambda *_: self.choose_selected())
        box.append(self.search)

        # page 1: the categories
        self.cats = Gtk.ListBox(selection_mode=Gtk.SelectionMode.BROWSE)
        self.cats.connect("row-activated", lambda _l, row: self.open_category(row.name))
        for c in self.categories:
            self.cats.append(self.make_category_row(c, sum(1 for v in self.cat_of.values() if v == c)))
        # page 2: the themes of one category
        self.list = Gtk.ListBox(selection_mode=Gtk.SelectionMode.BROWSE)
        self.list.set_filter_func(self.filter_row)
        self.list.connect("row-activated", lambda _l, row: self.choose(row.name))
        self.empty = Gtk.Label(wrap=True, justify=Gtk.Justification.CENTER)
        self.empty.add_css_class("empty")
        self.list.set_placeholder(self.empty)
        sw = Gtk.ScrolledWindow(vexpand=True, hscrollbar_policy=Gtk.PolicyType.NEVER)
        sw.set_child(self.list)
        self.stack = Gtk.Stack(vexpand=True)
        self.stack.add_named(self.cats, "categories")
        self.stack.add_named(sw, "themes")
        box.append(self.stack)
        self.hint = Gtk.Label(xalign=0)
        self.hint.add_css_class("hint")
        box.append(self.hint)
        self.set_child(box)

        active_row = None
        for n in names:
            row = self.make_row(n)
            self.list.append(row)
            if n == args.active:
                active_row = row
        self.sw = sw
        self._tries = 0

        keys = Gtk.EventControllerKey()
        keys.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)
        keys.connect("key-pressed", self.on_key)
        self.add_controller(keys)

        # always start on the category list, with the active theme's
        # category highlighted; opening it then highlights the active theme
        self.active_row = active_row
        self.show_categories(highlight=self.cat_of.get(args.active))

    def make_category_row(self, cat, count):
        row = Gtk.ListBoxRow()
        row.name = cat
        row.add_css_class("category")
        v = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        head = Gtk.Box(spacing=10)
        lab = Gtk.Label(label=cat, xalign=0)
        lab.add_css_class("name")
        head.append(lab)
        cnt = Gtk.Label(label="%d theme%s" % (count, "" if count == 1 else "s"))
        cnt.add_css_class("count")
        head.append(cnt)
        if self.args.active and self.cat_of.get(self.args.active) == cat:
            tag = Gtk.Label(label="● current")
            tag.add_css_class("tag")
            head.append(tag)
        v.append(head)
        info = CATEGORY_INFO.get(cat)
        if info:
            sub = Gtk.Label(label=info, xalign=0)
            sub.add_css_class("tag")
            v.append(sub)
        row.set_child(v)
        return row

    def show_categories(self, highlight=None):
        prev = self.category or highlight
        self.category = None
        self.crumb_root.set_label(ROOT)
        self.crumb.set_label("")
        self.search.set_visible(False)
        self.stack.set_visible_child_name("categories")
        self.hint.set_label("Enter open  ·  Esc cancel")
        i, target = 0, None
        while (r := self.cats.get_row_at_index(i)) is not None:
            if r.name == prev or (prev is None and target is None):
                target = r
            i += 1
        if target is not None:
            self.cats.select_row(target)
            target.grab_focus()

    def open_category(self, cat, select=None):
        self.category = cat
        self.crumb_root.set_label(ROOT + "  \\  ")
        self.crumb.set_label(cat)
        self.search.set_text("")
        self.search.set_placeholder_text("%s \\ %s - type to filter" % (ROOT, cat))
        self.search.set_visible(True)
        self.empty.set_label(EMPTY_CUSTOM if cat == "Custom" else "No themes in %s." % cat)
        self.stack.set_visible_child_name("themes")
        self.hint.set_label("Enter apply  ·  Esc back  ·  previews use demo data")
        self.list.invalidate_filter()
        rows = self.visible_rows()
        select = select or self.active_row
        first = select if select in rows else (rows[0] if rows else None)
        if first is not None:
            self.list.select_row(first)
            # Rows have no size until the window is laid out: retry until the
            # list has a height, then centre the current theme.
            self._tries = 0
            GLib.timeout_add(50, self.initial_scroll, first)
        else:
            self.sw.get_vadjustment().set_value(0)
        self.search.grab_focus()

    def make_row(self, name):
        row = Gtk.ListBoxRow()
        row.name = name
        v = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        head = Gtk.Box(spacing=10)
        lab = Gtk.Label(label=name, xalign=0)
        lab.add_css_class("name")
        head.append(lab)
        if name == self.args.active:
            tag = Gtk.Label(label="● current")
            tag.add_css_class("tag")
            head.append(tag)
        v.append(head)
        png = os.path.join(self.args.previews, name + ".png")
        if os.path.isfile(png):
            tex = Gdk.Texture.new_from_file(Gio.File.new_for_path(png))
            pic = Gtk.Picture.new_for_paintable(tex)
            pic.set_can_shrink(True)
            pic.set_content_fit(Gtk.ContentFit.CONTAIN)
            pic.set_halign(Gtk.Align.START)
            w, h = tex.get_width(), tex.get_height()
            if h > w:                                   # a left/right (vertical) bar
                pic.set_size_request(round(w * 260 / h), 260)
                tag = Gtk.Label(label="vertical bar")
                tag.add_css_class("tag")
                head.append(tag)
            else:                                       # scale to the row width
                rw = ROW_WIDTH
                pic.set_size_request(min(w, rw), round(h * min(1.0, rw / w)))
            v.append(pic)
        else:
            none = Gtk.Label(label="no preview", xalign=0)
            none.add_css_class("nopreview")
            v.append(none)
        row.set_child(v)
        return row

    def filter_row(self, row):
        if self.cat_of.get(row.name) != self.category:
            return False
        q = self.search.get_text().strip().lower()
        return not q or q in row.name.lower()

    def refilter(self):
        self.list.invalidate_filter()
        sel = self.list.get_selected_row()
        if sel is None or not sel.get_child_visible() or not self.filter_row(sel):
            self.move(0, from_top=True)

    def visible_rows(self):
        rows, i = [], 0
        while (r := self.list.get_row_at_index(i)) is not None:
            if self.filter_row(r):
                rows.append(r)
            i += 1
        return rows

    def move(self, step, from_top=False):
        rows = self.visible_rows()
        if not rows:
            return
        sel = self.list.get_selected_row()
        if from_top or sel not in rows:
            target = rows[0]
        else:
            target = rows[max(0, min(len(rows) - 1, rows.index(sel) + step))]
        self.list.select_row(target)
        self.scroll_to(target)

    def initial_scroll(self, row):
        adj = self.sw.get_vadjustment()
        self._tries += 1
        if adj.get_upper() <= adj.get_page_size() and self._tries < 60:
            return True                       # not laid out yet (or no scrolling needed)
        ok, b = row.compute_bounds(self.list)
        if ok:
            adj.set_value(max(0, b.get_y() + b.get_height() / 2 - adj.get_page_size() / 2))
        return False

    def scroll_to(self, row):
        ok, b = row.compute_bounds(self.list)
        if ok:
            adj = self.sw.get_vadjustment()
            top, bottom = b.get_y(), b.get_y() + b.get_height()
            if top < adj.get_value():
                adj.set_value(top)
            elif bottom > adj.get_value() + adj.get_page_size():
                adj.set_value(bottom - adj.get_page_size())
        return False

    def on_key(self, _c, keyval, _code, state):
        k = Gdk.keyval_name(keyval)
        if self.category is None:             # category list: let it navigate
            if k == "Escape":
                self.close(); return True
            if k in ("Right", "Tab", "Return", "KP_Enter"):
                sel = self.cats.get_selected_row()
                if sel is not None:
                    self.open_category(sel.name)
                return True
            if k in ("Up", "Down", "ISO_Left_Tab"):
                sel = self.cats.get_selected_row()
                i = sel.get_index() if sel is not None else 0
                i += 1 if k == "Down" else -1
                row = self.cats.get_row_at_index(max(0, min(len(self.categories) - 1, i)))
                if row is not None:
                    self.cats.select_row(row)
                return True
            return False
        if k == "Escape" or (k == "BackSpace" and not self.search.get_text()):
            self.show_categories(); return True
        if k in ("Down", "Tab"):
            self.move(1); return True
        if k in ("Up", "ISO_Left_Tab"):
            self.move(-1); return True
        if k in ("Page_Down", "Page_Up"):
            self.move(5 if k == "Page_Down" else -5); return True
        if k in ("Return", "KP_Enter"):
            self.choose_selected(); return True
        return False

    def choose_selected(self):
        sel = self.list.get_selected_row()
        if sel is not None and self.filter_row(sel):
            self.choose(sel.name)

    def choose(self, name):
        self.result = name
        self.close()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--themes", default=os.path.expanduser("~/.config/waybar/themes"))
    ap.add_argument("--previews", default=os.path.expanduser("~/.local/share/waybar-theme-previews"))
    ap.add_argument("--active", default="")
    args = ap.parse_args()
    if not Gtk.init_check():
        sys.exit(3)
    pal = rofi_palette()
    prov = Gtk.CssProvider()
    css = CSS % pal
    if hasattr(prov, "load_from_string"):       # GTK >= 4.12
        prov.load_from_string(css)
    else:
        prov.load_from_data(css, -1)
    Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), prov,
                                              Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
    # The window's Wayland app-id: niri/sway float and size it by this.
    app = Gtk.Application(application_id="rice.ThemePicker",
                          flags=Gio.ApplicationFlags.NON_UNIQUE)
    state = {}
    def on_activate(a):
        state["win"] = Picker(a, args)
        state["win"].present()
    app.connect("activate", on_activate)
    app.run([])
    win = state.get("win")
    if win and win.result:
        print(win.result)
        sys.exit(0)
    sys.exit(1)


if __name__ == "__main__":
    main()
RICE_EOF
chmod +x "$BIN/waybar-theme-picker.py"

cat > "$BIN/waybar-clock.py" <<'RICE_EOF'
#!/usr/bin/env python3
"""Clock text + month-calendar tooltip for themes whose clock is a custom
waybar module (custom/clock) rather than waybar's built-in clock.

The built-in clock gets its calendar tooltip from {calendar}; a custom
module only shows what its exec prints, so these themes had a bare time
with no calendar on hover. hancore-theme-gen.py points their custom/clock
at this script with the theme's own date format, keeping the text exactly
as before (including the lower-casing some themes do with `tr`).

Usage: waybar-clock.py --format '%H:%M - %A, %b %d' [--lower]
Prints one waybar JSON line: {"text": ..., "tooltip": <calendar markup>}.
Calendar colours follow the active theme (~/.config/waybar/palette.css).
"""
import argparse, calendar, datetime, html, json, os, re


def palette():
    pal = {"accent": "#cba6f7", "foreground": "#cdd6f4", "border-inactive": "#6c7086"}
    try:
        s = open(os.path.expanduser("~/.config/waybar/palette.css"), encoding="utf-8").read()
        for k in pal:
            m = re.search(r"@define-color\s+%s\s+(#[0-9a-fA-F]{6})" % re.escape(k), s)
            if m:
                pal[k] = m.group(1)
    except OSError:
        pass
    return pal


def month_markup(today, pal):
    cal = calendar.Calendar(firstweekday=0)          # weeks start on Monday
    title = today.strftime("%B %Y")
    lines = ["<span color='%s'><b>%s</b></span>" % (pal["accent"], html.escape(title.center(20)))]
    days = " ".join(calendar.day_abbr[(i) % 7][:2] for i in range(7))
    lines.append("<span color='%s'><b>%s</b></span>" % (pal["border-inactive"], days))
    for week in cal.monthdayscalendar(today.year, today.month):
        cells = []
        for d in week:
            if d == 0:
                cells.append("  ")
            elif d == today.day:
                cells.append("<span color='%s'><b><u>%2d</u></b></span>" % (pal["accent"], d))
            else:
                cells.append("%2d" % d)
        lines.append(" ".join(cells))
    return "<span font_family='monospace'>%s</span>" % "\n".join(lines)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--format", default="%H:%M")
    ap.add_argument("--lower", action="store_true")
    a = ap.parse_args()
    now = datetime.datetime.now()
    text = now.strftime(a.format)
    if a.lower:
        text = text.lower()
    print(json.dumps({"text": text, "tooltip": month_markup(now.date(), palette()),
                      "class": "clock"}, ensure_ascii=False), flush=True)


if __name__ == "__main__":
    main()
RICE_EOF
chmod +x "$BIN/waybar-clock.py"
cat > "$BIN/set-window-opacity.sh" <<'RICE_EOF'
#!/usr/bin/env bash
# Set global window transparency for the sway rice. Rewrites the catch-all
# `for_window [app_id|class=".*"] opacity` lines in ~/.config/sway/config so the
# value persists, and applies it live to every open window via swaymsg criteria.
# No `swaymsg reload` is issued on purpose - reload re-runs the exec_always lines
# (waybar, swaybg, swayidle) and would flash the bar/wallpaper. Existing windows
# update instantly; windows opened later in THIS session keep the previous value
# until the next sway restart, after which everything is uniform again.
# Reachable from the App Menu ("Set Window Transparency") and bindable directly.
#   set-window-opacity.sh            # rofi picker
#   set-window-opacity.sh <percent>  # set directly, no prompt (100 = opaque)
set -u
export PATH="$HOME/.local/bin:$PATH"

CONF="${XDG_CONFIG_HOME:-$HOME/.config}/sway/config"
ROFI_THEME="$HOME/.config/rofi/current.rasi"

[ -r "$CONF" ] || { notify-send "Window opacity" "sway config not found" 2>/dev/null; exit 1; }

# Current opacity (default 1.00 if no line yet) -> percent for the prompt hint.
cur_dec=$(grep -oE 'for_window \[app_id="\.\*"\] opacity [0-9.]+' "$CONF" \
            | grep -oE '[0-9.]+$' | head -n1)
[ -z "$cur_dec" ] && cur_dec=1.0
cur_pct=$(awk "BEGIN{printf \"%d\", ($cur_dec*100)+0.5}")

sanitize_pct() {
  local v; v=$(printf '%s' "$1" | tr -dc '0-9' | head -c 3)
  [ -z "$v" ] && { printf ''; return; }
  v=$((10#$v)); [ "$v" -gt 100 ] && v=100; printf '%s' "$v"
}

if [ "$#" -ge 1 ]; then
  pct=$(sanitize_pct "$1")
  [ -z "$pct" ] && { echo "usage: $(basename "$0") <percent 0-100>  (100 = opaque)" >&2; exit 1; }
else
  OPTS=$'  100%  (opaque / off)\n  98%\n  95%\n  92%\n  90%\n  85%\n  80%\n  Custom…'
  CHOSEN=$(printf '%b' "$OPTS" | rofi -dmenu -i -p "Window opacity" \
            -mesg "Transparency applied to every window. Currently: ${cur_pct}% (100 = opaque)." \
            -theme "$ROFI_THEME")
  [ -z "$CHOSEN" ] && exit 0
  case "$CHOSEN" in
    *"Custom"*)
      raw=$(printf '' | rofi -dmenu -p "Opacity % (0-100)" -theme "$ROFI_THEME")
      pct=$(sanitize_pct "$raw")
      [ -z "$pct" ] && exit 0
      ;;
    *) pct=$(sanitize_pct "$CHOSEN") ;;
  esac
fi

dec=$(awk "BEGIN{printf \"%.2f\", $pct/100}")

# Persist to the config (both matchers) for future sessions / new windows.
if grep -qE 'for_window \[(app_id|class)="\.\*"\] opacity [0-9.]+' "$CONF"; then
  tmp=$(mktemp) || exit 1
  sed -E 's|(for_window \[(app_id|class)="\.\*"\] opacity )[0-9.]+|\1'"$dec"'|' "$CONF" > "$tmp"
  cat "$tmp" > "$CONF"   # in-place rewrite (cp is aliased to cp -i)
  rm -f "$tmp"
fi

# Apply to every currently-open window right now (no reload, so no bar flash).
swaymsg "[app_id=\".*\"] opacity $dec" >/dev/null 2>&1 || true
swaymsg "[class=\".*\"] opacity $dec" >/dev/null 2>&1 || true
# Re-assert the opaque exclusions: Chromium/Electron apps (VSCode, Vivaldi) paint
# an opaque buffer, so the blanket apply above only tints them (accent/pink wash).
# Keep this list in sync with the `opacity 1.0` for_window rules in the config.
swaymsg '[app_id="^(com\.microsoft\.VSCode|vivaldi.*)$"] opacity 1.0' >/dev/null 2>&1 || true
swaymsg '[class="^([Cc]ode|[Vv]ivaldi.*)$"] opacity 1.0' >/dev/null 2>&1 || true

notify-send -h string:x-dunst-stack-tag:opacity \
  "Window opacity" "Set to ${pct}% (100 = opaque)" 2>/dev/null || true
RICE_EOF
chmod +x "$BIN/set-window-opacity.sh"
cat > "$BIN/wallpaper-picker.sh" <<'RICE_EOF'
#!/usr/bin/env bash
# Rofi-based wallpaper picker. Lists images from
# the usual wallpaper dirs, sets the pick with swaybg, and saves the path so
# swaybg-restore.sh brings it back on the next login/reload. If azote (the
# Wayland-native nitrogen equivalent) is installed, prefer its GUI instead.
set -uo pipefail

if command -v azote >/dev/null 2>&1; then
  exec azote
fi

DIRS=(
  "$HOME/Pictures/wallpapers"
  "$HOME/Pictures/gh0stzk-wallpapers"
  "$HOME/.config/sway"
  "$HOME/Pictures"
)
SAVED="$HOME/.config/sway/wallpaper-saved"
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
RICE_EOF
chmod +x "$BIN/wallpaper-picker.sh"

# swaybg handles the wallpaper: swaybg-restore.sh fills every connected
# output with the saved pick, so there's no per-monitor tiling logic to
# write here. See section 12 for the initial wallpaper seed.

# autorandr's postswitch hook fires on every profile change (monitor plugged/
# unplugged/reconfigured) - re-run polybar and re-restore the wallpaper so
# both follow the new output layout instead of staying stuck on the old one.
mkdir -p "$CONF/autorandr"

# ----------------------------------------------------------------------------
# 6c. polybar bluetooth widget + blueman-applet guard
# ----------------------------------------------------------------------------
log "Writing polybar bluetooth helper script..."
cat > "$BIN/polybar-bluetooth.sh" <<'EOF'
#!/usr/bin/env bash
# polybar custom/script module: prints bluetooth adapter power state.
# Reads the adapter's "Powered" D-Bus property directly via busctl instead
# of shelling out to bluetoothctl's interactive client. busctl resolves in
# single-digit-to-low-double-digit milliseconds whether bluez is registered
# yet or not (confirmed live: ~10-35ms either way, success or clean
# failure) - bluetoothctl's own startup is comparatively slow, and right
# after boot/login, while bluetoothd's D-Bus service is still registering,
# it was occasionally slow enough to wedge polybar's custom/script
# executor: the widget then stayed permanently blank until a manual
# polybar reload kicked its refresh timer back into life, since nothing
# else re-triggers a wedged executor. Wrapping the old bluetoothctl call in
# a `timeout` only bounded the hang, it didn't stop the executor from
# getting stuck on a slow tick - going straight to a fast, fail-clean
# D-Bus read avoids that class of bug instead of papering over it.
STATE="off"
adapter=$(busctl tree org.bluez --list 2>/dev/null | grep -m1 '^/org/bluez/hci[0-9]*$')
if [ -n "$adapter" ] && busctl get-property org.bluez "$adapter" org.bluez.Adapter1 Powered 2>/dev/null | grep -q "true"; then
  STATE="on"
fi
printf '  @@ICO_BT@@ %s ' "$STATE"
EOF
chmod +x "$BIN/polybar-bluetooth.sh"
sed -i "s/@@ICO_BT@@/$ICO_BT/" "$BIN/polybar-bluetooth.sh"

log "Writing blueman-applet guard script..."
cat > "$BIN/blueman-applet-guard.sh" <<'EOF'
#!/usr/bin/env bash
# blueman-manager (opened via the polybar bluetooth widget's click action)
# unconditionally auto-spawns blueman-applet as its own backend on open -
# there's no flag to stop this, and it's what puts the redundant bluetooth
# tray icon right back after we deliberately disabled its autostart entry.
# Reap it if it ever reappears instead of fighting blueman's own code.
while true; do
  pkill -x blueman-applet 2>/dev/null
  sleep 3
done
EOF
chmod +x "$BIN/blueman-applet-guard.sh"

log "Writing caffeine (idle/sleep inhibitor) toggle + polybar widget scripts..."
cat > "$BIN/caffeine-toggle.sh" <<'EOF'
#!/usr/bin/env bash
# "Caffeine" toggle - no packaged equivalent exists for this distro (neither dnf
# nor Flathub carry one), so this is a small hand-rolled stand-in for the
# classic GNOME Caffeine extension: click to inhibit screen-blank/lock/sleep,
# click again to release. Nothing changes system-wide while it's off.
#
# Two things happen while active:
#   1. swayidle is stopped entirely, so no idle timeout can blank/lock the
#      display while caffeinated.
#   2. A backgrounded `systemd-inhibit` holds idle/sleep/lid-switch locks so
#      systemd-logind won't suspend even on lid close, matching what the
#      screensaver-based inhibition alone wouldn't cover.
PIDFILE="${XDG_RUNTIME_DIR:-/tmp}/caffeine.pid"
# Toggling OFF must restore the real idle lock/DPMS timing, not a stale
# default: swayidle-launch.sh re-arms exactly what a fresh login gets.

if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  kill "$(cat "$PIDFILE")" 2>/dev/null
  rm -f "$PIDFILE"
  # restart swayidle to restore idle lock/DPMS timers
  "$HOME/.local/bin/swayidle-launch.sh" >/dev/null 2>&1 &
  disown 2>/dev/null || true
  notify-send -h string:x-dunst-stack-tag:caffeine "Caffeine: off" "Screen lock/sleep restored"
else
  # stop swayidle entirely so nothing blanks/locks while caffeinated
  pkill -x swayidle 2>/dev/null || true
  systemd-inhibit --what=idle:sleep:handle-lid-switch --who="sway-caffeine" \
      --why="User requested via caffeine-toggle.sh" --mode=block \
      sleep infinity &
  disown
  echo "$!" > "$PIDFILE"
  notify-send -h string:x-dunst-stack-tag:caffeine "Caffeine: on" "Screen lock/sleep inhibited until toggled off"
fi
EOF
chmod +x "$BIN/caffeine-toggle.sh"
cat > "$BIN/caffeine-state.sh" <<'EOF'
#!/usr/bin/env bash
# Waybar custom/caffeine widget backend: reports the rice's caffeine state
# (Mod+C / ~/.local/bin/caffeine-toggle.sh) as waybar JSON, so the bar icon
# reflects the toggle however it was triggered - by the keybind, by clicking
# the widget (which runs the same toggle script), or by anything else. This
# replaces the native idle_inhibitor module, which was an independent
# Wayland inhibitor that never showed caffeine's actual state.
PIDFILE="${XDG_RUNTIME_DIR:-/tmp}/caffeine.pid"
if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  printf '{"text":"󰛨","class":"activated","tooltip":"Caffeine: ON - screen lock/sleep inhibited (click or Mod+C to release)"}\n'
else
  printf '{"text":"󰛩","class":"deactivated","tooltip":"Caffeine: OFF (click or Mod+C to stay awake)"}\n'
fi
EOF
chmod +x "$BIN/caffeine-state.sh"

cat > "$BIN/polybar-caffeine.sh" <<'EOF'
#!/usr/bin/env bash
# polybar custom/script module: prints caffeine (idle/sleep inhibit) state.
PIDFILE="${XDG_RUNTIME_DIR:-/tmp}/caffeine.pid"
if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  STATE="on"
else
  STATE="off"
fi
printf '  @@ICO_COFFEE@@ %s ' "$STATE"
EOF
chmod +x "$BIN/polybar-caffeine.sh"
sed -i "s/@@ICO_COFFEE@@/$ICO_COFFEE/" "$BIN/polybar-caffeine.sh"

log "Writing polybar media-control widget script..."
cat > "$BIN/polybar-media.sh" <<'EOF'
#!/usr/bin/env bash
# polybar custom/script module: playerctl-based media control (prev/play-pause/next).
# Empty output entirely when no MPRIS player is active/found - the module then
# takes no bar space at all, matching the wired/wireless network widgets' own
# hide-when-idle behavior (format-disconnected left blank) rather than showing
# dead controls with nothing to control. Three separately-clickable icons in
# one label via inline %{A...} action tags, the same technique already used
# for the wifi widget's click-to-open/toggle actions (module-level
# click-left/right only gives two click zones total, not three independently
# positioned ones). Every literal % below is doubled (%%) because this is a
# printf format string - printf treats a bare % as its own format specifier,
# which collides with polybar's own %{...} action-tag syntax otherwise.
status=$(playerctl status 2>/dev/null)
[ -z "$status" ] && exit 0

if [ "$status" = "Playing" ]; then
  icon=""
else
  icon=""
fi

printf ' %s ' "$icon"
EOF
chmod +x "$BIN/polybar-media.sh"

log "Writing polybar boxed-media-control widget script..."
cat > "$BIN/polybar-media-boxed.sh" <<'EOF'
#!/usr/bin/env bash
# Same icon logic as polybar-media.sh, but WITHOUT inline per-icon %{A...}
# action tags. Needed by themes (Brenda) that put a shared format-background
# behind this module: polybar renders a fragmented, broken-looking
# background behind a label containing multiple action-tag regions instead
# of one continuous chip (confirmed live - a real polybar quirk, not a
# config mistake). The 3 actions move to the module's own click-left/
# click-middle/click-right instead of 3 separately-clickable icon
# positions - same 3 actions, triggered by mouse button instead of X
# position within the label.
status=$(playerctl status 2>/dev/null)
[ -z "$status" ] && exit 0

if [ "$status" = "Playing" ]; then
  icon=""
else
  icon=""
fi

printf '   %s   ' "$icon"
EOF
chmod +x "$BIN/polybar-media-boxed.sh"

log "Writing polybar cliamp-running-state widget script..."
cat > "$BIN/polybar-cliamp.sh" <<'EOF'
#!/usr/bin/env bash
# polybar custom/script module: prints a note icon whose state text changes
# with whether cliamp (this rice's music player) is currently running -
# same on/off-text convention as polybar-caffeine.sh/polybar-bluetooth.sh.
# Unlike polybar-media.sh (empty whenever no MPRIS player is registered,
# i.e. also empty while cliamp is scratchpad-hidden with nothing loaded),
# this stays visible any time the cliamp process exists at all - a
# constant glance/launch point back to it regardless of playback state or
# whether its window is currently shown or hidden (see cliamp-toggle.sh).
# No leading/trailing padding beyond one space around the icon - the
# "dots" separator module already carries its own space on each side,
# so extra padding here just doubled up the gap around this widget
# specifically (confirmed live, then tightened).
if pgrep -x cliamp >/dev/null; then
  STATE="on"
else
  STATE="off"
fi
printf ' %s' "$STATE"
EOF
chmod +x "$BIN/polybar-cliamp.sh"

log "Writing polybar software-updates widget script..."
cat > "$BIN/polybar-updates.sh" <<'EOF'
#!/usr/bin/env bash
# polybar custom/script module (tail=true): shows a count of pending dnf
# package updates, including "0" when there are none - always visible
# rather than hiding when idle, unlike the media/network widgets elsewhere
# in this rice. Loops and sleeps internally instead of relying on polybar's
# own `interval` scheduling for a script this infrequent - confirmed
# empirically (clean restart, no stale process) that polybar does NOT
# execute an interval-based custom/script's first run immediately at bar
# startup the way it does for short-interval widgets elsewhere in this
# rice; with a large interval (900s) nothing appeared for the full 15
# minutes. tail=true hands timing control to the script itself instead:
# check immediately on startup, print, sleep, repeat - polybar just
# displays whatever line the script most recently printed.
#
# Counts only real "name.arch  version  repo" lines - dnf's own "Upgrades"
# section header would otherwise be miscounted as one extra package by a
# naive line count. Relies on the distro's own dnf-makecache.timer (enabled by
# default) to keep repo metadata fresh in the background, so this just
# reads whatever that cache last had rather than forcing a slow network
# refresh itself.
while true; do
  count=$(timeout 10 dnf check-update -q 2>/dev/null | grep -cE '^\S+\.(x86_64|noarch|i686|aarch64|znver1|s390x|ppc64le)[[:space:]]')
  printf ' %s\n' "${count:-0}"
  sleep 900
done
EOF
chmod +x "$BIN/polybar-updates.sh"


log "Writing software-update.sh (dnf upgrade + reboot-required check)..."
cat > "$BIN/software-update.sh" <<'EOF'
#!/usr/bin/env bash
# Runs the actual dnf upgrade (same fully-interactive flow as before -
# dnf's own "Is this ok [y/N]:" prompt is untouched), then checks whether
# it left the system needing a reboot (kernel/glibc/systemd/etc. update)
# via dnf-utils' `needs-restarting -r` and offers to reboot right away.
# Exit code semantics are the inverse of a typical command: 1 means a
# reboot IS required, 0 means it's not (confirmed against the real tool,
# not assumed from the name) - this rice's polybar update-count widget
# only reports pending package counts, not reboot-required state, so
# without this the only other way to notice is by chance days later.
set -uo pipefail

# dnf5 only: a background updater (GNOME Software via dnf5daemon) may have
# downloaded updates and staged them as an offline "install on reboot"
# transaction. That conflicts with the online upgrade below - dnf warns it
# would be "invalidated" - and with two mechanisms fighting, the updates can
# stay perpetually un-applied, so the bar's update count never clears. Clear
# any stored offline transaction first so this online upgrade is the single
# source of truth. `dnf offline clean` is a safe no-op when nothing is staged.
if command -v dnf >/dev/null 2>&1 && dnf offline --help >/dev/null 2>&1; then
  st="$(sudo dnf offline status 2>/dev/null || true)"
  if [ -n "$st" ] && ! grep -qi 'no offline transaction' <<<"$st"; then
    echo "A background updater had staged updates for offline (reboot) install;"
    echo "clearing that so these updates apply online now..."
    sudo dnf offline clean >/dev/null 2>&1 || true
    echo
  fi
fi

sudo dnf upgrade

# Nudge the bar's update-count widget to re-check now, so the count drops
# to 0 the moment the upgrade finishes instead of staying stale until the
# widget's next 15-min poll. waybar's custom/update module listens on
# SIGRTMIN+9; harmless if waybar isn't running or nothing was installed.
pkill -RTMIN+9 waybar 2>/dev/null || true

echo
if needs-restarting -r >/dev/null 2>&1; then
  echo "No reboot required."
else
  echo "A reboot is required to finish applying these updates."
  read -r -p "Reboot now? [y/N] " reply
  case "$reply" in
    [yY]|[yY][eE][sS])
      systemctl reboot
      ;;
    *)
      echo "Not rebooting - remember to reboot later to finish applying updates."
      ;;
  esac
fi
read -r -p "Press Enter to close..." _
EOF
chmod +x "$BIN/software-update.sh"

log "Writing Do Not Disturb toggle + polybar widget scripts..."
cat > "$BIN/dnd-toggle.sh" <<'EOF'
#!/usr/bin/env bash
# Do Not Disturb toggle for dunst. Notify BEFORE pausing (a notification
# sent after wouldn't show - that's the whole point of pausing) rather than
# after, so the confirmation is actually visible either way.
#
# Calendar/task reminders go through dunst too (~/.local/bin/calendar-
# reminder-daemon.py fires them as regular notify-send notifications,
# replacing evolution-alarm-notify's own separate GTK popup window, which
# is disabled entirely) so dunst's own pause state is already the single
# thing that needs toggling - no separate gsettings flip needed anymore.
if [ "$(dunstctl is-paused)" = "true" ]; then
  dunstctl set-paused false
  notify-send -h string:x-dunst-stack-tag:dnd "Do Not Disturb: off" "Notifications resumed"
else
  notify-send -h string:x-dunst-stack-tag:dnd "Do Not Disturb: on" "Notifications silenced until toggled off"
  dunstctl set-paused true
fi
# Flip the waybar DND indicator (custom/notification-silencing-indicator
# listens on signal 10) the moment the state changes.
pkill -SIGRTMIN+10 waybar 2>/dev/null || true
EOF
chmod +x "$BIN/dnd-toggle.sh"

log "Writing waybar DND indicator widget script..."
cat > "$BIN/dnd-indicator.sh" <<'EOF'
#!/usr/bin/env bash
# Waybar custom/notification-silencing-indicator backend: reports dunst's
# pause state as waybar JSON so the bar always shows a small bell -
# normal text color while notifications flow, the theme accent while
# muted (Mod+N / dnd-toggle.sh), however the toggle was triggered -
# keybind, widget click, or a bare dunstctl. The themes' CSS (plus the
# installer-appended accent rule) paints .active.
if [ "$(dunstctl is-paused)" = "true" ]; then
  printf '{"text":"@@ICO_BELL@@","class":"active","tooltip":"Do Not Disturb: notifications muted (Mod+N or click to unmute)"}\n'
else
  printf '{"text":"@@ICO_BELL@@","class":"","tooltip":"Notifications: on (Mod+N or click to mute)"}\n'
fi
EOF
chmod +x "$BIN/dnd-indicator.sh"
sed -i "s/@@ICO_BELL@@/$ICO_BELL/" "$BIN/dnd-indicator.sh"

log "Writing Claude Code context meter backend..."
cat > "$BIN/claude-context.sh" <<'EOF'
#!/usr/bin/env bash
# Waybar custom/claude-context backend: how much of the Claude PLAN limits
# is used - the same two percentages as Settings > Usage: the 5-hour
# session window and the 7-day window, e.g. "58% · 86%".
#
# Source: Claude Desktop polls the server every ~15 min into
# ~/.config/Claude/plan-usage-history.json ("fh" = five-hour window, "sd" =
# seven days). It is the only local source with the real numbers (chat,
# Cowork and Claude Code together), and it only updates while the desktop
# app runs, so:
#   - a sample older than 45 min is marked with "~" ("~58% · ~86%");
#   - a window that must have reset since the sample shows "–" (5 h old for
#     the session window; past the weekly reset for the 7-day one, see
#     week-anchor below).
#
# Output: "CC <6-cell bar of the USED 5-hour window> 58% · 86%" in the
# v2.1-2 meters' style (10pt bar glyphs, gold filled / muted empty, red when
# a limit is close). With --percent: only "58% · 86%" (the Tokyo themes'
# pill). Classes, styled red by the theme's CSS, from a fresh sample only:
#   halfday   5-hour window >= 80% used
#   critical  either window >= 90% used
#
# Tooltip: both windows with the sample's age, then the context window of
# the current Claude Code session. "The current session" = the transcript
# with the NEWEST usage record among the most recently modified
# ~/.claude/projects/<project>/<uuid>.jsonl (mtime alone is not enough: the
# session picker touches old transcripts without appending records).
#
# Without any server sample (no Claude Desktop) the bar shows "-" and the
# tooltip falls back to token counts summed from this machine's Claude Code
# transcripts. Those are estimates: they miss chat and Cowork, and the caps
# are guesses. Optional one-line files in ~/.config/claude-context/:
#   week-anchor      "wednesday 06:00" - the weekly reset, local time (also
#                    used for the server sample; default: rolling 7 days)
#   halfday-anchors  "06:00 11:40"     - fallback half-day reset moments
#   weekly-limit, halfday-limit        - fallback token caps
#   <model>                            - context window size of that model,
#                    when the built-in map (opus 1M, others 200k) is wrong
#
# The heredoc below can't see "$1", so it goes in by environment.
export CLAUDE_CONTEXT_PERCENT=0
[ "${1:-}" = "--percent" ] && CLAUDE_CONTEXT_PERCENT=1
exec python3 - <<'PYEOF'
import datetime
import glob
import json
import os
import time

CELLS = 6
GOLD, RED, MUTED = "#f2b35c", "#eb6f92", "#6e6a86"
TAILS = (262144, 2097152, 16777216)  # grow the tail read until a
# usage record is found: the newest Claude Code versions append bulky
# non-usage records after each response (api-request, last-prompt,
# ai-title, ... - a single prompt's worth can exceed 256 KiB), so a
# fixed tail often lands past the last usage record and the meter
# would go blank mid-conversation.
WEEK_TTL = 3600
HALFDAY_TTL = 600
CONF_DIR = os.path.expanduser("~/.config/claude-context")
WEEK_CACHE = os.path.expanduser("~/.cache/claude-context/weekly.json")
HALFDAY_CACHE = os.path.expanduser("~/.cache/claude-context/halfday.json")
HALFDAY_ANCHORS = "06:00 11:40"
PLAN_CACHE = os.path.expanduser("~/.config/Claude/plan-usage-history.json")
PLAN_FRESH = 2700  # older server samples are marked "~" and never turn red
FIVE_HOURS = 5 * 3600
_WEEKDAYS = ("monday", "tuesday", "wednesday", "thursday", "friday",
             "saturday", "sunday")


def window_for(model):
    try:
        with open(os.path.join(CONF_DIR, model)) as f:
            return int(f.read().strip())
    except (OSError, ValueError):
        pass
    if model.startswith("claude-opus"):
        return 1000000
    if model.startswith(("claude-sonnet", "claude-haiku")):
        return 200000
    return 200000


def cap_from(name):
    """Optional token cap from ~/.config/claude-context/<name>."""
    try:
        with open(os.path.join(CONF_DIR, name)) as f:
            cap = int(f.read().strip())
            return cap if cap > 0 else None
    except (OSError, ValueError):
        return None


def week_window():
    """(label, local cutoff datetime) for the weekly usage window. With
    ~/.config/claude-context/week-anchor ("<weekday> HH:MM", local time,
    e.g. "wednesday 06:00") the window starts at the most recent
    occurrence of that moment - matching a plan that resets weekly on
    a fixed day. Without the file: a rolling last-7-days window."""
    try:
        with open(os.path.join(CONF_DIR, "week-anchor")) as f:
            spec = f.read().strip().lower()
    except OSError:
        spec = ""
    parts = spec.split()
    if len(parts) == 2:
        for i, name in enumerate(_WEEKDAYS):
            if name.startswith(parts[0][:3]):
                hhmm = parts[1].split(":")
                try:
                    hour, minute = int(hhmm[0]), int(hhmm[1])
                except (ValueError, IndexError):
                    break
                now = datetime.datetime.now()
                start = (now - datetime.timedelta(
                    days=(now.weekday() - i) % 7)).replace(
                    hour=hour, minute=minute, second=0, microsecond=0)
                if start > now:
                    start -= datetime.timedelta(days=7)
                return "week (%s %02d:%02d)" % (parts[0][:3], hour, minute), start
    return "week (7d)", datetime.datetime.now() - datetime.timedelta(days=7)


def halfday_window():
    """(label, local start datetime) for the half-day quota window.
    ~/.config/claude-context/halfday-anchors holds the reset moments
    ("HH:MM HH:MM ...", local time; default "06:00 11:40"). The window
    starts at the most recent moment that has already passed today -
    or at the latest moment yesterday when now is before all of them
    (e.g. 03:00 before a 06:00 reset)."""
    try:
        with open(os.path.join(CONF_DIR, "halfday-anchors")) as f:
            spec = f.read().strip()
    except OSError:
        spec = HALFDAY_ANCHORS
    moments = []
    for part in spec.split():
        hhmm = part.split(":")
        try:
            moments.append((int(hhmm[0]), int(hhmm[1])))
        except (ValueError, IndexError):
            continue
    now = datetime.datetime.now()
    today = []
    for hour, minute in moments:
        try:
            today.append(now.replace(hour=hour, minute=minute,
                                     second=0, microsecond=0))
        except ValueError:
            continue
    if not today:
        return "", None
    past = [m for m in today if m <= now]
    start = max(past) if past else max(today) - datetime.timedelta(days=1)
    return "half-day (since %02d:%02d)" % (start.hour, start.minute), start


def scan_week(cutoff_utc):
    """Token totals since the window's cutoff, account-wide."""
    cutoff_epoch = datetime.datetime.strptime(
        cutoff_utc, "%Y-%m-%dT%H:%M:%S").replace(
            tzinfo=datetime.timezone.utc).timestamp()
    total = fresh = 0
    for path in glob.glob(os.path.expanduser("~/.claude/projects/*/*.jsonl")):
        try:
            if os.path.getmtime(path) < cutoff_epoch:
                continue  # untouched since the cutoff - nothing inside counts
            with open(path) as f:
                for line in f:
                    if '"usage"' not in line or '"timestamp"' not in line:
                        continue
                    try:
                        d = json.loads(line)
                    except ValueError:
                        continue
                    u = (d.get("message") or {}).get("usage")
                    if not u or (d.get("timestamp") or "")[:19] < cutoff_utc:
                        continue
                    # sidechain lines are subagent exchanges - weekly
                    # usage counts them too, so they stay in.
                    read = u.get("cache_read_input_tokens", 0)
                    made = (u.get("input_tokens", 0)
                            + u.get("cache_creation_input_tokens", 0)
                            + u.get("output_tokens", 0))
                    total += read + made
                    fresh += made
        except OSError:
            continue
    return total, fresh


def window_totals(label, cutoff_local, cache_path, ttl):
    """(label, total, fresh) for a usage window, cached per cutoff."""
    cutoff_utc = cutoff_local.astimezone(
        datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S")
    try:
        with open(cache_path) as f:
            cached = json.load(f)
        if (cached.get("cutoff") == cutoff_utc
                and time.time() - cached.get("computed", 0) < ttl):
            return label, cached["total"], cached["fresh"]
    except (OSError, ValueError, KeyError, TypeError):
        pass
    total, fresh = scan_week(cutoff_utc)
    try:
        os.makedirs(os.path.dirname(cache_path), exist_ok=True)
        tmp = cache_path + ".tmp." + str(os.getpid())
        with open(tmp, "w") as f:
            json.dump({"cutoff": cutoff_utc, "computed": time.time(),
                       "total": total, "fresh": fresh}, f)
        os.replace(tmp, cache_path)
    except OSError:
        pass
    return label, total, fresh


def plan_usage():
    """(fh_pct, sd_pct, sample age secs) from Claude Desktop's newest
    sample, or None. A percentage is None when its window must have
    reset since the sample was taken."""
    try:
        with open(PLAN_CACHE) as f:
            samples = json.load(f).get("samples") or []
        if not samples:
            return None
        s = samples[-1]
        u = s.get("u") or {}
        if u.get("fh") is None or u.get("sd") is None:
            return None
        taken = s["t"] / 1000.0
        fh, sd = int(u["fh"]), int(u["sd"])
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return None
    secs = max(0, time.time() - taken)
    if secs >= FIVE_HOURS:
        fh = None
    if taken < week_window()[1].timestamp():
        sd = None
    return fh, sd, secs


def fmt(n):
    if n >= 1000000000:
        return "%.1fB" % (n / 1000000000.0)
    if n >= 1000000:
        return "%.1fM" % (n / 1000000.0)
    if n >= 1000:
        return "%dk" % int(round(n / 1000.0))
    return str(n)


def age(secs):
    if secs < 60:
        return "%ds" % secs
    if secs < 3600:
        return "%dm" % (secs // 60)
    return "%dh" % (secs // 3600)


PERCENT = os.environ.get("CLAUDE_CONTEXT_PERCENT") == "1"


def emit(filled, colour, text, tooltip, css_class=""):
    if not PERCENT:
        text = "CC %s %s" % (bar(filled, colour), text)
    print(json.dumps({"text": text, "tooltip": tooltip, "class": css_class}))


def bar(filled, colour):
    return ("<span size='10pt' color='%s'>%s%s</span>"
            % (colour, "█" * filled, "░" * (CELLS - filled)))


def last_usage(path):
    """(model, used, record timestamp) of the newest non-sidechain
    usage record in the file's tail."""
    size = os.path.getsize(path)
    for tail in TAILS:
        with open(path, "rb") as f:
            f.seek(max(0, size - tail))
            chunk = f.read().decode("utf-8", errors="replace")
        lines = chunk.split("\n")
        if size > tail and lines:
            lines = lines[1:]  # drop the leading partial line
        for line in reversed(lines):
            if '"usage"' not in line:
                continue
            try:
                d = json.loads(line)
            except ValueError:
                continue
            # sidechain records are subagent exchanges: they never sat
            # in the main session's window, so skip them.
            if d.get("isSidechain"):
                continue
            msg = d.get("message") or {}
            usage = msg.get("usage")
            if not usage:
                continue
            used = (usage.get("input_tokens", 0)
                    + usage.get("cache_creation_input_tokens", 0)
                    + usage.get("cache_read_input_tokens", 0)
                    + usage.get("output_tokens", 0))
            return msg.get("model", ""), used, (d.get("timestamp") or "")
        if size <= tail:
            break  # whole file read - no point growing the window
    return "", 0, ""


def session_lines():
    """Tooltip lines about the current Claude Code session's context."""
    def mtime(p):
        try:
            return os.path.getmtime(p)
        except OSError:
            return 0
    # Newest usage record wins among the most recently modified files:
    # a merely-touched old transcript must not displace the live session.
    model, used, rec_ts, path = "", 0, "", None
    for cand in sorted(glob.glob(os.path.expanduser(
            "~/.claude/projects/*/*.jsonl")), key=mtime, reverse=True)[:8]:
        try:
            m, u, ts = last_usage(cand)
        except OSError:
            continue
        if m and ts > rec_ts:
            model, used, rec_ts, path = m, u, ts, cand
    if not model:
        return ["Claude Code: no session with a response yet"]
    window = window_for(model)
    left = max(0, window - used)
    project = os.path.basename(os.path.dirname(path)).lstrip("-")
    # Idle time from the usage record itself: a picker-touch would make
    # the file look minutes fresh while the record is weeks old.
    try:
        mt = datetime.datetime.fromisoformat(
            rec_ts.replace("Z", "+00:00")).timestamp()
    except ValueError:
        mt = mtime(path)
    return ["Claude Code context: %d%% left" % round(100.0 * left / window),
            "%s used of %s - %s left" % (fmt(used), fmt(window), fmt(left)),
            "model: %s" % model,
            "%s - idle %s" % (project, age(max(0, time.time() - mt)))]


def estimate_lines():
    """Fallback tooltip lines, summed from this machine's transcripts."""
    out = ["No plan usage found (Claude Desktop writes it).",
           "Estimates from this machine's Claude Code only:"]
    for (label, start), cache, ttl, cap_name in (
            (halfday_window(), HALFDAY_CACHE, HALFDAY_TTL, "halfday-limit"),
            (week_window(), WEEK_CACHE, WEEK_TTL, "weekly-limit")):
        if not label:
            continue
        _, total, fresh = window_totals(label, start, cache, ttl)
        cap = cap_from(cap_name)
        if cap:
            out.append("%s: %s of %s cap (%.0f%% used)"
                       % (label, fmt(total), fmt(cap), 100.0 * total / cap))
        else:
            out.append("%s: %s tokens - %s fresh"
                       % (label, fmt(total), fmt(fresh)))
    return out


def pct(value, mark=""):
    return "–" if value is None else "%s%d%%" % (mark, value)


plan = plan_usage()
if plan:
    fh, sd, secs = plan
    is_fresh = secs < PLAN_FRESH
    classes = []
    if is_fresh and max(fh or 0, sd or 0) >= 90:
        classes.append("critical")
    if is_fresh and (fh or 0) >= 80:
        classes.append("halfday")
    mark = "" if is_fresh else "~"
    usage = ["Claude plan usage (all apps)",
             "5-hour session: %s" % ("reset since the last update"
                                     if fh is None else "%d%% used" % fh),
             "7 days: %s" % ("reset since the last update"
                             if sd is None else "%d%% used" % sd),
             "updated %s ago%s" % (age(secs), "" if is_fresh else
                                   " - open Claude Desktop to refresh")]
    emit(min(CELLS, max(0, round((fh or 0) / 100.0 * CELLS))),
         RED if classes else GOLD,
         "%s · %s" % (pct(fh, mark), pct(sd, mark)),
         "\n".join(usage + [""] + session_lines()), " ".join(classes))
else:
    emit(0, MUTED, "-", "\n".join(estimate_lines() + [""] + session_lines()))
PYEOF
EOF
chmod +x "$BIN/claude-context.sh"

cat > "$BIN/wifi-toggle.sh" <<'EOF'
#!/usr/bin/env bash
# Wifi radio on/off toggle for the network-wireless widget's right-click
# action. `nmcli radio wifi` only accepts on/off, not "toggle" - confirmed
# live: `nmcli radio wifi toggle` errors with "invalid 'wifi' argument:
# 'toggle' (use on/off)", and since the click action backgrounds it with
# `&`, that error went nowhere visible - right-click silently never
# toggled anything. Checking the current state first instead.
if [ "$(nmcli radio wifi)" = "enabled" ]; then
  nmcli radio wifi off
  notify-send -h string:x-dunst-stack-tag:wifi "Wi-Fi" "Disabled"
else
  nmcli radio wifi on
  notify-send -h string:x-dunst-stack-tag:wifi "Wi-Fi" "Enabled"
fi
EOF
chmod +x "$BIN/wifi-toggle.sh"

cat > "$BIN/polybar-wifi.sh" <<'EOF'
#!/usr/bin/env bash
# polybar custom/script module replacing internal/network for the wireless
# widget - needed to show a distinct "off" state when the radio is
# explicitly disabled (~/.local/bin/wifi-toggle.sh, right-click) WITHOUT
# also showing it any time wireless simply isn't connected (e.g. only
# using the wired connection right now) - internal/network's own
# format-disconnected can't tell those two states apart, and reusing it
# for this would make the indicator appear any time wireless just isn't in
# use, undoing the reason it was left blank in the first place (so only
# the active interface's widget shows - see network-wired/-wireless
# above). Per-theme prefix/suffix spacing and colors come in via
# WIFI_PREFIX/WIFI_SUFFIX/WIFI_CONNECTED_FG/WIFI_OFF_FG env vars set in
# each theme's own exec= line (literal hex, not ${colors.x} - baked in at
# generation time), using polybar's inline %{F#hex}...</span> tag so one
# shared script still renders every theme's own colors without a separate
# copy per theme.
if [ "$(nmcli radio wifi 2>/dev/null)" != "enabled" ]; then
  printf '%s%%{F%s}wifi off%</span>%s' "$WIFI_PREFIX" "$WIFI_OFF_FG" "$WIFI_SUFFIX"
  exit 0
fi
essid=$(nmcli -t -f active,ssid dev wifi 2>/dev/null | awk -F: '$1=="yes"{print $2}' | head -1)
[ -n "$essid" ] && printf '%s%%{F%s}%s%</span>%s' "$WIFI_PREFIX" "$WIFI_CONNECTED_FG" "$essid" "$WIFI_SUFFIX"
EOF
chmod +x "$BIN/polybar-wifi.sh"

cat > "$BIN/polybar-dnd.sh" <<'EOF'
#!/usr/bin/env bash
# polybar custom/script module: prints notification state (on/off), not
# dunst pause-mode state - "off" / bell-slash means silenced (dunst paused).
# Also prefixes the dunst notification-history count to the left of the
# bell when non-zero, rather than a second separate bell/module for it -
# one shared bell reads cleaner and sidesteps a real polybar layout bug
# (confirmed live) where two custom/script modules placed directly
# adjacent with no separator between them can leave the first one's
# content stuck invisible even though it keeps polling correctly.
# click-left (bound in each theme's .ini) toggles dnd; click-middle opens
# notification-center.sh's rofi browser to see/clear individually;
# click-right clears everything at once via dunstctl history-clear.
n=$(dunstctl count history 2>/dev/null)
[ -z "$n" ] && n=0
count=""
[ "$n" -gt 0 ] && count="$n "
if [ "$(dunstctl is-paused)" = "true" ]; then
  printf '  %s@@ICO_BELL_OFF@@ off ' "$count"
else
  printf '  %s@@ICO_BELL@@ on ' "$count"
fi
EOF
chmod +x "$BIN/polybar-dnd.sh"
sed -i "s/@@ICO_BELL_OFF@@/$ICO_BELL_OFF/; s/@@ICO_BELL@@/$ICO_BELL/" "$BIN/polybar-dnd.sh"

cat > "$BIN/polybar-notifications.sh" <<'EOF'
#!/usr/bin/env bash
# polybar custom/script module: shows dunst's notification-history count
# with its own bell icon - used only by themes with no dnd module to sit
# next to (float), where there's no existing bell for the count to attach
# to (everywhere else, the count is prefixed onto polybar-dnd.sh's own
# bell instead, see polybar-dnd.sh). Click-left opens
# notification-center.sh's rofi browser to see/clear individually;
# click-right clears everything at once via `dunstctl history-clear`.
n=$(dunstctl count history 2>/dev/null)
[ -z "$n" ] && n=0
if [ "$n" -gt 0 ]; then
  printf "\uf0f3 %s" "$n"
else
  printf "\uf0f3"
fi
EOF
chmod +x "$BIN/polybar-notifications.sh"

cat > "$BIN/notification-center.sh" <<'EOF'
#!/usr/bin/env bash
# Rofi-based browser for dunst's notification history. dunst itself has no
# "list view" of its own - dunstctl history-pop only recalls the single
# latest notification at a time, re-displayed as a live popup - so this
# parses `dunstctl history`'s real JSON (confirmed structure: .data[0] is
# an array of notification objects, already newest-first) into a rofi
# list. Selecting an entry removes just that one from history
# (dunstctl history-rm); a "Clear all" entry at the top wipes everything.
set -euo pipefail

HIST_JSON="$(dunstctl history)"
mapfile -t IDS < <(jq -r '.data[0][].id.data' <<<"$HIST_JSON")

if [ "${#IDS[@]}" -eq 0 ]; then
  notify-send "Notification Center" "No notification history"
  exit 0
fi

mapfile -t LABELS < <(jq -r '.data[0][] | "\(.appname.data): \(.summary.data)"' <<<"$HIST_JSON")

MENU="Clear all (${#IDS[@]})"
for l in "${LABELS[@]}"; do
  MENU+=$'\n'"$l"
done

CHOSEN_IDX="$(printf '%s\n' "$MENU" | rofi -dmenu -i -p "Notifications" -format i -theme ~/.config/rofi/current.rasi)"
[ -z "$CHOSEN_IDX" ] && exit 0

if [ "$CHOSEN_IDX" -eq 0 ]; then
  dunstctl history-clear
else
  dunstctl history-rm "${IDS[$((CHOSEN_IDX - 1))]}"
fi
EOF
chmod +x "$BIN/notification-center.sh"

log "Writing polybar brightness widget script..."
cat > "$BIN/polybar-backlight.sh" <<'EOF'
#!/usr/bin/env bash
# polybar custom/script module: shows current screen brightness and, via
# scroll-up/scroll-down actions below, changes it - through brightnessctl,
# not polybar's own internal/backlight module (which this replaced).
# internal/backlight writes /sys/class/backlight/*/brightness directly,
# which is root:root 644 on this machine even for a user in the "video"
# group (confirmed via getfacl) - its own enable-scroll silently did
# nothing when scrolled, unlike internal/pulseaudio's scroll (no such
# permission issue, since PulseAudio is a user-session server, not a
# root-owned sysfs file). brightnessctl already works around this
# (probably via logind's D-Bus SetBrightness rather than a raw sysfs
# write - confirmed empirically that it changes brightness successfully
# as this user with no sudo) and is already this rice's own mechanism for
# the XF86MonBrightness keys (osd-brightness.sh), so reusing it here
# instead of polybar's own backlight backend actually works.
pct=$(brightnessctl -m info 2>/dev/null | cut -d, -f4 | tr -d '%')

# Opt-in bar-meter rendering, off by default (every existing theme keeps
# the plain percentage above with no changes needed) - set via env vars
# in a theme's own exec= line, the same "one shared script, per-theme
# look via env vars" convention already used by polybar-wifi.sh's
# WIFI_PREFIX/SUFFIX/FG vars. Uses polybar's inline %{F#hex}...</span> tag
# so one script still renders every theme's own bar colors.
if [ -n "$BACKLIGHT_BAR" ]; then
  width="${BACKLIGHT_BAR_WIDTH:-10}"
  filled=$(( (pct * width + 50) / 100 ))
  [ "$filled" -gt "$width" ] && filled="$width"
  bar=""
  for ((i = 0; i < filled; i++)); do bar+="|"; done
  bar="<span color="${BACKLIGHT_BAR_FILL_FG:-#61C766}">${bar}</span>"
  for ((i = filled; i < width; i++)); do bar+="<span color="${BACKLIGHT_BAR_EMPTY_FG:-#6D8895}">|</span>"; done
  printf '%s\n' "$bar"
  exit 0
fi

printf '%s\n' "$pct"
EOF
chmod +x "$BIN/polybar-backlight.sh"

log "Writing polybar split-layout indicator script..."
cat > "$BIN/polybar-layout.sh" <<'EOF'
#!/usr/bin/env bash
# polybar custom/script module: shows the focused container's current split
# direction - i.e. what direction the NEXT window opened there will go,
# set via Mod+v/Mod+b (see the sway config) - not visible anywhere else in sway
# itself, since split direction has no on-screen effect until a new window
# is actually opened (unlike fullscreen/floating, which are immediately
# visible on their own). Also shows stacked/tabbed if the container is in
# one of those layouts (Mod+t cycles split h/v; stacked/tabbed reachable via
# swaymsg directly, no dedicated keybinding in this rice).
#
# Polled on a short interval (like caffeine/dnd above) rather than an
# `swaymsg -t subscribe` event loop - simpler, no long-running subprocess to
# manage, and split-direction changes don't need sub-second responsiveness.
layout=$(swaymsg -t get_tree 2>/dev/null | jq -r '
  def emit(pl):
    ( {f: .focused, l: pl} ),
    ( .layout as $mylayout | ((.nodes // []) + (.floating_nodes // []))[]? | emit($mylayout) );
  [emit(null)] | map(select(.f == true)) | .[0].l // "splith"
')

case "$layout" in
  splitv)  printf '@@ICO_SPLIT_V@@\n' ;;
  stacked) printf '@@ICO_STACKING@@\n' ;;
  tabbed)  printf '@@ICO_TABBED@@\n' ;;
  *)       printf '@@ICO_SPLIT_H@@\n' ;;
esac
EOF
chmod +x "$BIN/polybar-layout.sh"
sed -i "s/@@ICO_SPLIT_H@@/$ICO_SPLIT_H/; s/@@ICO_SPLIT_V@@/$ICO_SPLIT_V/; s/@@ICO_STACKING@@/$ICO_STACKING/; s/@@ICO_TABBED@@/$ICO_TABBED/" "$BIN/polybar-layout.sh"

log "Writing MX Anywhere 3S scroll-fix script..."
cat > "$BIN/fix-mx-scroll.sh" <<'EOF'
#!/usr/bin/env bash
# MX Anywhere 3S's "Scroll Wheel Resolution" HID++ feature doesn't reliably
# take effect on a fresh connection - manually toggling it off then on again
# in Solaar is what actually fixes it after every reboot, so this replicates
# that exact off-then-on sequence automatically at login instead of just
# setting it to 1 (which can be a no-op if Solaar's cached state already
# reads true even though the mouse itself isn't honoring it). Retries for up
# to 20s since the mouse may not have finished reconnecting over Bluetooth
# yet by the time sway starts.
DEVICE="MX Anywhere 3S"
for _ in $(seq 1 10); do
  if solaar show 2>/dev/null | grep -q "$DEVICE"; then
    solaar config "$DEVICE" hires-smooth-resolution 0 2>/dev/null
    sleep 1
    solaar config "$DEVICE" hires-smooth-resolution 1 2>/dev/null
    exit 0
  fi
  sleep 2
done
EOF
chmod +x "$BIN/fix-mx-scroll.sh"
log "Writing calendar reminder daemon (replaces evolution-alarm-notify's own popup)..."
cat > "$BIN/calendar-reminder-daemon.py" <<'EOF'
#!/usr/bin/env python3
"""Calendar reminder daemon.

Polls every enabled evolution-data-server calendar for VALARM reminders
that just became due and fires a themed dunst notification for each,
instead of evolution-alarm-notify's own GTK popup window - which is fixed
to Catppuccin Mocha regardless of the active desktop theme (GTK apps in
this rice aren't part of the per-theme switcher the way polybar/rofi/
kitty/starship/dunst are - building 21 full GTK themes to cover it was
judged out of proportion to the payoff), and whose window this rice's own
setup disables (autostart Hidden=true + `systemctl --user mask
evolution-alarm-notify.service`) so it never appears at all. Routing
through dunst instead means calendar reminders automatically pick up
whichever theme is currently active (dunst is themed the same way as
kitty/rofi/starship) and automatically respect Do Not Disturb (dunst's own
pause state already suppresses every notify-send call while DND is on -
no separate gsettings toggle needed the way the old popup required).

Uses the real EDataServer/ECal GObject Introspection API (the same one
evolution-alarm-notify itself is built on) to enumerate calendars and
expand recurring events correctly, rather than re-parsing raw .ics data -
confirmed working against this machine's real calendars (Google, Exchange/
visma.com, local) before writing this, including reading each VALARM's
actual TRIGGER duration (e.g. "10 minutes before"), not a hardcoded lead
time, so a reminder set for a specific event keeps firing at the time that
event's own alarm actually specifies.
"""
import gi
gi.require_version("EDataServer", "1.2")
gi.require_version("ECal", "2.0")
gi.require_version("ICalGLib", "3.0")
from gi.repository import EDataServer, ECal, ICalGLib

import json
import re
import threading
import os
import subprocess
import sys
import time

def _local_timezone():
    # Fallback for a genuinely floating ICalTime (get_timezone() returns
    # None) - see floating_safe_as_timet() below for the actual bug this
    # works around. Read /etc/localtime's symlink target rather than
    # hardcoding a zone name, so this keeps working if the system's
    # timezone ever changes.
    try:
        path = os.path.realpath("/etc/localtime")
        name = path.split("/usr/share/zoneinfo/", 1)[1]
        tz = ICalGLib.Timezone.get_builtin_timezone(name)
        if tz:
            return tz
    except Exception:
        pass
    return ICalGLib.Timezone.get_utc_timezone()

LOCAL_TZ = _local_timezone()

def floating_safe_as_timet(ical_time):
    # ICalTime.as_timet() (no zone argument) ALWAYS interprets the wall-
    # clock fields as UTC - confirmed directly against a real event: its
    # DTSTART correctly carried an attached "Europe/Stockholm" tzid
    # (get_timezone() was NOT None) and get_hour()/get_minute() correctly
    # read 13:40, yet as_timet() still returned 15:40 CEST. It simply
    # never consults the attached zone. as_timet_with_zone(that same
    # attached zone) gives the correct 13:40. This had gone unnoticed
    # because Exchange/Google meeting invites almost always store DTSTART
    # in real UTC already (is_utc() true), where the "always assume UTC"
    # behavior happens to be correct by coincidence - it only breaks on
    # events with an explicit local zone or a genuinely floating time
    # (e.g. a quick event added via a calendar app's own popup), silently
    # shifting every alarm by the local UTC offset (here, +2h/CEST).
    if ical_time is None:
        return None
    if ical_time.is_utc():
        return ical_time.as_timet()
    tz = ical_time.get_timezone() or LOCAL_TZ
    return ical_time.as_timet_with_zone(tz)

STATE_FILE = os.path.expanduser("~/.cache/calendar-reminder-notified.json")
POLL_INTERVAL = 30  # seconds between polls
LOOKBACK = 120  # seconds - catches alarms that became due since the last poll, with margin
# An alarm older than LOOKBACK (it came due while the machine was suspended, or
# before login) still fires as a catch-up if its event hasn't ended yet -
# otherwise a 09:15 reminder for a 09:30 meeting is lost after a 09:00-09:25
# suspend. Bounded by QUERY_LOOKBACK below; `notified` keeps it to one shot.
INSTANCE_WINDOW = 14 * 24 * 3600  # how far ahead to expand recurring instances (14 days)
# How far back generate_instances_sync's own query range has to start -
# separate from LOOKBACK (which only gates which alarms count as "due" once
# instances are already found). Confirmed live: at least some real events
# (e.g. modified occurrences of a recurring meeting) silently vanish from
# generate_instances_sync's results when the query's start time is within
# roughly an hour of the event's own start - passed LOOKBACK's 120s here
# instead, the query missed real alarms every single time regardless of
# polling health (reproduced directly against this account's own real
# calendar data, not assumed). A query starting a full day back reliably
# finds them; LOOKBACK still does the actual narrow due/not-due filtering
# below, so this only widens what gets *considered*, not what fires.
QUERY_LOOKBACK = 24 * 3600
STATE_MAX_AGE = 3 * 24 * 3600  # prune notified-keys older than this

def load_notified():
    try:
        with open(STATE_FILE, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return {}

def save_notified(notified):
    now = time.time()
    pruned = {k: v for k, v in notified.items() if now - v < STATE_MAX_AGE}
    try:
        os.makedirs(os.path.dirname(STATE_FILE), exist_ok=True)
        with open(STATE_FILE, "w", encoding="utf-8") as f:
            json.dump(pruned, f)
    except Exception:
        pass
    return pruned

# Video-call links, in the order of the event fields they're looked for in.
MEETING_URL = re.compile(
    r"https://(?:meet\.google\.com/[a-z]+-[a-z]+-[a-z]+"
    r"|teams\.microsoft\.com/l/meetup-join/[^\s<>\"]+"
    r"|teams\.live\.com/meet/[^\s<>\"]+"
    r"|[\w.-]*zoom\.us/j/[^\s<>\"]+)")


def meeting_url(icalcomp):
    """The event's Google Meet / Teams / Zoom link: Google's conference field
    first, then location, description and URL."""
    texts = []
    prop = icalcomp.get_first_property(ICalGLib.PropertyKind.X_PROPERTY)
    while prop:
        if prop.get_x_name() == "X-GOOGLE-CONFERENCE":
            texts.append(prop.get_value_as_string() or "")
        prop = icalcomp.get_next_property(ICalGLib.PropertyKind.X_PROPERTY)
    for kind, get in ((ICalGLib.PropertyKind.LOCATION_PROPERTY, "get_location"),
                      (ICalGLib.PropertyKind.DESCRIPTION_PROPERTY, "get_description"),
                      (ICalGLib.PropertyKind.URL_PROPERTY, "get_url")):
        prop = icalcomp.get_first_property(kind)
        if prop:
            texts.append(getattr(prop, get)() or "")
    for t in texts:
        m = MEETING_URL.search(t)
        if m:
            return m.group(0).rstrip(".,;)>")
    return None


def _join_when_clicked(cmd, url):
    """notify-send --wait returns the action picked: a left click (dunst's
    do_action) or "Join meeting" from the middle-click menu opens the call."""
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, check=False)
        if r.stdout.strip() in ("default", "join"):
            subprocess.Popen(["xdg-open", url], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                             start_new_session=True)
    except OSError:
        pass


def notify(summary, location, start_ts, url=None):
    when = time.strftime("%H:%M", time.localtime(start_ts))
    body = when if not location else f"{when} — {location}"
    if url and location and url in location:
        body = when
    # -t 0 (explicit infinite expire-time) forces dunst to never
    # auto-dismiss this, independent of urgency - confirmed live: it stays
    # displayed indefinitely with plain -u normal too. Deliberately NOT
    # using -u critical for this: this rice's dunstrc hardcodes
    # urgency_critical to red text/frame in every theme, which would make
    # calendar reminders the one thing that ignores whichever theme is
    # actually active. dunst has no clickable close button regardless of
    # urgency - dismissal is still just clicking the notification (dunst's
    # own default left-click action), same as any other notification.
    cmd = [
        "notify-send", "-a", "Calendar", "-i", "x-office-calendar",
        "-u", "normal", "-t", "0", "-h", "string:x-dunst-stack-tag:calendar-reminder",
    ]
    if not url:
        subprocess.run(cmd + [summary, body], check=False)
        return
    # A call: clicking the reminder joins it. notify-send waits for the click,
    # so it runs on a thread of its own and the next reminders aren't held up.
    body += "\nclick to join"
    cmd += ["--wait", "-A", "default=Join meeting", "-A", "join=Join meeting", summary, body]
    threading.Thread(target=_join_when_clicked, args=(cmd, url), daemon=True).start()

def find_due(sources, now):
    due = []
    window_end = now + INSTANCE_WINDOW

    def instance_cb(icalcomp, instance_start, instance_end, user_data, cancellable):
        start_ts = floating_safe_as_timet(instance_start)
        if start_ts is None:
            return True
        end_ts = floating_safe_as_timet(instance_end) or start_ts
        uid = icalcomp.get_uid()
        idx = 0
        va = icalcomp.get_first_component(ICalGLib.ComponentKind.VALARM_COMPONENT)
        while va:
            trigger_prop = va.get_first_property(ICalGLib.PropertyKind.TRIGGER_PROPERTY)
            if trigger_prop:
                trig = trigger_prop.get_trigger()
                notify_at = None
                abs_time = trig.get_time()
                if abs_time is not None and not abs_time.is_null_time():
                    # TRIGGER;VALUE=DATE-TIME - an absolute alarm time. Its
                    # duration is a null-but-truthy 0, which used to fire it
                    # at the event's start instead.
                    notify_at = floating_safe_as_timet(abs_time)
                else:
                    dur = trig.get_duration()
                    if dur is not None and not dur.is_null_duration():
                        rel = trigger_prop.get_first_parameter(ICalGLib.ParameterKind.RELATED_PARAMETER)
                        base = end_ts if rel is not None and rel.get_related() == ICalGLib.ParameterRelated.END else start_ts
                        notify_at = base + dur.as_int()
                if notify_at is not None:
                    if notify_at <= now and (now - notify_at <= LOOKBACK or end_ts > now):
                        key = f"{uid}:{int(start_ts)}:{idx}"
                        summary_prop = icalcomp.get_first_property(ICalGLib.PropertyKind.SUMMARY_PROPERTY)
                        location_prop = icalcomp.get_first_property(ICalGLib.PropertyKind.LOCATION_PROPERTY)
                        due.append((
                            key,
                            summary_prop.get_summary() if summary_prop else "(untitled event)",
                            location_prop.get_location() if location_prop else None,
                            start_ts,
                            meeting_url(icalcomp),
                        ))
            idx += 1
            va = icalcomp.get_next_component(ICalGLib.ComponentKind.VALARM_COMPONENT)
        return True

    for src in sources:
        try:
            client = ECal.Client.connect_sync(src, ECal.ClientSourceType.EVENTS, 5, None)
            client.generate_instances_sync(int(now - QUERY_LOOKBACK), int(window_end), None, instance_cb, None)
        except Exception as e:
            print(f"calendar-reminder-daemon: skipping {src.get_display_name()}: {e}", file=sys.stderr)

    return due

def main():
    notified = load_notified()
    while True:
        try:
            registry = EDataServer.SourceRegistry.new_sync(None)
            sources = [
                s for s in registry.list_sources(EDataServer.SOURCE_EXTENSION_CALENDAR)
                if s.get_enabled()
            ]
            now = time.time()
            due = find_due(sources, now)
            fired = False
            for key, summary, location, start_ts, url in due:
                if key in notified:
                    continue
                notify(summary, location, start_ts, url)
                notified[key] = now
                fired = True
            if fired:
                notified = save_notified(notified)
        except Exception as e:
            print(f"calendar-reminder-daemon: error: {e}", file=sys.stderr)
        time.sleep(POLL_INTERVAL)

if __name__ == "__main__":
    main()
EOF
chmod +x "$BIN/calendar-reminder-daemon.py"

log "Writing calendar-reminder-daemon guard-and-launch wrapper..."
cat > "$BIN/calendar-reminder-daemon-launch.sh" <<'EOF'
#!/usr/bin/env bash
# Guard-and-launch wrapper for calendar-reminder-daemon.py, kept as its own
# script rather than inlined in sway's exec line. Inlining it as
# `sh -c 'pgrep -f calendar-reminder-daemon.py >/dev/null || python3
# ~/.local/bin/calendar-reminder-daemon.py'` looked fine but never actually
# worked: pgrep -f matches against a process's FULL command line, and that
# inline sh -c command's own argv literally contains the text
# "calendar-reminder-daemon.py" (twice - once in the pgrep pattern, once in
# the fallback command) - so the guard matched itself every single time,
# always finding a "match" and never falling through to actually launch the
# daemon. Confirmed directly: a real reboot left the daemon never running
# at all, silently, no error anywhere - the exact same shape of bug as the
# xdg-desktop-portal duplication guard, just self-matching instead of
# duplicating. Kept as a separate file so pgrep -f's search text has no
# reason to appear in the checking process's own command line at all.
# OpenMandriva: launch evolution-alarm-notify instead - OM's
# evolution-data-server has no GObject typelibs, so the python daemon can't
# import ECal. Settings are re-asserted every login so a gsettings write the
# installer made without a session bus can't be lost:
#   notify-with-tray=true   -> no reminders dialogue; each reminder is sent as
#                              a desktop notification (dunst), nothing else
#   notify-enable-display   -> keep the notification itself on
EDS_CAL=org.gnome.evolution-data-server.calendar
if gsettings list-keys "$EDS_CAL" >/dev/null 2>&1; then
  gsettings set "$EDS_CAL" notify-with-tray true
  gsettings set "$EDS_CAL" notify-enable-display true
  gsettings set "$EDS_CAL" notify-window-on-top false
fi
systemctl --user unmask evolution-alarm-notify.service >/dev/null 2>&1
# It's a Type=dbus user unit; start it directly (PartOf graphical-session.target
# doesn't block an explicit start). Fall back to the binary if the unit is
# missing or failed - never twice: the unit's BusName makes a 2nd copy exit.
if ! systemctl --user start evolution-alarm-notify.service >/dev/null 2>&1; then
  for b in /usr/libexec/evolution-data-server/evolution-alarm-notify \
           /usr/lib/evolution-data-server/evolution-alarm-notify; do
    [ -x "$b" ] && { pgrep -f "$b" >/dev/null || exec "$b"; break; }
  done
fi
EOF
chmod +x "$BIN/calendar-reminder-daemon-launch.sh"

# ----------------------------------------------------------------------------
# 6c2. Battery watcher - low-battery and "charger not keeping up" warnings
# ----------------------------------------------------------------------------
# sway has no battery warnings of its own (GNOME/KDE do): the waybar battery
# widget only shows the level, so a battery running down - including while
# plugged in to a charger too weak for the current load - went unnoticed
# until the laptop died. Pop-ups go through dunst; the hard backstop is
# UPower's critical action (see 10b2).
log "Writing battwatch.sh..."
cat > "$BIN/battwatch.sh" <<'EOF'
#!/usr/bin/env bash
# Checks the battery once a minute and warns via notify-send (dunst):
#   - plugged in but still draining (charger not keeping up), after two
#     checks in a row, so plugging in/unplugging doesn't cause false alarms
#   - low at 15%, critical at 8% while discharging
# Each warning fires once per event, not every minute; they share one dunst
# stack tag, so a newer warning replaces an older one. Started once from
# sway's config (exec, not exec_always); the flock makes a second copy exit
# at once, without pgrep and its self-matching pitfalls.
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/battwatch.lock"
flock -n 9 || exit 0

# The laptop's own battery (BAT*), not a mouse/keyboard battery such as
# hidpp_battery_* (scope=Device).
BAT=$(ls -d /sys/class/power_supply/BAT* 2>/dev/null | head -1)
[ -n "$BAT" ] || exit 0   # no battery: a desktop, nothing to watch

on_ac() {  # any external supply (barrel charger or USB-C) delivering power
  local s
  for s in /sys/class/power_supply/*; do
    case "$(cat "$s/type" 2>/dev/null)" in
      Mains|USB|USB_C|USB_PD)
        [ "$(cat "$s/online" 2>/dev/null)" = 1 ] && return 0 ;;
    esac
  done
  return 1
}
notify() { notify-send -u "$1" -h string:x-dunst-stack-tag:battwatch "$2" "$3"; }

drain_count=0 warned_drain=0 warned_low=0 warned_crit=0
while :; do
  cap=$(cat "$BAT/capacity" 2>/dev/null || echo 100)
  st=$(cat "$BAT/status" 2>/dev/null)
  if on_ac; then
    warned_low=0 warned_crit=0
    if [ "$st" = Discharging ]; then
      drain_count=$((drain_count + 1))
      if [ "$drain_count" -ge 2 ] && [ "$warned_drain" = 0 ]; then
        notify critical "Charger not keeping up" "Plugged in but the battery is still draining ($cap%). Check the charger's wattage, or connect it directly instead of through a dock."
        warned_drain=1
      fi
    else
      drain_count=0 warned_drain=0
    fi
  else
    drain_count=0 warned_drain=0
    if [ "$st" = Discharging ]; then
      if [ "$cap" -le 8 ] && [ "$warned_crit" = 0 ]; then
        notify critical "Battery critical" "$cap% left - plug in now. The laptop powers off at 5%."
        warned_crit=1 warned_low=1
      elif [ "$cap" -le 15 ] && [ "$warned_low" = 0 ]; then
        notify normal "Battery low" "$cap% left"
        warned_low=1
      fi
    fi
  fi
  sleep 60
done
EOF
chmod +x "$BIN/battwatch.sh"

# ----------------------------------------------------------------------------
# 6d. Disable the redundant tray applets' own autostart entries
# ----------------------------------------------------------------------------
# network-manager-applet/pasystray/blueman all ship their OWN
# /etc/xdg/autostart/*.desktop entries independent of the sway exec lines
# above - removing those exec lines alone isn't enough, since
# dex-autostart -a -e sway (further up in the sway config) would still pick
# these up and relaunch them. The standard fix for a system-wide autostart
# entry you don't want, without touching the system file itself (which
# would need root and would affect every user), is a per-user override with
# Hidden=true in ~/.config/autostart/ using the same filename.
log "Disabling nm-applet/pasystray/blueman-applet's own autostart entries (polybar's widgets replace their tray icons)..."
mkdir -p "$CONF/autostart"
for entry in nm-applet pasystray blueman; do
  cat > "$CONF/autostart/$entry.desktop" <<EOF
[Desktop Entry]
Name=$entry
Exec=$entry
Type=Application
Hidden=true
EOF
done

# Calendar reminders on OpenMandriva come from evolution-data-server's own
# evolution-alarm-notify (its EDS has no GObject typelibs, so the Fedora
# calendar-reminder-daemon.py can't run). calendar-reminder-daemon-launch.sh
# switches it to tray-only mode (no popup window - reminders become dunst
# notifications) and starts it at every sway login. Undo any earlier mask
# from a previous run of this script.
rm -f "$CONF/autostart/org.gnome.Evolution-alarm-notify.desktop"
systemctl --user unmask evolution-alarm-notify.service >/dev/null 2>&1 || true
gsettings set org.gnome.evolution-data-server.calendar notify-with-tray true 2>/dev/null || true

# XDG autostart without dex (OpenMandriva ships none). systemd's
# xdg-autostart-generator turns ~/.config/autostart + /etc/xdg/autostart
# entries into app-*@autostart.service units wanted by
# xdg-desktop-autostart.target - but that target refuses a manual start
# (RefuseManualStart=yes) and normally comes up only with
# graphical-session.target, which this session never activates. So start the
# generated units themselves at every login; each one's ExecCondition still
# applies OnlyShowIn/NotShowIn against XDG_CURRENT_DESKTOP, and starting one
# that is already running is a no-op.
cat > "$BIN/xdg-autostart.sh" <<'XDGEOF'
#!/usr/bin/env bash
# Usage: xdg-autostart.sh <desktop name for XDG_CURRENT_DESKTOP>
desktop="${1:?usage: xdg-autostart.sh <desktop>}"
systemctl --user set-environment XDG_CURRENT_DESKTOP="$desktop"
systemctl --user daemon-reload   # (re)runs systemd-xdg-autostart-generator
wants="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/systemd/generator.late/xdg-desktop-autostart.target.wants"
[ -d "$wants" ] || exit 0
units=()
for u in "$wants"/*.service; do
  [ -e "$u" ] && units+=("${u##*/}")
done
[ "${#units[@]}" -gt 0 ] && systemctl --user start --no-block "${units[@]}"
exit 0
XDGEOF
chmod +x "$BIN/xdg-autostart.sh"

# ----------------------------------------------------------------------------
# 7. rofi
# ----------------------------------------------------------------------------
log "Writing rofi config..."
mkdir -p "$CONF/rofi"
cat > "$CONF/rofi/config.rasi" <<'EOF'
configuration {
    modi: "drun,run,window";
    show-icons: true;
    icon-theme: "Papirus-Dark";
    display-drun: " Apps";
    display-run: " Run";
    display-window: " Windows";
}
@theme "current"
EOF


# ----------------------------------------------------------------------------
# 9. kitty
# ----------------------------------------------------------------------------
log "Writing kitty config..."
mkdir -p "$CONF/kitty"
cat > "$CONF/kitty/kitty.conf" <<'EOF'
font_family      JetBrainsMono Nerd Font
bold_font        auto
italic_font      auto
font_size        11.5

background_opacity 0.90
window_padding_width 10
confirm_os_window_close 0

# Colors come from current.conf (a copy of one of themes/*.conf, chosen via
# ~/.local/bin/waybar-theme.sh) rather than being set directly here, so a
# theme switch can retheme every already-open kitty window without a
# restart via `kitty @ set-colors`. kitty always appends the PID to a unix
# socket path regardless of what's given here (confirmed empirically -
# listen_on unix:/tmp/kitty-mgns actually creates /tmp/kitty-mgns-<PID>,
# not the literal path), so {kitty_pid} is spelled out explicitly to match
# what kitty actually does and to keep each window's socket distinct when
# more than one is open at once.
# socket-only: the theme switcher talks to the listen_on socket (kitty @ --to
# unix:...). With "yes", kitty would ALSO obey @kitty-cmd escape sequences
# in anything printed to the terminal (cat of a hostile file, ssh output),
# e.g. a "launch" that runs commands as you, unprompted.
allow_remote_control socket-only
listen_on unix:/tmp/kitty-mgns-{kitty_pid}
include current.conf
EOF


# ----------------------------------------------------------------------------
# 9c. Colorpicker (Mod+shift+g) - grab any on-screen pixel's color as hex
# ----------------------------------------------------------------------------
log "Writing colorpicker script..."
cat > "$BIN/colorpicker.sh" <<'RICE_EOF'
#!/usr/bin/env bash
# Grab any on-screen pixel's color as hex and copy it to the clipboard.
# slurp -p picks a
# single point, grim captures just that pixel, ImageMagick samples it, wl-copy
# puts the hex on the Wayland clipboard. A small solid swatch PNG is generated
# as the notification icon so the popup shows the picked color, not just text.
set -uo pipefail

for dep in slurp grim magick wl-copy; do
  if ! command -v "$dep" &>/dev/null; then
    notify-send -h string:x-dunst-stack-tag:colorpicker "Colorpicker" "'$dep' is not installed"
    exit 1
  fi
done

# slurp -p: point mode, outputs "x,y 1x1". A plain cancel (Escape) exits slurp
# non-zero -> stay silent (user cancel).
GEOM=$(slurp -p 2>/dev/null) || exit 0
[ -n "$GEOM" ] || exit 0

# Capture the single pixel and ask ImageMagick for its sRGB triplet.
PIX=$(grim -g "$GEOM" -t ppm - 2>/dev/null | magick - -format '%[pixel:p{0,0}]' txt:- 2>/dev/null | tail -n1)
if [ -z "$PIX" ]; then
  notify-send -h string:x-dunst-stack-tag:colorpicker "Colorpicker" "failed to sample pixel"
  exit 1
fi

# Parse "srgb(r,g,b)" / "srgba(r,g,b,a)" decimals into #RRGGBB (0-255 range;
# magick's txt: output is 8-bit decimals here, not Q16 scaled).
RGB=$(printf '%s' "$PIX" | grep -oE 'srgba?\([0-9]+,[0-9]+,[0-9]+' | head -1 | grep -oE '[0-9]+' | head -3)
read -r R G B <<< "$(printf '%s ' "$RGB")"
if [ -z "${R:-}" ] || [ -z "${G:-}" ] || [ -z "${B:-}" ]; then
  notify-send -h string:x-dunst-stack-tag:colorpicker "Colorpicker" "could not parse color: $PIX"
  exit 1
fi
HEX=$(printf '#%02X%02X%02X' "$R" "$G" "$B")

printf '%s' "$HEX" | wl-copy
SWATCH="$(mktemp --suffix=.png)"
magick -size 64x64 xc:"$HEX" "$SWATCH" 2>/dev/null || true
notify-send -h string:x-dunst-stack-tag:colorpicker -i "$SWATCH" "Colorpicker" "$HEX copied to clipboard"
( sleep 5; rm -f "$SWATCH" ) &
disown || true
RICE_EOF
chmod +x "$BIN/colorpicker.sh"

# ----------------------------------------------------------------------------
# 9d. satty (screenshot editor) install + config
# ----------------------------------------------------------------------------
# satty (screenshot annotation editor, github.com/gabm/Satty) - the Wayland,
# flameshot-style editor screenshot.sh pipes grim captures into. Not packaged
# for Fedora, so fetch the prebuilt release binary for this arch into
# /usr/local/bin. It is a GTK4/libadwaita app; those runtime libs are already
# pulled in by the rice. If this fails, screenshot.sh falls back to saving the
# raw grim capture (no annotation).
if ! command -v satty >/dev/null 2>&1; then
  case "$(uname -m)" in
    x86_64|amd64)  __sa_tgt=x86_64-unknown-linux-gnu ;;
    aarch64|arm64) __sa_tgt=aarch64-unknown-linux-gnu ;;
    *) __sa_tgt="" ;;
  esac
  if [ -n "$__sa_tgt" ]; then
    log "Installing satty (screenshot annotator)..."
    __sa_tag="$(curl -fsSL https://api.github.com/repos/gabm/Satty/releases/latest 2>/dev/null | grep -oP '"tag_name":\s*"\K[^"]+' | head -1 || true)"
    __sa_tmp="$(mktemp -d)"
    if [ -n "$__sa_tag" ] \
       && curl -fsSL -o "$__sa_tmp/satty.tar.gz" "https://github.com/gabm/Satty/releases/download/${__sa_tag}/satty-${__sa_tgt}.tar.gz" \
       && tar -xzf "$__sa_tmp/satty.tar.gz" -C "$__sa_tmp" \
       && sudo install -m 0755 "$__sa_tmp/satty" /usr/local/bin/satty; then
      [ -f "$__sa_tmp/satty.desktop" ] && { mkdir -p "$HOME/.local/share/applications"; cp "$__sa_tmp/satty.desktop" "$HOME/.local/share/applications/" 2>/dev/null; }
      [ -f "$__sa_tmp/assets/satty.svg" ] && { mkdir -p "$HOME/.local/share/icons/hicolor/scalable/apps"; cp "$__sa_tmp/assets/satty.svg" "$HOME/.local/share/icons/hicolor/scalable/apps/com.gabm.satty.svg" 2>/dev/null; }
      log "satty ${__sa_tag} installed."
    else
      warn "satty install failed (network?) - screenshot.sh falls back to a plain grim save."
    fi
    rm -rf "$__sa_tmp"
  else
    warn "satty: no prebuilt binary for $(uname -m) - screenshot.sh falls back to a plain grim save."
  fi
fi

log "Writing satty config..."
mkdir -p "$CONF/satty"
cat > "$CONF/satty/config.toml" <<'EOF'
# Satty screenshot annotator - github.com/gabm/Satty
[general]
# Windowed (sway floats it via the for_window rule); not a fullscreen overlay.
fullscreen = false
# Rounded rectangle corners, start on the brush tool.
corner-roundness = 12
initial-tool = "brush"
# Copy with wl-copy; the Save button / Enter write here (strftime, ~ = $HOME).
copy-command = "wl-copy"
output-filename = "~/Pictures/Screenshots/satty-%Y-%m-%d_%H-%M-%S.png"
# Leave the editor as soon as a save/copy action runs.
early-exit = true
# Enter: copy to clipboard (then exit). Escape: just exit.
actions-on-enter = ["save-to-clipboard"]
actions-on-escape = ["exit"]
EOF

# ----------------------------------------------------------------------------
# 10. fastfetch
# ----------------------------------------------------------------------------
log "Writing fastfetch config..."
mkdir -p "$CONF/fastfetch"
cat > "$CONF/fastfetch/config.jsonc" <<'EOF'
{
  "$schema": "https://github.com/fastfetch-cli/fastfetch/raw/dev/doc/json_schema.json",
  "display": { "separator": "  " },
  "modules": [
    "title", "separator", "os", "host",
    // kernel release followed by the kernel name, e.g. "7.2.11-200.fc44.x86_64 Linux"
    { "type": "kernel", "format": "{release} {sysname}" },
    "uptime", "packages",
    "shell", "wm", "de", "terminal", "cpu", "gpu", "memory", "disk", "colors"
  ]
}
EOF

# ----------------------------------------------------------------------------
# 11. lock script (swaylock)
# ----------------------------------------------------------------------------
# swaylock-effects (the fork with the live --clock and screenshot effects)
# has no usable distro package: the only COPR carries an fc35-era Fedora build that
# RPM refuses over the current swaylock. Instead, build the maintained fork
# (jirutka/swaylock-effects) from source into /usr/local, which shadows the
# distro's packaged swaylock without touching its package. Best-effort: plain swaylock
# works, lock.sh just falls back to the flat look without the clock.
if command -v dnf >/dev/null 2>&1; then
  if ! swaylock --help 2>&1 | grep -q -- "--effect-blur"; then
    log "Building swaylock-effects from source (jirutka fork, into /usr/local)..."
    if sudo dnf install -y --setopt=strict=0 meson ninja lib64wayland-devel wayland-protocols-devel \
         libxkbcommon-devel lib64cairo-devel lib64gdk_pixbuf2.0-devel lib64pam-devel scdoc \
         >/dev/null 2>&1; then
      SLE_TMP="$(mktemp -d)"
      if git clone --depth 1 https://github.com/jirutka/swaylock-effects.git \
           "$SLE_TMP/src" >/dev/null 2>&1 \
         && meson setup "$SLE_TMP/build" "$SLE_TMP/src" --buildtype release \
             --prefix /usr/local >/dev/null 2>&1 \
         && ninja -C "$SLE_TMP/build" >/dev/null 2>&1 \
         && sudo ninja -C "$SLE_TMP/build" install >/dev/null 2>&1; then
        log "swaylock-effects built and installed - the lock gets its live clock."
      else
        warn "swaylock-effects source build failed - the lock stays plain (no clock/effects)."
      fi
      rm -rf "$SLE_TMP"
    else
      warn "swaylock-effects build deps not installable - the lock stays plain (no clock/effects)."
    fi
  fi
fi
log "Writing lock script..."

# The lock's indicator colors: Catppuccin Mocha for swaylock
# (github.com/catppuccin/swaylock, themes/mocha.conf) - subtle dark ring at
# rest, green keypress dots, blue verify, maroon wrong. lock.sh passes this
# to swaylock via -C, so it is the single source of lock colors; the font
# and indicator geometry are the rice's own additions on top.
mkdir -p "$CONF/swaylock"
cat > "$CONF/swaylock/config" <<'EOF'
# Catppuccin Mocha for swaylock - github.com/catppuccin/swaylock (MIT)
color=1e1e2e
bs-hl-color=f5e0dc
caps-lock-bs-hl-color=f5e0dc
caps-lock-key-hl-color=a6e3a1
inside-color=1e1e2e
inside-clear-color=1e1e2e
inside-caps-lock-color=1e1e2e
inside-ver-color=1e1e2e
inside-wrong-color=1e1e2e
key-hl-color=a6e3a1
layout-bg-color=00000000
layout-border-color=00000000
layout-text-color=cdd6f4
line-color=00000000
line-clear-color=00000000
line-caps-lock-color=00000000
line-ver-color=00000000
line-wrong-color=00000000
ring-color=313244
ring-clear-color=f5e0dc
ring-caps-lock-color=fab387
ring-ver-color=89b4fa
ring-wrong-color=eba0ac
separator-color=00000000
text-color=cdd6f4
text-clear-color=f5e0dc
text-caps-lock-color=fab387
text-ver-color=89b4fa
text-wrong-color=eba0ac
# rice additions: the terminal font and a chunky indicator to match the bar
font=JetBrainsMono Nerd Font
indicator-radius=110
indicator-thickness=14
EOF
cat > "$BIN/lock-saver.py" <<'RICE_EOF'
"""Screensaver frames for the lock screen (lock-screen.qml).

Runs the same Terminal Text Effects animation as screensaver.sh, but prints
each frame as data instead of drawing in a terminal: one JSON object per line,
{"<row>": "<StyledText markup>", ...} with only the rows that changed.
Started by the lock screen with the Python that tte itself is installed in:
    lock-saver.py LOGO COLUMNS ROWS
"""
import html
import json
import random
import re
import sys
import time
from pathlib import Path

from terminaltexteffects.__main__ import build_parser
from terminaltexteffects.engine.terminal import TerminalConfig

STEPS = 120     # animation steps per second, as in screensaver.sh
EVERY = 4       # send every 4th step: 30 frames per second
SGR = re.compile(r"\x1b\[([0-9;]*)m")
OTHER = re.compile(r"\x1b\[[0-9;?]*[A-Za-ln-z]|\x1b[78]")


def markup(line):
    """One row of ANSI text -> Qt StyledText, one <font> per run of a colour."""
    runs, colour, pos = [["", None]], None, 0      # [text, colour]
    line = OTHER.sub("", line).rstrip("\r")
    for m in list(SGR.finditer(line)) + [None]:
        text = line[pos:m.start() if m else len(line)]
        if text:
            # Spaces have no colour of their own: they join any run.
            if not text.strip() or colour == runs[-1][1]:
                runs[-1][0] += text
            else:
                runs.append([text, colour])
        if m is None:
            break
        pos = m.end()
        codes = [int(c or 0) for c in m.group(1).split(";")]
        if codes[:2] == [38, 2] and len(codes) >= 5:
            colour = "#%02x%02x%02x" % tuple(codes[2:5])
        elif codes[0] in (0, 39):
            colour = None
    out = []
    for text, c in runs:
        text = html.escape(text).replace(" ", "&nbsp;")
        out.append('<font color="%s">%s</font>' % (c, text) if c and text else text)
    return "".join(out)


def main():
    logo, cols, rows = Path(sys.argv[1]).read_text(encoding="utf-8"), sys.argv[2], int(sys.argv[3])
    parser, effects = build_parser()
    args = parser.parse_args([
        "--canvas-width", cols, "--canvas-height", str(rows), "--ignore-terminal-dimensions",
        "--anchor-canvas", "c", "--anchor-text", "c", "--frame-rate", "0"])
    names = [n for n in effects if n != "dev_worm"]
    sent = [""] * rows
    while True:
        effect_class, config_class = effects[random.choice(names)]
        effect = effect_class(logo, config_class._build_config(None), TerminalConfig._build_config(args))
        due = time.monotonic()
        for step, frame in enumerate(effect):
            due += 1 / STEPS
            if step % EVERY:
                continue
            changed = {}
            lines = frame.split("\n")
            for i in range(rows):
                text = markup(lines[i]) if i < len(lines) else ""
                if text != sent[i]:
                    changed[i] = sent[i] = text
            if changed:
                print(json.dumps(changed, ensure_ascii=False), flush=True)
            wait = due - time.monotonic()
            if wait > 0:
                time.sleep(wait)
            else:
                due = time.monotonic()   # too slow: run slower, don't rush after
        time.sleep(1.5)                  # rest on the finished logo


if __name__ == "__main__":
    try:
        main()
    except (BrokenPipeError, KeyboardInterrupt):
        pass
RICE_EOF
cat > "$BIN/lock-screen.qml" <<'RICE_EOF'
// Lock screen in the style of Omarchy's (shell/plugins/lock/LockView.qml in
// github.com/basecamp/omarchy, MIT): blurred wallpaper and one rectangular
// password field in the middle - plus the screensaver's logo above the field.
// No clock. Without input the screensaver animation plays right here, on the
// locked screen (no other program could draw over a lock); any input brings the
// password field back. Run by lock.sh with Quickshell; never start it by hand without
// lock.sh, which also replaces it with swaylock should it ever crash (the
// compositor keeps the session locked in between).
//
// Settings come in by environment, all set by lock.sh:
//   RICE_LOCK_READY / RICE_LOCK_DONE  files created once locked / unlocked
//   RICE_LOCK_LOGO                    block-art logo (█ ▀ ▄ ▌ ▐)
//   RICE_LOCK_WALLPAPERS              "output<TAB>path" lines ("*" = any output)
//   RICE_LOCK_BASE/TEXT/ACCENT/ERROR  colours, #rrggbb
//   RICE_LOCK_PAM                     PAM service
//   RICE_LOCK_SAVER                   Python that runs lock-saver.py ("" = no screensaver)
//   RICE_LOCK_SAVER_AFTER             seconds without input before it starts
//   RICE_LOCK_SAVER_NOW               "1": start with it (the screensaver was up)
//   RICE_LOCK_OFF_AFTER               seconds until the displays go off (0 = never):
//                                     the animation stops there
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Pam

ShellRoot {
  id: root
  settings.watchFiles: false

  function env(name, fallback) { return Quickshell.env(name) || fallback }
  readonly property color base: env("RICE_LOCK_BASE", "#1e1e2e")
  readonly property color text: env("RICE_LOCK_TEXT", "#cdd6f4")
  readonly property color logoColor: "#b7282e"   // the madder red of the Tokyo Yanaka theme
  readonly property color accent: env("RICE_LOCK_ACCENT", "#cba6f7")
  readonly property color error: env("RICE_LOCK_ERROR", "#f38ba8")
  readonly property string fontFamily: "JetBrainsMono Nerd Font"

  property string password: ""
  property string pending: ""
  property string failure: ""
  property bool checking: false
  signal shake()

  function wallpaperFor(output) {
    var any = ""
    var lines = env("RICE_LOCK_WALLPAPERS", "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var tab = lines[i].indexOf("\t")
      if (tab < 0) continue
      var path = lines[i].slice(tab + 1)
      if (lines[i].slice(0, tab) === output) return path
      if (any === "" || lines[i].slice(0, tab) === "*") any = path
    }
    return any
  }

  // --- password check ---------------------------------------------------------
  function submit() {
    if (checking || password.length === 0) return
    pending = password
    password = ""
    failure = ""
    checking = true
    if (!pam.start()) failed("Could not check the password")
  }
  function failed(message) {
    if (!checking) return
    checking = false
    pending = ""
    failure = message
    shake()
  }
  PamContext {
    id: pam
    config: root.env("RICE_LOCK_PAM", "swaylock")
    onPamMessage: if (responseRequired) respond(root.pending)
    onError: root.failed("Could not check the password")
    onCompleted: function(result) {
      if (result === PamResult.Success) {
        root.pending = ""
        root.activity()
        saverTimer.stop()
        lock.locked = false
        doneProcess.running = true
      } else {
        root.failed(result === PamResult.MaxTries ? "Too many attempts" : "Wrong password")
      }
    }
  }

  // --- screensaver on the locked screen -----------------------------------------
  readonly property string saverPython: env("RICE_LOCK_SAVER", "")
  readonly property int saverAfter: parseInt(env("RICE_LOCK_SAVER_AFTER", "0")) || 0
  readonly property int offAfter: parseInt(env("RICE_LOCK_OFF_AFTER", "0")) || 0
  property bool saver: false
  property int saverColumns: 0
  property int saverRows: 0

  function startSaver() {
    if (saverPython === "" || saver || !lock.secure) return
    if (checking) { saverTimer.restart(); return }
    password = ""
    failure = ""
    saverModel.clear()
    for (var i = 0; i < saverRows; i++) saverModel.append({ line: "" })
    saver = true
    saverProcess.running = true
  }
  // Any input. Returns true when it only closed the screensaver.
  function activity() {
    var was = saver
    saver = false
    saverProcess.running = false
    if (saverAfter > 0) saverTimer.restart()
    if (offAfter > 0) offTimer.restart()
    return was
  }
  Timer { id: saverTimer; interval: root.saverAfter * 1000; onTriggered: root.startSaver() }
  // Displays are off from here on: don't animate for nobody.
  Timer { id: offTimer; interval: root.offAfter * 1000; onTriggered: saverProcess.running = false }
  ListModel { id: saverModel }
  // About kitty's cell at font size 18, the screensaver's own. 25 px makes this
  // font's cells a whole 15 px wide, so the blocks join without seams.
  FontMetrics { id: cellFont; font.family: root.fontFamily; font.pixelSize: 25; font.hintingPreference: Font.PreferNoHinting }
  readonly property real cellWidth: cellFont.advanceWidth("██████████") / 10
  readonly property int cellHeight: Math.round(cellFont.height) - 1   // overlap: no line between rows
  Process {
    id: saverProcess
    command: [root.saverPython, "-E", Qt.resolvedUrl("lock-saver.py").toString().replace("file://", ""),
              root.env("RICE_LOCK_LOGO", ""), String(root.saverColumns), String(root.saverRows)]
    stdout: SplitParser {
      onRead: function(data) {
        if (!root.saver) return
        var rows = JSON.parse(data)
        for (var i in rows) if (i < saverModel.count) saverModel.setProperty(Number(i), "line", rows[i])
      }
    }
    // Failed by itself: back to the password field.
    onExited: function(code) { if (root.saver && code > 0) root.saver = false }
  }

  // --- tell lock.sh where we are ------------------------------------------------
  Process { id: readyProcess; command: ["touch", root.env("RICE_LOCK_READY", "/dev/null")] }
  Process {
    id: doneProcess
    command: ["touch", root.env("RICE_LOCK_DONE", "/dev/null")]
    onExited: Qt.quit()
  }

  FileView { id: logoFile; path: root.env("RICE_LOCK_LOGO", ""); blockLoading: true }
  readonly property var logoLines: {
    var lines = (logoFile.text() || "").replace(/\s+$/, "").split("\n")
    return lines.length === 1 && lines[0] === "" ? [] : lines
  }
  readonly property int logoColumns: logoLines.reduce(function(m, l) { return Math.max(m, l.length) }, 0)

  WlSessionLock {
    id: lock
    locked: true
    onSecureStateChanged: {
      if (!secure) return
      readyProcess.running = true
      root.activity()
      if (root.env("RICE_LOCK_SAVER_NOW", "") === "1") Qt.callLater(root.startSaver)
    }

    WlSessionLockSurface {
      id: surface
      color: root.base

      Image {
        id: wallpaper
        anchors.fill: parent
        source: {
          var p = root.wallpaperFor(surface.screen ? surface.screen.name : "")
          return p === "" ? "" : "file://" + p.split("/").map(encodeURIComponent).join("/")
        }
        sourceSize.width: 1920
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        visible: false
      }
      MultiEffect {
        anchors.fill: wallpaper
        source: wallpaper
        visible: wallpaper.status === Image.Ready
        autoPaddingEnabled: false
        blurEnabled: true
        blur: 1.0
        blurMax: 64
        blurMultiplier: 2
      }
      // Keeps the logo readable on any wallpaper.
      Rectangle { anchors.fill: parent; color: root.base; opacity: 0.45 }


      // The logo as rectangles, so the blocks join without font gaps.
      Canvas {
        id: logo
        readonly property real cell: root.logoColumns > 0
          ? Math.max(2, Math.floor(Math.min(parent.width * 0.5 / root.logoColumns, parent.height * 0.22 / Math.max(1, root.logoLines.length * 2))))
          : 0
        width: root.logoColumns * cell
        height: root.logoLines.length * cell * 2
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: field.top
        anchors.bottomMargin: 64
        onCellChanged: requestPaint()
        onPaint: {
          var c = getContext("2d")
          c.reset()
          c.fillStyle = root.logoColor
          for (var y = 0; y < root.logoLines.length; y++) {
            var line = root.logoLines[y]
            for (var x = 0; x < line.length; x++) {
              var top = line[x] === "█" || line[x] === "▀", low = line[x] === "█" || line[x] === "▄"
              if (top) c.fillRect(x * cell, y * cell * 2, cell, cell)
              if (low) c.fillRect(x * cell, y * cell * 2 + cell, cell, cell)
              if (line[x] === "▌") c.fillRect(x * cell, y * cell * 2, cell / 2, cell * 2)
              if (line[x] === "▐") c.fillRect(x * cell + cell / 2, y * cell * 2, cell / 2, cell * 2)
            }
          }
        }
      }

      Rectangle {
        id: field
        width: 381
        height: 67
        anchors.centerIn: parent
        color: Qt.rgba(root.base.r, root.base.g, root.base.b, 0.8)
        border.width: 3
        border.color: root.failure !== "" ? root.error : root.accent
        transform: Translate {
          id: shift
          SequentialAnimation on x {
            id: shakeAnimation
            running: false
            NumberAnimation { to: -14; duration: 45; easing.type: Easing.OutQuad }
            NumberAnimation { to: 12; duration: 65; easing.type: Easing.InOutSine }
            NumberAnimation { to: -8; duration: 55; easing.type: Easing.InOutSine }
            NumberAnimation { to: 4; duration: 45; easing.type: Easing.InOutSine }
            NumberAnimation { to: 0; duration: 40; easing.type: Easing.OutQuad }
          }
        }
        Connections {
          target: root
          function onShake() { shakeAnimation.restart() }
          function onPasswordChanged() { if (input.text !== root.password) input.text = root.password }
          function onCheckingChanged() { if (!root.checking) Qt.callLater(input.forceActiveFocus) }
        }

        TextInput {
          id: input
          anchors.fill: parent
          anchors.leftMargin: 21
          anchors.rightMargin: 21
          verticalAlignment: TextInput.AlignVCenter
          horizontalAlignment: TextInput.AlignHCenter
          clip: true
          focus: true
          readOnly: root.checking
          echoMode: TextInput.Password
          passwordCharacter: "\u25CF"
          passwordMaskDelay: 0
          color: root.text
          selectionColor: "transparent"
          selectedTextColor: root.text
          font.family: root.fontFamily
          // Shrink the dots so a long password still shows every key press.
          font.pixelSize: text.length > 18 ? Math.max(6, Math.floor(21 * 18 / text.length)) : 21
          font.letterSpacing: 3
          cursorDelegate: Rectangle {
            width: 2
            color: root.text
            visible: input.activeFocus && input.text.length > 0
          }
          onTextChanged: {
            root.password = text
            if (text.length > 0) root.activity()
            if (text.length > 0) root.failure = ""
          }
          onAccepted: root.submit()
          Keys.onPressed: function(event) {
            // The key that closes the screensaver is not part of the password.
            if (root.activity()) { event.accepted = true; return }
            // A held key (a slow display wake delays its release) must not
            // type; only deleting repeats.
            if (event.isAutoRepeat && event.key !== Qt.Key_Backspace && event.key !== Qt.Key_Delete) {
              event.accepted = true
            } else if (event.key === Qt.Key_Escape
                       || (event.key === Qt.Key_U && event.modifiers & Qt.ControlModifier)) {
              root.password = ""
              event.accepted = true
            }
          }
          Component.onCompleted: forceActiveFocus()
          Window.onActiveChanged: if (Window.active) forceActiveFocus()
        }
        Text {
          anchors.centerIn: parent
          visible: input.text.length === 0
          text: root.checking ? "Checking…" : (root.failure !== "" ? root.failure : "Enter Password")
          color: root.failure !== "" ? root.error : root.text
          opacity: root.failure !== "" || root.checking ? 1 : 0.66
          font.family: root.fontFamily
          font.pixelSize: 18
          font.italic: root.failure !== ""
        }
      }

      // The first screen decides the size of the one shared animation; other
      // screens scale it to fit.
      onWidthChanged: measure()
      onHeightChanged: measure()
      function measure() {
        if (root.saverColumns > 0 || width < 200 || height < 200) return
        root.saverColumns = Math.floor(width / root.cellWidth)
        root.saverRows = Math.floor(height / root.cellHeight)
      }
      Rectangle {
        anchors.fill: parent
        color: "black"
        visible: root.saver
        Column {
          anchors.centerIn: parent
          width: root.saverColumns * root.cellWidth
          scale: root.saverColumns > 0
            ? Math.min(parent.width / width, parent.height / (root.saverRows * root.cellHeight)) : 1
          Repeater {
            model: saverModel
            Text {
              required property string line
              height: root.cellHeight
              width: parent ? parent.width : 0
              text: line
              textFormat: Text.StyledText
              wrapMode: Text.NoWrap
              color: "white"
              font: cellFont.font
              renderType: Text.NativeRendering
            }
          }
        }
      }

      MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.AllButtons
        cursorShape: root.saver ? Qt.BlankCursor : Qt.ArrowCursor
        property point last: Qt.point(-1, -1)
        onPressed: { root.activity(); input.forceActiveFocus() }
        onWheel: root.activity()
        // The first report is only where the pointer is, not a movement.
        onPositionChanged: function(mouse) {
          var moved = last.x >= 0 && (Math.abs(mouse.x - last.x) > 2 || Math.abs(mouse.y - last.y) > 2)
          if (moved || last.x < 0) last = Qt.point(mouse.x, mouse.y)
          if (moved) root.activity()
        }
      }
    }
  }
}
RICE_EOF
cat > "$BIN/lock.sh" <<'RICE_EOF'
#!/usr/bin/env bash
# Sway rice lock screen, modelled on Omarchy's: blurred wallpaper, the
# screensaver's logo and a password field (lock-screen.qml, run by Quickshell).
# After 10 s without input (seconds in ~/.config/rice/lock-saver-timeout, 0 = no)
# the lock screen itself plays the screensaver; any input brings the password
# field back. The displays go off at the display-off timeout. Without Quickshell - or should it ever fail - swaylock takes over: Catppuccin Mocha
# scheme (~/.config/swaylock/config) over a blurred screenshot with a fortune.
# Ways in:
#   lock.sh                Mod+l, App Menu, power menu: close the screensaver
#                          if it is up and lock NOW.
#   lock.sh --now          swayidle's before-sleep: the same. Returns only once
#                          the session really is locked, so swayidle -w holds
#                          suspend until then.
#   lock.sh --idle         swayidle's lock timeout: the same.
#   lock.sh --screensaver  Mod+Escape, App Menu and swayidle's screensaver
#                          timeout: start the screensaver on every monitor,
#                          unless already locked or already up. It is NOT a
#                          lock: dismissing it (any input) before the lock
#                          timeout simply returns to the desktop, and the idle
#                          lock timer restarts with the activity.
# No other window can be drawn over a real lock, so locking closes this
# screensaver and the lock screen carries on with its own. Any other argument locks immediately.
RUN="${XDG_RUNTIME_DIR:-/tmp}"
LOCKCFG="$HOME/.config/swaylock/config"
QML="$HOME/.local/bin/lock-screen.qml"
READY="$RUN/rice-lock.ready" DONE="$RUN/rice-lock.done" PIDFILE="$RUN/rice-lock.pid"
qs_locked() {  # our Quickshell lock is up and has confirmed the lock
  local p; p="$(cat "$PIDFILE" 2>/dev/null)"
  [ -n "$p" ] && [ -e "$READY" ] && grep -qz 'lock-screen\.qml' "/proc/$p/cmdline" 2>/dev/null
}
locked() { qs_locked || pgrep -x swaylock >/dev/null 2>&1; }
SAVER='[-]-(app-id|class)[= ]Screensaver'   # kitty turns --class into --app-id; [-]: not itself

if [ "${1:-}" = "--screensaver" ]; then
  locked && exit 0
  pgrep -f "$SAVER" >/dev/null 2>&1 && exit 0
  opts=(--class Screensaver -o font_size=18 -o background_opacity=1
        -o background=#000000 -o window_padding_width=0 -o cursor_trail=0)
  started=0
  # One full-screen overlay per monitor (above the bar, no window rules needed).
  if command -v kitten >/dev/null 2>&1 && kitten panel --help 2>/dev/null | grep -q -- '--focus-policy'; then
    while read -r out; do
      [ -n "$out" ] || continue
      kitten panel --edge=center --layer=overlay --focus-policy=exclusive \
        --output-name="$out" "${opts[@]}" "$HOME/.local/bin/screensaver.sh" >/dev/null 2>&1 &
      started=1
    done < <(swaymsg -t get_outputs 2>/dev/null | jq -r '.[] | select(.active) | .name')
  fi
  # Older kitty: a full-screen window on the focused monitor.
  [ "$started" = 1 ] || exec kitty "${opts[@]}" -e "$HOME/.local/bin/screensaver.sh"
  exit 0
fi

locked && exit 0
# One lock at a time: a concurrent call (the idle deadline racing before-sleep
# or the keybind) waits here, then finds the session locked.
exec 9>"$RUN/lock.sh.lock"
# A timeout must still lock (fail secure), never give up unlocked.
flock -w 30 9 || :
locked && exit 0

close_saver() {
  if pkill -f "$SAVER" 2>/dev/null; then
    for _ in 1 2 3 4 5 6 7 8; do pgrep -f "$SAVER" >/dev/null 2>&1 || break; sleep 0.1; done
  fi
}

# --- Quickshell lock -----------------------------------------------------------
colour() {  # colour NAME FALLBACK: from the active desktop theme
  local c; c="$(sed -n "s/^ *$1: *\(#[0-9a-fA-F]\{6\}\).*/\1/p" "$HOME/.config/rofi/current.rasi" 2>/dev/null | head -1)"
  printf '%s' "${c:-$2}"
}
wallpapers() {  # "output<TAB>image" lines of the running swaybg
  local pid out='*' a prev=''
  for pid in $(pgrep -x swaybg); do
    while IFS= read -r -d '' a; do
      case "$prev" in
        -o|--output) out="$a" ;;
        -i|--image)  printf '%s\t%s\n' "$out" "$a" ;;
      esac
      prev="$a"
    done < "/proc/$pid/cmdline"
  done
}
rice_number() {  # rice_number FILE DEFAULT: a setting from ~/.config/rice
  local v; v="$(cat "${XDG_CONFIG_HOME:-$HOME/.config}/rice/$1" 2>/dev/null | tr -dc '0-9' | head -c 5)"
  if [ -n "$v" ]; then echo $((10#$v)); else echo "$2"; fi
}
# The lock screen's screensaver: needs tte (run by the Python it is installed
# in); none when the screensaver is switched off (screensaver-timeout 0).
SAVER_PY="" SAVER_NOW=""
ss_min="$(rice_number screensaver-timeout 20)"
SAVER_AFTER="$(rice_number lock-saver-timeout 10)"
tte="$(PATH="$HOME/.local/bin:/usr/local/bin:$PATH" command -v tte)"
if [ -n "$tte" ] && [ "$ss_min" -gt 0 ] && [ "$SAVER_AFTER" -gt 0 ] && [ -f "$HOME/.local/bin/lock-saver.py" ]; then
  SAVER_PY="$(sed -n '1s/^#! *\([^ ]*python[^ ]*\).*/\1/p' "$tte" 2>/dev/null)"
fi
[ -x "$SAVER_PY" ] || SAVER_PY=""
[ "${1:-}" = "--idle" ] && pgrep -f "$SAVER" >/dev/null 2>&1 && SAVER_NOW=1
# Displays off: the display-off timeout (same default as swayidle-launch.sh),
# or 5 s when there is no screensaver to look at.
OFF_AFTER=5
if [ -n "$SAVER_PY" ]; then OFF_AFTER=$(( $(rice_number display-off-timeout $((ss_min + 30))) * 60 )); fi

quickshell_lock() {
  local qs pam=swaylock
  qs="$(command -v quickshell || command -v qs)" || return 1
  [ -f "$QML" ] || return 1
  # Never lock with a PAM service that doesn't exist: no password would work.
  [ -f /etc/pam.d/swaylock ] || pam=login
  "$HOME/.local/bin/screensaver.sh" --logo
  rm -f "$READY" "$DONE" "$PIDFILE"
  (
    export RICE_LOCK_READY="$READY" RICE_LOCK_DONE="$DONE" RICE_LOCK_PAM="$pam"
    export RICE_LOCK_LOGO="$HOME/.config/screensaver/logo.txt"
    RICE_LOCK_WALLPAPERS="$(wallpapers)"; RICE_LOCK_BASE="$(colour base '#1e1e2e')"
    RICE_LOCK_TEXT="$(colour text '#cdd6f4')"; RICE_LOCK_ACCENT="$(colour accent '#cba6f7')"
    export RICE_LOCK_WALLPAPERS RICE_LOCK_BASE RICE_LOCK_TEXT RICE_LOCK_ACCENT
    export RICE_LOCK_SAVER="$SAVER_PY" RICE_LOCK_SAVER_AFTER="$SAVER_AFTER"
    export RICE_LOCK_SAVER_NOW="$SAVER_NOW" RICE_LOCK_OFF_AFTER="$OFF_AFTER"
    env -u LD_LIBRARY_PATH QT_QPA_PLATFORM=wayland "$qs" -p "$QML" &
    qpid=$!
    echo "$qpid" > "$PIDFILE"
    wait "$qpid"
    # Gone without an unlock (crash, kill): the compositor keeps the session
    # locked but shows no prompt. Give the user swaylock to get back in.
    if [ -e "$READY" ] && [ ! -e "$DONE" ]; then
      swaylock -f -c 1e1e2e -C "$LOCKCFG" || swaylock -f -c 1e1e2e
    fi
    rm -f "$READY" "$DONE" "$PIDFILE"
  ) </dev/null >"$RUN/rice-lock.log" 2>&1 9>&- &
  # Locked within 4 s, or hand over to swaylock (logind waits ~5 s for sleep).
  for _ in $(seq 40); do
    qs_locked && return 0
    sleep 0.1
    kill -0 $! 2>/dev/null || return 1
  done
  kill "$(cat "$PIDFILE" 2>/dev/null)" 2>/dev/null
  return 1
}
# Displays off after OFF_AFTER seconds without input (0 = never), back on at the next input, for as long
# as the session is locked: a second, short-lived swayidle (sway has no
# wake-on-input of its own after a power-off).
blank_while_locked() {
  [ "$OFF_AFTER" -gt 0 ] && command -v swayidle >/dev/null 2>&1 || return 0
  (
    swayidle timeout "$OFF_AFTER" 'swaymsg "output * power off"' \
             resume 'swaymsg "output * power on"' &
    si=$!
    while locked; do sleep 1; done
    kill "$si" 2>/dev/null
    swaymsg "output * power on"
  ) </dev/null >/dev/null 2>&1 9>&- &
}

if quickshell_lock; then
  blank_while_locked
  close_saver   # after the lock, so the desktop never shows in between
  exit 0
fi

# --- swaylock fallback ----------------------------------------------------------
OFF_AFTER=5
# Close the screensaver first, so the blurred background below is the desktop.
close_saver

# NOTE: do NOT blank the displays with an explicit sway power-off:
# `swaymsg "output * power off"` has NO wake-on-input (only swayidle's
# resume hook re-powers displays, and it only fires for swayidle's own
# 50-min display timeout) - locking would leave a black screen with no
# way back in. swayidle's 50-min timeout (with its resume hook) handles
# display power-off; swaylock itself covers the visual lock.

# A random short geek quote under the ring. The i3 rice showed these via
# i3lock-color's --greeter flag; the sway engine has no greeter text option
# at all, so the quote is composited into the lock background itself
# (fortune -s: short one-liner fortunes only, folded by caption:).
FORTUNE=""
if command -v fortune >/dev/null 2>&1; then
  FORTUNE="$(fortune -s 2>/dev/null | tr '\t\n' '  ' | tr -s ' ' \
             | sed 's/ *$//' | cut -c1-140)"
fi

# Build the per-output lock backgrounds: a live screenshot of each output,
# blurred + darkened (the fast downscale/upscale blur), with the quote
# centered below the indicator/clock block.
LOCKDIR="$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/lock.XXXXXX")"
trap 'rm -rf "$LOCKDIR"' EXIT
FONT="$(fc-match -f '%{file}' 'JetBrainsMono Nerd Font' 2>/dev/null || true)"
IMAGES=()
while read -r name w h; do
  img="$LOCKDIR/$name.png"
  if ! env -u LD_LIBRARY_PATH grim -o "$name" "$img" 2>/dev/null; then
    continue
  fi
  if [ -n "$FORTUNE" ]; then
    magick "$img" \
      \( -clone 0 -resize 6% -resize 1700% -fill '#1e1e2e' -colorize 60 \) \
      -delete 0 \
      \( -size "$((w * 7 / 12))x" -background none -font "$FONT" \
         -pointsize "$((h / 32))" -fill '#a6adc8' caption:"$FORTUNE" \) \
      -gravity center -geometry "+0+$((h / 5))" -composite \
      "$img" 2>/dev/null && IMAGES+=(-i "$name:$img")
  else
    magick "$img" -resize 6% -resize 1700% \
      -fill '#1e1e2e' -colorize 60 "$img" 2>/dev/null \
      && IMAGES+=(-i "$name:$img")
  fi
done < <(swaymsg -t get_outputs 2>/dev/null | \
         jq -r '.[] | select(.active) | "\(.name) \(.current_mode.width) \(.current_mode.height)"')

# swaylock-effects (the fork with the live --clock) takes priority when the
# binary supports it; plain swaylock uses the same backgrounds, just without
# the clock. NOTE: this fork (jirutka v1.7.0.0) has no --time-color/
# --date-color - the clock renders in the config's text-color (Catppuccin
# cdd6f4) instead of the preview's lavender.
if swaylock --help 2>&1 | grep -q -- "--effect-blur"; then
  swaylock -f -C "$LOCKCFG" "${IMAGES[@]}" \
    --indicator-idle-visible \
    --clock \
    --timestr '%H:%M:%S' \
    --datestr '%a, %d/%m/%Y' 9>&- \
    || swaylock -f -C "$LOCKCFG" 9>&- || swaylock -f 9>&-
elif command -v swaylock >/dev/null 2>&1; then
  if [ "${#IMAGES[@]}" -gt 0 ]; then
    swaylock -f -C "$LOCKCFG" "${IMAGES[@]}" 9>&- || swaylock -f -C "$LOCKCFG" 9>&- || swaylock -f 9>&-
  else
    # no fortune-possible backgrounds (grim/magick failed): flat Mocha lock
    swaylock -f -C "$LOCKCFG" 9>&- || swaylock -f 9>&-
  fi
else
  echo "lock.sh: swaylock is not installed" >&2
  exit 1
fi

locked && blank_while_locked
exit 0
RICE_EOF
chmod +x "$BIN/lock.sh"

# ----------------------------------------------------------------------------
# sudo password feedback: show a "*" per keystroke at sudo's password
# prompt instead of nothing. Written via a temp file checked with
# `visudo -cf` before install - a malformed file in /etc/sudoers.d breaks
# sudo for everyone, so it's never written straight into place. Safe on
# any sudo >= 1.8.31 (the pwfeedback buffer overflow, CVE-2019-18634, was
# fixed there). Only affects sudo's own prompt - passwd/su/ssh/pinentry
# use their own prompts with no such option.
# ----------------------------------------------------------------------------
log "Enabling sudo password feedback (stars) (needs sudo)..."
PWFB_TMP="$(mktemp)"
echo 'Defaults pwfeedback' > "$PWFB_TMP"
if sudo visudo -cf "$PWFB_TMP" >/dev/null; then
  sudo install -m 0440 -o root -g root "$PWFB_TMP" /etc/sudoers.d/pwfeedback
else
  log "WARNING: pwfeedback sudoers snippet failed visudo validation, skipped"
fi
rm -f "$PWFB_TMP"

# ----------------------------------------------------------------------------
# 10b2. UPower critical-battery action - the backstop under battwatch.sh
# ----------------------------------------------------------------------------
# UPower acts on its own at critical battery even without a desktop
# environment, but distro defaults act only at ~2% with
# CriticalPowerAction=Auto/HybridSleep, which needs hibernation - not
# available with zram-only swap - so the laptop can just die instead. Set
# it explicitly: warn at 20%/8% and power off cleanly at 5%, matching the
# battwatch.sh pop-ups. Each key's active line is replaced, or the key is
# appended if it has none (the file's commented-out examples are left
# alone). Laptops only.
if ls -d /sys/class/power_supply/BAT* >/dev/null 2>&1 && [ -f /etc/UPower/UPower.conf ]; then
  log "Setting UPower critical-battery action to power off at 5% (needs sudo)..."
  for kv in UsePercentageForPolicy=true PercentageLow=20 PercentageCritical=8 PercentageAction=5 CriticalPowerAction=PowerOff; do
    k="${kv%%=*}"
    if grep -qE "^[[:space:]]*$k=" /etc/UPower/UPower.conf; then
      sudo sed -i -E "s|^[[:space:]]*$k=.*|$kv|" /etc/UPower/UPower.conf
    else
      echo "$kv" | sudo tee -a /etc/UPower/UPower.conf >/dev/null
    fi
  done
  sudo systemctl try-restart upower 2>/dev/null || true
fi

# ----------------------------------------------------------------------------
# 10c. DPMS-wake-after-resume hook - dropped on sway: swayidle's resume
#      hook re-powers the displays after suspend.
# ----------------------------------------------------------------------------
# (X11 DPMS-wake systemd-sleep hook dropped - swayidle handles resume on sway)

# ----------------------------------------------------------------------------
# 11a. Block-art screensaver (Terminal Text Effects) - Mod+Escape, and shown
#      automatically before an idle-triggered lock (see lock.sh --idle
#      above). Inspired by Omarchy's built-in one, same underlying tool
#      (`tte`) AND the same logo style Omarchy itself ships (a solid Unicode
#      half-block render, not typed ASCII letters), just run in a plain
#      fullscreen kitty window instead of Omarchy's Astal/AGS shell (which this
#      rice doesn't have an equivalent of).
# ----------------------------------------------------------------------------
log "Installing Terminal Text Effects (tte) via pipx for the screensaver..."
if command -v pipx >/dev/null 2>&1; then
  pipx install terminaltexteffects 2>/dev/null \
    || warn "pipx install terminaltexteffects failed - the screensaver (Mod+Escape, and before an idle lock) won't work until you run it manually."
else
  warn "pipx not found - skipping the screensaver's tte dependency. Install pipx and run 'pipx install terminaltexteffects' to enable it later."
fi

# Ookla's official speedtest CLI is the default engine of the App Menu's
# "Internet Speed Test" (speedtest.py) - same servers as speedtest.net, so the
# results match the website (speedtest-cli, the old unofficial client, picks bad
# servers). Static binary from Ookla, installed as ~/.local/bin/ookla-speedtest
# (not "speedtest", which pipx's speedtest-cli also claims). Its licence is NOT
# accepted here: speedtest.py asks the user on the first run. Optional - the
# speed test falls back to its Cloudflare engine without it.
if [ ! -x "$BIN/ookla-speedtest" ]; then
  case "$(uname -m)" in
    x86_64)  OOKLA_ARCH=x86_64 ;;
    aarch64) OOKLA_ARCH=aarch64 ;;
    *)       OOKLA_ARCH="" ;;
  esac
  if [ -n "$OOKLA_ARCH" ]; then
    OOKLA_TMP="$(mktemp -d)"
    if curl -fsSL -o "$OOKLA_TMP/ookla.tgz" \
         "https://install.speedtest.net/app/cli/ookla-speedtest-1.2.0-linux-$OOKLA_ARCH.tgz" \
       && tar -xzf "$OOKLA_TMP/ookla.tgz" -C "$OOKLA_TMP" speedtest \
       && install -m755 "$OOKLA_TMP/speedtest" "$BIN/ookla-speedtest"; then
      log "Installed Ookla's speedtest CLI (~/.local/bin/ookla-speedtest)."
    else
      warn "Could not install Ookla's speedtest CLI - the Internet Speed Test uses its Cloudflare engine."
    fi
    rm -rf "$OOKLA_TMP"
  fi
fi

log "Writing screensaver script..."
cat > "$BIN/screensaver.sh" <<'EOF'
#!/usr/bin/env bash
# Screensaver like Omarchy's: the distro name in block letters (Delta Corps
# Priest 1, the font of Omarchy's own logo), run through random effects by
# Terminal Text Effects (`tte`, pipx-installed) on black, on every monitor.
# Any key, click, scroll or mouse movement closes it on all of them.
#   screensaver.sh            run it in this terminal (normally started by
#                             lock.sh --screensaver, one per monitor)
#   screensaver.sh --logo     only create the logo if there is none
#   screensaver.sh --reset    write the default logo (set-screensaver-text.sh)
# The lock screen (lock-screen.qml) shows the same logo above the password.
# tte is pipx-installed into ~/.local/bin - which the swayidle context's PATH
# (the compositor's login-time snapshot) does NOT include.
export PATH="$HOME/.local/bin:$PATH"
LOGO="$HOME/.config/screensaver/logo.txt"
write_logo() {
  mkdir -p "$(dirname "$LOGO")"
  cat > "$LOGO" <<'LOGO_EOF'
                        ▄██████▄     ▄███████▄    ▄████████ ███▄▄▄▄
                       ███    ███   ███    ███   ███    ███ ███▀▀▀██▄
                       ███    ███   ███    ███   ███    █▀  ███   ███
                       ███    ███   ███    ███  ▄███▄▄▄     ███   ███
                       ███    ███ ▀█████████▀  ▀▀███▀▀▀     ███   ███
                       ███    ███   ███          ███    █▄  ███   ███
                       ███    ███   ███          ███    ███ ███   ███
                        ▀██████▀   ▄████▀        ██████████  ▀█   █▀

   ▄▄▄▄███▄▄▄▄      ▄████████ ███▄▄▄▄   ████████▄     ▄████████  ▄█   ▄█    █▄     ▄████████
 ▄██▀▀▀███▀▀▀██▄   ███    ███ ███▀▀▀██▄ ███   ▀███   ███    ███ ███  ███    ███   ███    ███
 ███   ███   ███   ███    ███ ███   ███ ███    ███   ███    ███ ███▌ ███    ███   ███    ███
 ███   ███   ███   ███    ███ ███   ███ ███    ███  ▄███▄▄▄▄██▀ ███▌ ███    ███   ███    ███
 ███   ███   ███ ▀███████████ ███   ███ ███    ███ ▀▀███▀▀▀▀▀   ███▌ ███    ███ ▀███████████
 ███   ███   ███   ███    ███ ███   ███ ███    ███ ▀███████████ ███  ███    ███   ███    ███
 ███   ███   ███   ███    ███ ███   ███ ███   ▄███   ███    ███ ███  ███    ███   ███    ███
  ▀█   ███   █▀    ███    █▀   ▀█   █▀  ████████▀    ███    ███ █▀    ▀██████▀    ███    █▀
                                                     ███    ███
LOGO_EOF
}
case "${1:-}" in
  --reset) write_logo; exit ;;
  --logo)  [ -s "$LOGO" ] || write_logo; exit ;;
esac
[ -s "$LOGO" ] || write_logo

# Mouse movement: turn on the terminal's any-motion mouse reporting (1003,
# SGR encoding 1006), so kitty writes an escape sequence to stdin whenever
# the pointer moves over the fullscreen window - and the keypress `read`
# below catches it like a key. This is what works on Wayland (sway/niri),
# where xdotool can't see the pointer. Reporting is switched off again on
# exit. The xdotool poll stays as a fallback for X11 terminals.
if [ -t 0 ] && [ -t 1 ]; then
  printf '\033[?1003h\033[?1006h'
  trap 'printf "\033[?1003l\033[?1006l"' EXIT
fi
# The xdotool poll is X11-only: under Wayland it reads XWayland's idea of the
# pointer, which only updates over X11 windows and can jump on its own.
if [ -n "${WAYLAND_DISPLAY:-}" ]; then
  mouse_pos() { :; }
else
  mouse_pos() { xdotool getmouselocation --shell 2>/dev/null | awk -F= '/^X=/{x=$2} /^Y=/{y=$2} END{print x, y}'; }
fi
LAST_POS="$(mouse_pos)"

# Opening (and going fullscreen) under a still pointer makes the terminal
# report a motion event - "\e[<35;col;rowM" - with no real movement, which
# closed the screensaver ~2 s after Mod+Escape. So motion reports only dismiss
# it once SETTLE_MS have passed AND the pointer cell differs from the last one
# seen; keys, clicks and scrolling dismiss immediately.
SETTLE_MS=1500
START_MS=$(( $(date +%s%N) / 1000000 ))
LAST_CELL=""
dismisses() {  # $1 = the bytes just read from stdin
  if [[ $1 =~ ^$'\e'\[\<([0-9]+)\;([0-9]+)\;([0-9]+)[Mm] ]]; then
    local b=${BASH_REMATCH[1]} cell="${BASH_REMATCH[2]};${BASH_REMATCH[3]}"
    if (( (b & 32) && (b & 3) == 3 )); then   # motion, no button held
      local now=$(( $(date +%s%N) / 1000000 ))
      if (( now - START_MS < SETTLE_MS )) || [ -z "$LAST_CELL" ] || [ "$cell" = "$LAST_CELL" ]; then
        LAST_CELL=$cell
        return 1
      fi
    fi
  fi
  return 0
}

# Closing one closes the screensaver on every monitor.
leave() {
  kill "$TTE_PID" 2>/dev/null
  pkill -f '[-]-(app-id|class)[= ]Screensaver' 2>/dev/null
  exit 0
}

# Omarchy's settings: black background, whole-screen canvas with the logo in
# the middle, 120 fps, every effect but dev_worm.
printf '\033]11;rgb:00/00/00\007\033[?25l'
while true; do
  # In the background, so input closes it at once instead of after the effect.
  tte --input-file "$LOGO" --frame-rate 120 \
    --canvas-width 0 --canvas-height 0 --reuse-canvas \
    --anchor-canvas c --anchor-text c \
    --random-effect --exclude-effects dev_worm \
    --no-eol --no-restore-cursor &
  TTE_PID=$!

  while kill -0 "$TTE_PID" 2>/dev/null; do
    if read -t 0.2 -n 1 -s KEY; then
      REST=""
      # An escape sequence (mouse report, arrow key...) arrives all at once.
      [ "$KEY" = $'\e' ] && read -t 0.05 -s REST
      if dismisses "$KEY$REST"; then leave; fi
    fi
    CUR_POS="$(mouse_pos)"
    if [ -n "$CUR_POS" ] && [ "$CUR_POS" != "$LAST_POS" ]; then leave; fi
  done
done
EOF
chmod +x "$BIN/screensaver.sh"
# logo.txt is generated lazily on first real run (see screensaver.sh above) -
# not pre-generated here, so there's only one copy of the block-art pipeline
# to keep in sync.

# ----------------------------------------------------------------------------
# 11b. Power menu (lock / shutdown / reboot / suspend / logout via rofi)
# ----------------------------------------------------------------------------
log "Writing power menu theme..."
cat > "$CONF/rofi/powermenu.rasi" <<'EOF'
* {
    base:     #1e1e2eff;
    mantle:   #181825ff;
    text:     #cdd6f4ff;
    subtext:  #a6adc8ff;
    mauve:    #cba6f7ff;
    surface0: #313244ff;

    background-color: @base;
    text-color: @text;
    font: "JetBrainsMono Nerd Font 11";
}

window {
    width: 560px;
    background-color: @base;
    border: 2px;
    border-color: @mauve;
    border-radius: 18px;
    padding: 24px;
}

mainbox {
    children: [ listview ];
}

listview {
    columns: 5;
    lines: 1;
    spacing: 10px;
    fixed-columns: true;
    scrollbar: false;
}

element {
    children: [ element-text ];
    padding: 26px;
    border-radius: 16px;
    background-color: @mantle;
}
element normal.normal {
    text-color: @text;
}
element selected {
    background-color: @surface0;
    border: 2px;
    border-color: @mauve;
    border-radius: 14px;
}
element-text {
    font: "JetBrainsMono Nerd Font 26";
    background-color: transparent;
    text-color: inherit;
    /* Nerd Font glyphs' advance width isn't visually symmetric around their
       ink - 0.5 (true center) renders visibly right-of-center, so this is
       nudged left. */
    horizontal-align: 0.32;
    vertical-align: 0.5;
}
EOF

log "Writing power menu script..."
cat > "$BIN/powermenu.sh" <<'EOF'
#!/usr/bin/env bash
# Icon-only menu (green=lock, cyan=suspend, yellow=logout, magenta=reboot,
# red=shutdown) - no labels, so there's no text to wrap/clip in a narrow
# column. rofi echoes back the exact line it displayed, so matching on the
# icon glyph itself (rather than a label string) is what identifies the
# selection here. Colors are read from kitty's current.conf (color1/2/3/5/6
# - the same ANSI palette ~/.local/bin/waybar-theme.sh keeps in sync with
# the active polybar/rofi theme) rather than hardcoded, so this menu
# retints along with everything else instead of always showing Catppuccin
# Mocha's own hex values regardless of the active theme.
KITTY_CURRENT="$HOME/.config/kitty/current.conf"
color() { awk -v c="$1" '$1==c {print $2}' "$KITTY_CURRENT"; }
GREEN="$(color color2)"
CYAN="$(color color6)"
YELLOW="$(color color3)"
MAGENTA="$(color color5)"
RED="$(color color1)"
choice=$(printf '<span foreground="%s" font="JetBrainsMono Nerd Font 26"></span>\n<span foreground="%s" font="JetBrainsMono Nerd Font 26"></span>\n<span foreground="%s" font="JetBrainsMono Nerd Font 26"></span>\n<span foreground="%s" font="JetBrainsMono Nerd Font 26"></span>\n<span foreground="%s" font="JetBrainsMono Nerd Font 26"></span>' \
  "$GREEN" "$CYAN" "$YELLOW" "$MAGENTA" "$RED" \
  | rofi -dmenu -markup-rows -i -p "" -theme ~/.config/rofi/current-powermenu.rasi)
case "$choice" in
  *""*)     ~/.local/bin/lock.sh ;;
  *""*)  systemctl suspend ;;
  *""*)   swaymsg exit ;;
  *""*)   systemctl reboot ;;
  *""*) systemctl poweroff ;;
esac
EOF
chmod +x "$BIN/powermenu.sh"

# ----------------------------------------------------------------------------
# 11c. Volume/brightness OSD (dunst progress-bar popup on each key press)
# ----------------------------------------------------------------------------
log "Writing volume/brightness OSD scripts..."
cat > "$BIN/osd-volume.sh" <<'EOF'
#!/usr/bin/env bash
# usage: osd-volume.sh up|down|mute
# Volume keys unmute first (raising a muted sink silently is confusing) and
# "up" is capped at 150% like the niri rice - pactl itself has no ceiling,
# so a held key would otherwise push the sink to 200-300% and clip.
cur_vol() { pactl get-sink-volume @DEFAULT_SINK@ | grep -oP '\d+%' | head -1 | tr -d '%'; }
case "${1:-}" in
  up)   pactl set-sink-mute @DEFAULT_SINK@ 0
        NEW=$(( $(cur_vol) + 5 )); [ "$NEW" -gt 150 ] && NEW=150
        pactl set-sink-volume @DEFAULT_SINK@ "${NEW}%" ;;
  down) pactl set-sink-mute @DEFAULT_SINK@ 0
        pactl set-sink-volume @DEFAULT_SINK@ -5% ;;
  mute) pactl set-sink-mute @DEFAULT_SINK@ toggle ;;
esac
VOL=$(pactl get-sink-volume @DEFAULT_SINK@ | grep -oP '\d+%' | head -1 | tr -d '%')
MUTED=$(pactl get-sink-mute @DEFAULT_SINK@ | awk '{print $2}')
if [ "$MUTED" = "yes" ]; then
  notify-send -h string:x-dunst-stack-tag:volume -h int:value:0 "Volume muted"
else
  notify-send -h string:x-dunst-stack-tag:volume -h int:value:"$VOL" "Volume: ${VOL}%"
fi
EOF
chmod +x "$BIN/osd-volume.sh"

cat > "$BIN/osd-brightness.sh" <<'EOF'
#!/usr/bin/env bash
# usage: osd-brightness.sh up|down
case "$1" in
  up)   brightnessctl set +5% ;;
  down) brightnessctl set 5%- ;;
esac
# brightnessctl -m info: device,class,currentvalue,percentage,maxvalue
PCT=$(brightnessctl -m info 2>/dev/null | cut -d, -f4 | tr -d '%')
notify-send -h string:x-dunst-stack-tag:brightness -h int:value:"$PCT" "Brightness: ${PCT}%"
EOF
chmod +x "$BIN/osd-brightness.sh"

# ensure ~/.local/bin is on PATH
if ! grep -q '.local/bin' "$HOME/.bashrc" 2>/dev/null; then
  echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$HOME/.bashrc"
  log "Added ~/.local/bin to PATH in .bashrc (source it or re-login)."
fi

# ----------------------------------------------------------------------------
# 11c2. Wi-Fi picker (rofi) - reachable by left-clicking the polybar
#       wireless widget.
# ----------------------------------------------------------------------------
log "Writing Wi-Fi picker script..."
cat > "$BIN/wifi-menu.sh" <<'EOF'
#!/usr/bin/env bash
# Rofi-based wifi picker - scans nearby networks and connects, unlike
# nm-connection-editor (which only edits already-saved connection
# profiles, and has no "browse nearby networks" view at all). Reuses
# current.rasi, the same rofi theme ~/.local/bin/waybar-theme.sh already
# keeps in sync with the active desktop theme, so this menu retints for
# free instead of needing its own GTK-theming project the way
# nm-connection-editor itself would (a real, ~6000-line, 156-color GTK3
# stylesheet - a much bigger job for a rarely-opened settings dialog than
# reusing rofi's own already-switchable theme here).
set -euo pipefail

ROFI_THEME="$HOME/.config/rofi/current.rasi"

# Best-effort rescan - a scan already in progress (e.g. NetworkManager's
# own periodic one) makes this fail with a harmless "Scanning not allowed
# immediately following previous scan" error; the list below just falls
# back to whatever NetworkManager already has cached from that scan.
nmcli device wifi rescan >/dev/null 2>&1 || true

# IN-USE/SSID/SECURITY/SIGNAL, sorted by signal descending (nmcli's own
# default sort) - dedupe by SSID keeping the first (=strongest) row seen,
# since the same network's multiple access points/bands all share one
# SSID and only need one menu entry. Skip blank SSIDs (hidden networks -
# nothing meaningful to connect to by name).
mapfile -t ROWS < <(
  nmcli -t -f IN-USE,SSID,SECURITY,SIGNAL device wifi list 2>/dev/null \
    | awk -F: '
        $2 == "" { next }
        !seen[$2]++ { print }
      '
)

if [ "${#ROWS[@]}" -eq 0 ]; then
  notify-send "Wi-Fi" "No networks found."
  exit 0
fi

declare -A SECURITY_OF SIGNAL_OF
MENU=""
CONNECTED_SSID=""
for row in "${ROWS[@]}"; do
  IFS=':' read -r inuse ssid security signal <<< "$row"
  SECURITY_OF["$ssid"]="$security"
  SIGNAL_OF["$ssid"]="$signal"
  if [ "$inuse" = "*" ]; then
    CONNECTED_SSID="$ssid"
    MENU+="${ssid} (connected)"$'\n'
  elif [ -z "$security" ] || [ "$security" = "--" ]; then
    MENU+="${ssid}"$'\n'
  else
    MENU+="${ssid} 󰌾"$'\n'
  fi
done

CHOSEN_LINE="$(printf '%s' "$MENU" | rofi -dmenu -i -p "Wi-Fi" -theme "$ROFI_THEME")"
[ -z "$CHOSEN_LINE" ] && exit 0

# Strip the decorations added above to recover the real SSID for lookup.
SSID="${CHOSEN_LINE%% 󰌾}"
SSID="${SSID%% (connected)}"

if [ "$SSID" = "$CONNECTED_SSID" ]; then
  notify-send "Wi-Fi" "Already connected to \"$SSID\"."
  exit 0
fi

# A saved connection profile (from a previous successful connect) already
# has whatever credentials it needs - reuse it directly rather than
# prompting for a password NetworkManager doesn't actually need again.
if nmcli -t -f NAME connection show 2>/dev/null | grep -Fxq "$SSID"; then
  if nmcli connection up "$SSID" >/dev/null 2>&1; then
    notify-send "Wi-Fi" "Connected to \"$SSID\"."
  else
    notify-send "Wi-Fi" "Failed to connect to \"$SSID\"."
  fi
  exit 0
fi

SECURITY="${SECURITY_OF[$SSID]:-}"
if [ -z "$SECURITY" ] || [ "$SECURITY" = "--" ]; then
  if nmcli device wifi connect "$SSID" >/dev/null 2>&1; then
    notify-send "Wi-Fi" "Connected to \"$SSID\"."
  else
    notify-send "Wi-Fi" "Failed to connect to \"$SSID\"."
  fi
  exit 0
fi

PASSWORD="$(rofi -dmenu -password -i -p "Password for $SSID" -theme "$ROFI_THEME")"
[ -z "$PASSWORD" ] && exit 0

# Connect WITHOUT the passphrase on nmcli's command line (any local user can
# read /proc/<pid>/cmdline): create the profile without a secret, then hand
# the PSK to `connection up` through passwd-file on a private fd. A profile
# created here is removed again if the connection fails (wrong password).
KEYMGMT=wpa-psk
case "$SECURITY" in *WPA3*) case "$SECURITY" in *WPA1*|*WPA2*) ;; *) KEYMGMT=sae ;; esac ;; esac
CREATED=0
if ! nmcli -g NAME connection show 2>/dev/null | grep -Fxq -- "$SSID"; then
  nmcli connection add type wifi con-name "$SSID" ssid "$SSID" \
    wifi-sec.key-mgmt "$KEYMGMT" >/dev/null 2>&1 && CREATED=1
fi
if nmcli connection up id "$SSID" passwd-file /dev/fd/3 \
     3<<<"802-11-wireless-security.psk:$PASSWORD" >/dev/null 2>&1; then
  notify-send "Wi-Fi" "Connected to \"$SSID\"."
else
  [ "$CREATED" = 1 ] && nmcli connection delete id "$SSID" >/dev/null 2>&1
  notify-send "Wi-Fi" "Failed to connect to \"$SSID\" - wrong password?"
fi
EOF
chmod +x "$BIN/wifi-menu.sh"

# ----------------------------------------------------------------------------
# 11d. Screensaver logo setter (text or image -> block art) - reachable from
#      the app menu below, and standalone as its own script.
# ----------------------------------------------------------------------------
log "Writing screensaver logo setter script..."
cat > "$BIN/set-screensaver-text.sh" <<'EOF'
#!/usr/bin/env bash
# Set the screensaver logo (~/.config/screensaver/logo.txt) from either
# typed text or an image file - both converted to the same solid Unicode
# half-block art (█▀▄) the default logo uses in screensaver.sh. Matches
# Omarchy's own screensaver branding (`omarchy branding screensaver
# text|image`), just as one plain script instead of a subcommand.
#
# Usage:
#   set-screensaver-text.sh                  # prompts for text or an image path
#   set-screensaver-text.sh "some text"      # renders that text directly
#   set-screensaver-text.sh path/to/logo.png # converts that image directly (png/svg/jpg/...)
#                                             # ~ and quoted/drag-dropped paths work too
#
# Image mode is a monochrome silhouette render (1-bit threshold, no
# grayscale/color survives) - great for logos/icons/simple line art, same
# as Omarchy's own transcoder; a detailed photo will come out as a crude
# blob, not something with real detail. Assumes a dark subject on a light
# background (or real transparency, like an icon's alpha channel) - there's
# no --invert equivalent here for a light-subject-on-dark-photo yet.
#
# Overwrites $LOGO every run - that's intentional here (unlike
# screensaver.sh's own default logo, which is only written if
# missing).
set -euo pipefail

LOGO="$HOME/.config/screensaver/logo.txt"
FONT="/usr/share/fonts/truetype/nerd-fonts/JetBrainsMonoNerdFont-Bold.ttf"

if ! command -v magick >/dev/null 2>&1; then
  echo "ImageMagick (magick) is not installed." >&2
  echo "  Ubuntu/Debian: sudo apt install imagemagick" >&2
  echo "  OpenMandriva:  sudo dnf install imagemagick" >&2
  echo "  Arch:          sudo pacman -S imagemagick" >&2
  exit 1
fi

mkdir -p "$(dirname "$LOGO")"

INPUT="${1:-}"
if [ -z "$INPUT" ]; then
  read -r -p "Screensaver text, a path to an image, or 'reset' for the distro default: " INPUT
fi
if [ -z "$INPUT" ]; then
  echo "Nothing entered, leaving $LOGO unchanged." >&2
  exit 1
fi

# Accept paths exactly as they get typed or drag-dropped: strip
# wrapping quotes and expand a leading ~. Neither the read prompt nor
# a quoted argument expands ~, and an unexpanded path fails the -f
# test below - falling through to text mode and rendering the file
# NAME as the art instead of the image.
case "$INPUT" in
  \"*\"|\'*\') INPUT="${INPUT#?}"; INPUT="${INPUT%?}" ;;
esac
if [ "$INPUT" = "~" ]; then
  INPUT="$HOME"
elif [ "${INPUT:0:2}" = "~/" ]; then
  INPUT="$HOME/${INPUT:2}"  # slice, not ${INPUT#~}: the ~ pattern
  # tilde-expands inside ${#} and strips nothing
fi

TMP_PNG="$(mktemp --suffix=.png)"
trap 'rm -f "$TMP_PNG"' EXIT

# Two source pixel rows -> one terminal row, using a half-block glyph
# (█ both on, ▀ top only, ▄ bottom only, space neither) - identical to the
# conversion Omarchy uses for its own logo.
to_block_art() {
  awk '
    BEGIN { block["11"]="█"; block["10"]="▀"; block["01"]="▄"; block["00"]=" " }
    { sub(/#.*/, ""); for (i = 1; i <= NF; i++) token[++n] = $i }
    END {
      w = token[2]; h = token[3]; off = 4
      for (y = 0; y < h; y += 2) {
        line = ""
        for (x = 0; x < w; x++) {
          top = token[off + (y * w) + x]
          bottom = (y + 1 < h) ? token[off + ((y + 1) * w) + x] : 0
          line = line block[top bottom]
        }
        sub(/[ ]+$/, "", line)
        print line
      }
    }'
}

if [ "$(printf '%s' "$INPUT" | tr '[:upper:]' '[:lower:]')" = "reset" ]; then
  # Reset mode - the default logo (the distro name) lives in screensaver.sh.
  "$HOME/.local/bin/screensaver.sh" --reset
elif [ -f "$INPUT" ]; then
  # Image mode. Real transparency (an icon/logo on a clear background) is
  # the mask if present - dark pixels are already threshold-negated
  # correctly. Otherwise
  # (a flattened PNG/JPG/photo with no alpha channel) fall back to
  # grayscale + threshold with NO negate, since dark-subject-on-light-
  # background needs the opposite polarity from the alpha-mask case -
  # verified against a real black-shape-on-white test image, not assumed.
  read -r ALPHA_MIN ALPHA_MAX <<<"$(magick -background none "$INPUT" -alpha extract -format '%[fx:minima] %[fx:maxima]' info: 2>/dev/null)"
  USE_ALPHA=false
  if awk -v min="${ALPHA_MIN:-1}" -v max="${ALPHA_MAX:-0}" 'BEGIN { exit !(min < 0.999 && max > min) }'; then
    USE_ALPHA=true
  fi
  if [ "$USE_ALPHA" = true ]; then
    magick -background none "$INPUT" -auto-orient \
      -alpha extract -alpha off -bordercolor black -border 1 -trim +repage \
      -resize 80x52 -threshold 50% -negate -compress none pbm:- 2>/dev/null \
      | to_block_art >"$LOGO"
  else
    magick -background none "$INPUT" -auto-orient \
      -alpha remove -alpha off -colorspace Gray \
      -bordercolor black -border 1 -trim +repage \
      -resize 80x52 -threshold 50% -compress none pbm:- 2>/dev/null \
      | to_block_art >"$LOGO"
  fi
else
  # Text mode. Point size is tuned so short phrases end up roughly the same
  # visual scale as the default block logo (which targets an 80-column
  # canvas) once resized below - longer text just shrinks further to fit,
  # same tradeoff arbitrarily-sized source images have above.
  FONT_ARGS=()
  [ -f "$FONT" ] && FONT_ARGS=(-font "$FONT") # else ImageMagick's own default
  magick -background none -fill white "${FONT_ARGS[@]}" -pointsize 120 \
    label:"$INPUT" "$TMP_PNG"
  magick "$TMP_PNG" -auto-orient \
    -alpha extract -alpha off -bordercolor black -border 1 -trim +repage \
    -resize 80x52 -threshold 50% -negate -compress none pbm:- 2>/dev/null \
    | to_block_art >"$LOGO"
fi

if [ ! -s "$LOGO" ]; then
  echo "Block-art conversion produced nothing." >&2
  exit 1
fi

echo
echo "Preview:"
cat "$LOGO"
echo
echo "Saved to $LOGO — screensaver.sh will pick it up on next run."
EOF
chmod +x "$BIN/set-screensaver-text.sh"

# ----------------------------------------------------------------------------
# 11d3. AI window startup folder - reachable from the app menu below, and
#       standalone as its own script. Stores a single path in a plain text
#       file that ai-window-toggle.sh reads on every fresh launch (passed
#       to `vibe --workdir`, its own documented flag for scoping which
#       directory it treats as the project root - not a plain `cd`, so it
#       works the same regardless of what shell/rc ends up running kitty).
#       Only takes effect for a NEW AI window - same "applies at creation
#       time, not retroactively" caveat as everything else in this rice
#       that isn't live-recolored/reloaded (border colors, for_window
#       rules); an already-running session keeps whatever folder it
#       started with until you close and reopen it.
# ----------------------------------------------------------------------------
log "Writing AI window startup-folder script..."
cat > "$BIN/set-ai-window-folder.sh" <<'EOF'
#!/usr/bin/env bash
# Sets the folder Mistral Vibe CLI starts in the next time Mod+a launches a
# fresh AI window (see ai-window-toggle.sh). `read -e -i` gives readline
# tab-completion and a pre-filled, editable default - same interactive
# style as set-screensaver-text.sh's own prompt, just editable in place
# instead of typed from scratch.
set -euo pipefail

CONF_DIR="$HOME/.config/ai-window"
WORKDIR_FILE="$CONF_DIR/workdir"
mkdir -p "$CONF_DIR"

CURRENT="$(cat "$WORKDIR_FILE" 2>/dev/null || echo "$HOME")"
echo "AI window startup folder is currently: $CURRENT"
read -r -e -i "$CURRENT" -p "New startup folder (tab-completes): " INPUT
INPUT="${INPUT:-$CURRENT}"
# read -e doesn't expand a leading ~ itself - do it manually before the
# directory check below, same as any other path a user might type here.
INPUT="${INPUT/#\~/$HOME}"

if [ ! -d "$INPUT" ]; then
  echo "Not a directory: $INPUT" >&2
  echo
  echo "Press any key to close..."
  read -r -n 1 -s
  exit 1
fi

echo "$INPUT" > "$WORKDIR_FILE"
echo "AI window will now start in: $INPUT"
echo
echo "Press any key to close..."
read -r -n 1 -s
EOF
chmod +x "$BIN/set-ai-window-folder.sh"

# ----------------------------------------------------------------------------
# 11e1. Polybar theme switcher - reachable from the app menu below, and
#       standalone as its own script.
# ----------------------------------------------------------------------------
log "Writing polybar theme switcher script..."
cat > "$BIN/waybar-theme.sh" <<'RICE_EOF'
#!/usr/bin/env bash
# Lists available themes (~/.config/waybar/themes/*/) via rofi and, on
# selection, applies matching waybar + rofi + kitty + starship + dunst + sway
# border-color themes together, so one pick retints the whole desktop instead
# of just the bar. Each is its own COMPLETE, standalone config (a waybar
# config.jsonc + style.css, a rofi .rasi pair, a kitty color .conf, a starship
# .toml, a dunst dunstrc, a sway client.* border fragment) applied with a plain
# file copy. One pick retints the whole desktop.
#
# Usage:
#   waybar-theme.sh          # prompts: preview picker, else rofi
#   waybar-theme.sh <name>   # applies themes/<name> directly, no prompt
set -euo pipefail

WAYBAR_THEMES_DIR="$HOME/.config/waybar/themes"
WAYBAR_CONFIG="$HOME/.config/waybar/config.jsonc"
WAYBAR_STYLE="$HOME/.config/waybar/style.css"
ROFI_THEMES_DIR="$HOME/.config/rofi/themes"
ROFI_CURRENT="$HOME/.config/rofi/current.rasi"
ROFI_POWERMENU_CURRENT="$HOME/.config/rofi/current-powermenu.rasi"
KITTY_THEMES_DIR="$HOME/.config/kitty/themes"
KITTY_CURRENT="$HOME/.config/kitty/current.conf"
STARSHIP_THEMES_DIR="$HOME/.config/starship/themes"
STARSHIP_CURRENT="$HOME/.config/starship.toml"
DUNST_THEMES_DIR="$HOME/.config/dunst/themes"
DUNST_CURRENT="$HOME/.config/dunst/dunstrc"
# The per-theme border fragments (client.* color lines) are valid sway
# syntax; the sway config includes the written current-borders.conf. Keyed
# by base name (no -square/-numbered/-alt).
SWAY_THEMES_DIR="$HOME/.config/sway/themes"
SWAY_CURRENT="$HOME/.config/sway/current-borders.conf"
mkdir -p "$HOME/.config/sway"
NVIM_COLORS_DIR="$HOME/.config/nvim/colors"
NVIM_CURRENT="$NVIM_COLORS_DIR/current.lua"
# The active theme's name; seeded by section 6 and re-written on every pick.
CURRENT_THEME_FILE="$HOME/.config/waybar/current-theme-name"
# Prefix of the active theme in the picker; the others get two spaces.
MARK="● "

mapfile -t THEME_DIRS < <(find "$WAYBAR_THEMES_DIR" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort)
if [ "${#THEME_DIRS[@]}" -eq 0 ]; then
  notify-send "Desktop Theme" "No themes found in $WAYBAR_THEMES_DIR"
  exit 1
fi

NAMES=()
for d in "${THEME_DIRS[@]}"; do
  NAMES+=("$(basename "$d")")
done

ACTIVE=""
[ -f "$CURRENT_THEME_FILE" ] && ACTIVE="$(cat "$CURRENT_THEME_FILE")"

CHOSEN="${1:-}"
# Preferred picker: a GTK window with a picture of every bar
# (waybar-theme-picker.py; pictures in ~/.local/share/waybar-theme-previews,
# downloaded by the installer). Exit 1 = cancelled; anything else (no GTK 4,
# no pictures) falls through to the plain rofi list below.
PREVIEWS="$HOME/.local/share/waybar-theme-previews"
if [ -z "$CHOSEN" ] && [ -x "$HOME/.local/bin/waybar-theme-picker.py" ] \
   && compgen -G "$PREVIEWS/*.png" >/dev/null; then
  # (set -e: capture the status instead of letting a non-zero one end the script)
  PICKED="$("$HOME/.local/bin/waybar-theme-picker.py" --themes "$WAYBAR_THEMES_DIR" \
    --previews "$PREVIEWS" --active "$ACTIVE")" && rc=0 || rc=$?
  case $rc in
    0) CHOSEN="$PICKED" ;;
    1) exit 0 ;;
  esac
fi
if [ -z "$CHOSEN" ]; then
  # Two steps, like the preview picker: "Desktop Themes \ <category>", then a
  # theme in it. A theme's category is the first line of themes/<name>/category
  # (written by the installer); no file means HANCORE. Japan, Soft and Custom are always offered.
  declare -A CAT_OF=()
  CATS=(HANCORE Japan Soft Custom)
  for n in "${NAMES[@]}"; do
    c="HANCORE"
    if [ -f "$WAYBAR_THEMES_DIR/$n/category" ]; then
      read -r c < "$WAYBAR_THEMES_DIR/$n/category" || true
      case "${c,,}" in hancore|"") c="HANCORE" ;; japan) c="Japan" ;; soft) c="Soft" ;; custom) c="Custom" ;; esac
    fi
    CAT_OF[$n]="$c"
    [[ " ${CATS[*]} " == *" $c "* ]] || CATS+=("$c")
  done
  CAT_LINES=()
  for c in "${CATS[@]}"; do
    cnt=0
    for n in "${NAMES[@]}"; do [ "${CAT_OF[$n]}" = "$c" ] && cnt=$((cnt + 1)); done
    if [ -n "$ACTIVE" ] && [ "${CAT_OF[$ACTIVE]:-}" = "$c" ]; then
      CAT_LINES+=("$MARK$c  ($cnt)")
    else
      CAT_LINES+=("  $c  ($cnt)")
    fi
  done
  CAT="$(printf '%s\n' "${CAT_LINES[@]}" | rofi -dmenu -i -p "Desktop Themes" -theme "$ROFI_CURRENT")" || exit 0
  CAT="${CAT#"$MARK"}"
  CAT="${CAT#  }"
  CAT="${CAT%  (*}"
  [ -z "$CAT" ] && exit 0
  DISPLAY_LINES=()
  for n in "${NAMES[@]}"; do
    [ "${CAT_OF[$n]}" = "$CAT" ] || continue
    if [ "$n" = "$ACTIVE" ]; then
      DISPLAY_LINES+=("$MARK$n")
    else
      DISPLAY_LINES+=("  $n")
    fi
  done
  if [ "${#DISPLAY_LINES[@]}" -eq 0 ]; then
    notify-send "Desktop Theme" "No themes in $CAT yet - a theme is listed there when ~/.config/waybar/themes/<name>/category says $CAT"
    exit 0
  fi
  PICKED="$(printf '%s\n' "${DISPLAY_LINES[@]}" | rofi -dmenu -i -p "Desktop Themes \\ $CAT" -theme "$ROFI_CURRENT")" || exit 0
  # Strip the exact prefix that line got (the marker or two spaces) - not a
  # fixed character count, which broke when the two prefixes differed.
  CHOSEN="${PICKED#"$MARK"}"
  CHOSEN="${CHOSEN#  }"
fi
[ -z "$CHOSEN" ] && exit 0

WAYBAR_DIR="$WAYBAR_THEMES_DIR/$CHOSEN"
ROFI_FILE="$ROFI_THEMES_DIR/$CHOSEN.rasi"
ROFI_POWERMENU_FILE="$ROFI_THEMES_DIR/$CHOSEN-powermenu.rasi"
KITTY_FILE="$KITTY_THEMES_DIR/$CHOSEN.conf"
STARSHIP_FILE="$STARSHIP_THEMES_DIR/$CHOSEN.toml"
DUNST_FILE="$DUNST_THEMES_DIR/$CHOSEN.dunstrc"
# -square/-numbered/-alt are bar-only variants - strip to the base rice name
# for the GTK/sway/nvim palettes (no corner-rounding concept in those).
BASE_NAME="${CHOSEN%-square}"
BASE_NAME="${BASE_NAME%-numbered}"
BASE_NAME="${BASE_NAME%-alt}"
SWAY_FILE="$SWAY_THEMES_DIR/$BASE_NAME.conf"

if [ ! -d "$WAYBAR_DIR" ]; then
  notify-send "Desktop Theme" "No such theme: $CHOSEN"
  exit 1
fi

# Record the pick up front (not at the end): a mid-switch failure under
# set -e would otherwise leave the name file pointing at the previous
# theme while the bar already runs the new one.
echo "$CHOSEN" > "$CURRENT_THEME_FILE"

# GTK3/GTK4 theme - "-square" variants share the base rice's palette, so a real
# GTK theme only ever exists as Rice-<base-name>. Export before relaunching the
# bar so freshly-forked apps inherit it immediately (no logout).
GTK_BASE="$BASE_NAME"
if [ -d "$HOME/.themes/Rice-$GTK_BASE/gtk-3.0" ]; then
  export GTK_THEME="Rice-$GTK_BASE"
  gsettings set org.gnome.desktop.interface gtk-theme "Rice-$GTK_BASE"
  [ -f "$HOME/.config/gtk-3.0/settings.ini" ] && sed -i "s/^gtk-theme-name=.*/gtk-theme-name=Rice-$GTK_BASE/" "$HOME/.config/gtk-3.0/settings.ini"
  [ -f "$HOME/.config/gtk-4.0/settings.ini" ] && sed -i "s/^gtk-theme-name=.*/gtk-theme-name=Rice-$GTK_BASE/" "$HOME/.config/gtk-4.0/settings.ini"
  if [ -f "$HOME/.config/environment.d/gtk-theme.conf" ]; then
    sed -i "s/^GTK_THEME=.*/GTK_THEME=Rice-$GTK_BASE/" "$HOME/.config/environment.d/gtk-theme.conf"
    systemctl --user set-environment GTK_THEME="Rice-$GTK_BASE" 2>/dev/null || true
  fi
else
  notify-send "Desktop Theme" "No GTK theme Rice-$GTK_BASE for $CHOSEN, keeping previous"
fi

cp "$WAYBAR_DIR/config.jsonc" "$WAYBAR_CONFIG"
cp "$WAYBAR_DIR/style.css" "$WAYBAR_STYLE"
# The HANCORE theme styles @import "../omarchy/current/theme/waybar.css"
# for their @background/@foreground/@transparent - copy this theme's own
# palette there too, so the bar follows the switch (a theme without a
# palette.css - e.g. one of the old rice's own - is skipped, no breakage).
if [ -f "$WAYBAR_DIR/palette.css" ]; then
  mkdir -p "$HOME/.config/omarchy/current/theme"
  cp "$WAYBAR_DIR/palette.css" "$HOME/.config/omarchy/current/theme/waybar.css"
fi
# Some themes @import a sibling palette by RELATIVE path (e.g. v2.1's
# `@import "./rose-pine.css"`, or a `colors.css`). style.css is copied to
# ~/.config/waybar/, so a relative `./` import resolves against that dir, not
# the theme dir - copy every sibling .css there too, or the import fails and
# waybar drops the ENTIRE stylesheet (the bar renders unstyled/blank).
for __css in "$WAYBAR_DIR"/*.css; do
  [ -f "$__css" ] || continue
  [ "$(basename "$__css")" = "style.css" ] && continue
  cp "$__css" "$HOME/.config/waybar/"
done
~/.local/bin/waybar-launch.sh

if [ -f "$ROFI_FILE" ]; then
  cp "$ROFI_FILE" "$ROFI_CURRENT"
else
  notify-send "Desktop Theme" "No rofi theme for $CHOSEN, keeping previous"
fi
if [ -f "$ROFI_POWERMENU_FILE" ]; then
  cp "$ROFI_POWERMENU_FILE" "$ROFI_POWERMENU_CURRENT"
else
  notify-send "Desktop Theme" "No rofi powermenu theme for $CHOSEN, keeping previous"
fi

if [ -f "$KITTY_FILE" ]; then
  cp "$KITTY_FILE" "$KITTY_CURRENT"
  for sock in /tmp/kitty-mgns-*; do
    [ -S "$sock" ] || continue
    kitty @ --to "unix:$sock" set-colors -a "$KITTY_CURRENT" >/dev/null 2>&1 || true
  done
else
  notify-send "Desktop Theme" "No kitty theme for $CHOSEN, keeping previous"
fi

if [ -f "$STARSHIP_FILE" ]; then
  cp "$STARSHIP_FILE" "$STARSHIP_CURRENT"
else
  notify-send "Desktop Theme" "No starship theme for $CHOSEN, keeping previous"
fi

if [ -f "$DUNST_FILE" ]; then
  cp "$DUNST_FILE" "$DUNST_CURRENT"
  dunstctl reload >/dev/null 2>&1 || true
else
  notify-send "Desktop Theme" "No dunst theme for $CHOSEN, keeping previous"
fi

if [ -f "$SWAY_FILE" ]; then
  cp "$SWAY_FILE" "$SWAY_CURRENT"
  # sway re-reads the whole config (incl. the `include current-borders.conf`
  # line) on reload without disturbing the current layout or scratchpad state.
  swaymsg reload >/dev/null 2>&1 || true
  # Floating-bar themes (gh0stzk-*) can reserve room with `gaps top/bottom`;
  # sway applies config gaps only to workspaces created AFTER reload, so set
  # them on existing workspaces at runtime too. A theme without them gets the
  # config's own outer gap back.
  outer="$(sed -n 's/^gaps outer \([0-9]*\).*/\1/p' "$HOME/.config/sway/config" | head -1)"
  top="$(sed -n 's/^gaps top \([0-9]*\).*/\1/p' "$SWAY_CURRENT" | tail -1)"
  bottom="$(sed -n 's/^gaps bottom \([0-9]*\).*/\1/p' "$SWAY_CURRENT" | tail -1)"
  swaymsg "gaps top all set ${top:-${outer:-0}}; gaps bottom all set ${bottom:-${outer:-0}}" >/dev/null 2>&1 || true
else
  notify-send "Desktop Theme" "No sway border theme for $CHOSEN, keeping previous"
fi

# cliamp (Mod+m) and Mistral Vibe (Mod+a) draw their own colors on top of
# kitty's - bring them in line with the kitty/border files just applied.
~/.local/bin/app-theme-sync.sh || true

NVIM_FILE="$NVIM_COLORS_DIR/rice-$BASE_NAME.lua"
if [ -f "$NVIM_FILE" ]; then
  cp "$NVIM_FILE" "$NVIM_CURRENT"
  for sock in /tmp/nvim-mgns-*; do
    [ -S "$sock" ] || continue
    nvim --server "$sock" --remote-expr 'v:lua.vim.cmd("colorscheme current")' >/dev/null 2>&1 || true
  done
else
  notify-send "Desktop Theme" "No neovim theme for $BASE_NAME, keeping previous"
fi

# cmux follows the desktop theme when its auto-follow mode is on
# (cmux-theme sync is a no-op unless the user ran `cmux-theme auto`).
if command -v cmux-theme >/dev/null 2>&1; then
  cmux-theme sync >/dev/null 2>&1 || true
fi

notify-send "Desktop Theme" "Switched to $CHOSEN"
RICE_EOF
chmod +x "$BIN/waybar-theme.sh"

log "Writing app-theme-sync.sh..."
cat > "$BIN/app-theme-sync.sh" <<'EOF'
#!/usr/bin/env bash
# Brings the terminal apps that draw their OWN colors in line with the
# active desktop theme - kitty's colors alone don't reach them. Run by
# waybar-theme.sh after every theme switch (and once by the setup script),
# reading the theme's kitty palette and sway focused-border color that
# waybar-theme.sh has just put in place.
#   - cliamp (Mod+m): a custom theme, ~/.config/cliamp/themes/rice.toml
#     (cliamp's own custom-theme format; no bg, so the themed kitty
#     background shows through), selected in its config and applied live
#     to a running player via `cliamp theme rice`, which re-reads the file
#   - Mistral Vibe (Mod+a): Textual's ansi-dark/ansi-light theme, which
#     draws with the terminal's 16 colors - kitty's live recolor then
#     reaches it too, even mid-session. light vs dark from the background.
#   - Strata (Mod+E file manager): a custom theme in its own TOML format
#     (~/.config/strata/themes/rice.toml), live-reloaded by the app.
#   - Hayabune (Gmail + Calendar client): a theme file of plain color
#     tokens (~/.config/hayabune/themes/rice.toml), live-reloaded by the app.
KITTY_CURRENT="$HOME/.config/kitty/current.conf"
BORDERS_CURRENT="$HOME/.config/sway/current-borders.conf"
[ -f "$KITTY_CURRENT" ] || exit 0
kc() { awk -v k="$1" '$1 == k { print $2; exit }' "$KITTY_CURRENT"; }
hex() { [[ "$1" =~ ^#[0-9A-Fa-f]{6}$ ]] && printf '%s' "$1" || printf '%s' "$2"; }

# set_toml_key <file> <key> <value>: a top-level `key = "value"`, replaced
# if present, else put first (before any [section], where top-level keys go)
set_toml_key() {
  local f="$1" k="$2" v="$3"
  mkdir -p "$(dirname "$f")"
  if [ ! -f "$f" ]; then
    printf '%s = "%s"\n' "$k" "$v" > "$f"
  elif grep -q "^$k[[:space:]]*=" "$f"; then
    sed -i "s|^$k[[:space:]]*=.*|$k = \"$v\"|" "$f"
  else
    sed -i "1i $k = \"$v\"" "$f"
  fi
}

fg="$(hex "$(kc foreground)" '#cdd6f4')"
accent="$(hex "$(awk '/^client.focused /{ print $2; exit }' "$BORDERS_CURRENT" 2>/dev/null)" "$(hex "$(kc color5)" "$fg")")"

# Light or dark, from the theme's background. Everything that only knows those
# two (libadwaita, browsers, Electron apps) follows this one setting.
theme_bg="$(hex "$(kc background)" '#1e1e2e')"
if [ $(( (16#${theme_bg:1:2} * 299 + 16#${theme_bg:3:2} * 587 + 16#${theme_bg:5:2} * 114) / 1000 )) -gt 140 ]; then
  theme_mode=light
else
  theme_mode=dark
fi
gsettings set org.gnome.desktop.interface color-scheme "prefer-$theme_mode" 2>/dev/null || true
for f in "$HOME/.config/gtk-3.0/settings.ini" "$HOME/.config/gtk-4.0/settings.ini"; do
  [ -f "$f" ] && sed -i "s/^gtk-application-prefer-dark-theme=.*/gtk-application-prefer-dark-theme=$([ "$theme_mode" = dark ] && echo 1 || echo 0)/" "$f"
done
# Icons: a "-Dark" icon set draws pale symbols, invisible on a light theme. Use
# its light sibling meanwhile, and put the user's own pick back on the next dark
# theme (unless they chose another set in between).
icon_state="$HOME/.config/rice/icon-theme-dark"
icon_now="$(gsettings get org.gnome.desktop.interface icon-theme 2>/dev/null | tr -d "'")"
icon_new=""
icon_light_of() {
  local stem="${1%-[Dd]ark}" c d
  for c in "$stem-Light" "$stem-light" "$stem"; do
    for d in "$HOME/.local/share/icons" "$HOME/.icons" /usr/share/icons; do
      # a cursor-only folder of that name doesn't count
      [ -f "$d/$c/index.theme" ] && grep -q '^Directories=' "$d/$c/index.theme" \
        && { printf '%s' "$c"; return; }
    done
  done
}
if [ "$theme_mode" = light ]; then
  if [[ "$icon_now" == *-[Dd]ark ]]; then
    icon_new="$(icon_light_of "$icon_now")"
    [ -n "$icon_new" ] && { mkdir -p "${icon_state%/*}"; printf '%s\n' "$icon_now" > "$icon_state"; }
  fi
elif [ -f "$icon_state" ]; then
  icon_was="$(cat "$icon_state")"
  [ "$icon_now" = "$(icon_light_of "$icon_was")" ] && icon_new="$icon_was"
  rm -f "$icon_state"
fi
if [ -n "$icon_new" ]; then
  gsettings set org.gnome.desktop.interface icon-theme "$icon_new" 2>/dev/null || true
  for f in "$HOME/.config/gtk-3.0/settings.ini" "$HOME/.config/gtk-4.0/settings.ini"; do
    [ -f "$f" ] && sed -i "s/^gtk-icon-theme-name=.*/gtk-icon-theme-name=$icon_new/" "$f"
  done
fi

if command -v cliamp >/dev/null 2>&1; then
  mkdir -p "$HOME/.config/cliamp/themes"
  cat > "$HOME/.config/cliamp/themes/rice.toml" <<TOML
# Written by ~/.local/bin/app-theme-sync.sh from the active desktop theme
accent = "$accent"
bright_fg = "$fg"
fg = "$(hex "$(kc color8)" "$fg")"
green = "$(hex "$(kc color2)" '#a6e3a1')"
yellow = "$(hex "$(kc color3)" '#f9e2af')"
red = "$(hex "$(kc color1)" '#f38ba8')"
TOML
  set_toml_key "$HOME/.config/cliamp/config.toml" theme rice
  pgrep -x cliamp >/dev/null && cliamp theme rice >/dev/null 2>&1
fi

if [ -x "$HOME/.local/bin/strata-files" ]; then
  # Strata ignores desktop GTK themes by design (it pins GTK to its own
  # built-in theme and drops GTK_THEME), so it gets themed through its
  # own custom-theme TOML instead: nine semantic tokens written from
  # the live kitty/border palette, selected once in settings.toml, and
  # live-reloaded whenever this file changes (matugen-style - a running
  # Strata re-tints every open window without a restart). Token mapping:
  # the kitty palette carries base/surface1/surface2 as background/
  # color0/color8, so surface is stepped between them and border blends
  # background with surface2; dim text is subtext (color15), danger red.
  bg_s="$(hex "$(kc background)" '#1e1e2e')"
  sur1_s="$(hex "$(kc color0)" '#4b4e55')"
  sur2_s="$(hex "$(kc color8)" '#585b70')"
  mixhex() {
    local t="${3:-50}"
    local ar=$((16#${1:1:2})) ag=$((16#${1:3:2})) ab=$((16#${1:5:2}))
    local br=$((16#${2:1:2})) bgx=$((16#${2:3:2})) bb=$((16#${2:5:2}))
    printf '#%02x%02x%02x' \
      $(( (ar * (100 - t) + br * t) / 100 )) \
      $(( (ag * (100 - t) + bgx * t) / 100 )) \
      $(( (ab * (100 - t) + bb * t) / 100 ))
  }
  mkdir -p "$HOME/.config/strata/themes"
  cat > "$HOME/.config/strata/themes/rice.toml" <<TOML
# Written by ~/.local/bin/app-theme-sync.sh from the active desktop theme
name = "Rice"
background = "$bg_s"
surface = "$(mixhex "$bg_s" "$sur1_s" 50)"
text = "$fg"
accent = "$accent"
danger = "$(hex "$(kc color1)" '#f38ba8')"
muted = "$sur1_s"
highlight = "$sur2_s"
border = "$(mixhex "$bg_s" "$sur2_s" 60)"
dim_text = "$(hex "$(kc color15)" "$fg")"
TOML
  # Strata's settings.toml requires BOTH mode and theme; a bare theme
  # key makes the file unparseable, and Strata then disables saving
  # for the whole session to preserve it (verified against the
  # upstream Preferences schema).
  set_toml_key "$HOME/.config/strata/settings.toml" mode theme
  set_toml_key "$HOME/.config/strata/settings.toml" theme rice
fi

if command -v hayabune >/dev/null 2>&1 || [ -d "$HOME/.config/hayabune" ]; then
  # Hayabune reads plain color tokens from themes/<name>.toml and watches the
  # file, so a running window recolors on the switch. Same token mapping as
  # Strata: kitty's background/color0/color8 are base/surface1/surface2, the
  # accent is the niri focus ring. theme = "rice" is only set when the user
  # hasn't picked a theme themselves; without this file Hayabune uses its
  # own built-in theme.
  hb_mix() {
    local ar=$((16#${1:1:2})) ag=$((16#${1:3:2})) ab=$((16#${1:5:2}))
    local br=$((16#${2:1:2})) bg2=$((16#${2:3:2})) bb=$((16#${2:5:2})) t="$3"
    printf '#%02x%02x%02x' $(( (ar * (100 - t) + br * t) / 100 )) \
      $(( (ag * (100 - t) + bg2 * t) / 100 )) $(( (ab * (100 - t) + bb * t) / 100 ))
  }
  hb_bg="$(hex "$(kc background)" '#1e1e2e')"
  hb_c0="$(hex "$(kc color0)" '#45475a')"
  hb_c8="$(hex "$(kc color8)" '#585b70')"
  mkdir -p "$HOME/.config/hayabune/themes"
  cat > "$HOME/.config/hayabune/themes/rice.toml.tmp" <<TOML
# Written by ~/.local/bin/app-theme-sync.sh from the active desktop theme
base = "$hb_bg"
mantle = "$(hb_mix "$hb_bg" '#000000' "$([ "$theme_mode" = light ] && echo 6 || echo 25)")"
surface = "$(hb_mix "$hb_bg" "$hb_c0" 50)"
overlay = "$hb_c8"
text = "$fg"
subtext = "$(hex "$(kc color15)" "$fg")"
accent = "$accent"
red = "$(hex "$(kc color1)" '#f38ba8')"
green = "$(hex "$(kc color2)" '#a6e3a1')"
yellow = "$(hex "$(kc color3)" '#f9e2af')"
blue = "$(hex "$(kc color4)" '#89b4fa')"
magenta = "$(hex "$(kc color5)" '#f5c2e7')"
cyan = "$(hex "$(kc color6)" '#94e2d5')"
TOML
  # rename into place so the app never reads a half-written file
  mv -f "$HOME/.config/hayabune/themes/rice.toml.tmp" "$HOME/.config/hayabune/themes/rice.toml"
  grep -q '^theme[[:space:]]*=' "$HOME/.config/hayabune/config.toml" 2>/dev/null \
    || set_toml_key "$HOME/.config/hayabune/config.toml" theme rice
fi

if command -v ttt >/dev/null 2>&1; then
  # ttt (terminal IDE, run as `ttt` in any kitty window) is themed by a
  # rice-branded theme plugin: a rebranded, re-pointed copy of ttt's own
  # bundled "omarchy-theme" plugin - the same proven, contrast-safe
  # palette->theme converter - reading the rice palette written below and
  # emitting ~/.config/ttt/themes/rice.json. The stock omarchy-theme plugin is
  # disabled so no Omarchy naming reaches ttt's UI.
  tcfg="$HOME/.config/ttt"
  mkdir -p "$tcfg/themes" "$tcfg/plugins"
  # The rice palette as TOML for the plugin. background is a deepened copy of
  # kitty's: a ttt cell background exactly equal to kitty's own (translucent)
  # default background inherits kitty's background_opacity and shows the
  # wallpaper through the editor - the Strata problem - so deepen it ~18% to
  # render opaque while still reading as the theme's dark base.
  # (only ~4% on a light theme, where 18% would turn the editor mid-grey)
  ttt_pct=82; [ "$theme_mode" = light ] && ttt_pct=96
  ttt_darken() { printf '#%02x%02x%02x' $(( 16#${1:1:2}*ttt_pct/100 )) $(( 16#${1:3:2}*ttt_pct/100 )) $(( 16#${1:5:2}*ttt_pct/100 )); }
  {
    printf 'background = "%s"\n' "$(ttt_darken "$(hex "$(kc background)" '#1e1e2e')")"
    printf 'foreground = "%s"\n' "$fg"
    printf 'accent = "%s"\n' "$accent"
    for __i in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
      printf 'color%s = "%s"\n' "$__i" "$(hex "$(kc color$__i)" '#585b70')"
    done
  } > "$tcfg/rice-palette.toml"
  # Derive the rice-theme plugin once from ttt's installed omarchy-theme plugin
  # (ttt fetches that on first launch). Same converter, re-pointed + rebranded.
  if [ -f "$tcfg/plugins/omarchy-theme/init.lua" ] && [ ! -f "$tcfg/plugins/rice-theme/init.lua" ]; then
    mkdir -p "$tcfg/plugins/rice-theme"
    sed -e 's#~/.local/state/omarchy/current/theme/colors.toml#~/.config/ttt/rice-palette.toml#' \
        -e 's#~/.local/state/omarchy/current/theme/vscode-theme.json#~/.config/ttt/rice-tokens.json#' \
        -e 's#{config}/themes/omarchy.json#{config}/themes/rice.json#g' \
        -e 's/~= "omarchy"/~= "rice"/' \
        -e 's/Omarchy theme: /Rice theme: /g' \
        -e 's/Omarchy palette requires/Rice palette requires/' \
        "$tcfg/plugins/omarchy-theme/init.lua" > "$tcfg/plugins/rice-theme/init.lua"
    cat > "$tcfg/plugins/rice-theme/plugin.ttt.json" <<'PJSON'
{
  "name": "rice-theme",
  "displayName": "Rice Theme",
  "description": "Keep a TTT theme in sync with the active desktop rice palette.",
  "version": "0.1.0",
  "author": "linux-postinstall",
  "entry": "init.lua",
  "api": 1,
  "permissions": {
    "fs.read": ["~/.config/ttt"],
    "fs.write": ["{config}/themes"],
    "settings": true,
    "settings_keys": ["theme"],
    "commands": true
  }
}
PJSON
  fi
  # Disable the Omarchy plugin and register rice-theme (only once ttt has
  # created its plugin registry on first launch).
  if [ -f "$tcfg/plugins.ttt.json" ]; then
    python3 - "$tcfg/plugins.ttt.json" "$tcfg/plugins/rice-theme/init.lua" <<'PY' 2>/dev/null || true
import json, os, sys
reg_path, rice_init = sys.argv[1], sys.argv[2]
try:
    reg = json.load(open(reg_path))
    if not isinstance(reg, list):
        raise ValueError
except Exception:
    sys.exit(0)
for r in reg:
    if isinstance(r, dict) and r.get("name") == "omarchy-theme":
        r["enabled"] = False
if os.path.exists(rice_init) and not any(
        isinstance(r, dict) and r.get("name") == "rice-theme" for r in reg):
    reg.append({
        "name": "rice-theme", "displayName": "Rice Theme", "repo": "local",
        "path": "rice-theme", "version": "0.1.0", "enabled": True,
        "permissions": {"commands": True, "fs.read": ["~/.config/ttt"],
                        "fs.write": ["{config}/themes"], "network.http": False,
                        "settings": True, "settings_keys": ["theme"]},
        "grantsVersion": 2})
json.dump(reg, open(reg_path, "w"), indent=2)
open(reg_path, "a").write("\n")
PY
  fi
  # A hand-written fallback theme so ttt is themed even before the plugin runs
  # (or if its omarchy-theme source was never fetched); the plugin overwrites
  # themes/rice.json with a richer, contrast-safe version once active.
  if [ ! -f "$tcfg/themes/rice.json" ]; then
    ttt_bg="$(ttt_darken "$(hex "$(kc background)" '#1e1e2e')")"
    ttt_mut="$(hex "$(kc color8)" '#585b70')"
    cat > "$tcfg/themes/rice.json" <<JSON
{
  "default":   { "fg": "$fg", "bg": "$ttt_bg" },
  "muted":     { "fg": "$ttt_mut" },
  "statusBar": { "fg": "$accent" },
  "tabs":      { "active": { "fg": "$accent", "bold": true } },
  "editor":    { "lineNumber": { "fg": "$ttt_mut" } },
  "syntax": {
    "comment":  { "fg": "$ttt_mut" },
    "string":   { "fg": "$(hex "$(kc color2)" '#a6e3a1')" },
    "keyword":  { "fg": "$(hex "$(kc color5)" '#cba6f7')", "bold": true },
    "number":   { "fg": "$(hex "$(kc color1)" '#f38ba8')" },
    "function": { "fg": "$(hex "$(kc color4)" '#89b4fa')" }
  }
}
JSON
  fi
  # Select the rice theme (ttt merges a partial settings.json over its defaults).
  ttt_settings="$tcfg/settings.json"
  python3 - "$ttt_settings" <<'PY' 2>/dev/null || { [ -f "$ttt_settings" ] || printf '{\n  "theme": "rice"\n}\n' > "$ttt_settings"; }
import json, os, sys
p = sys.argv[1]
try:
    d = json.load(open(p))
    if not isinstance(d, dict):
        d = {}
except Exception:
    d = {}
d["theme"] = "rice"
os.makedirs(os.path.dirname(p), exist_ok=True)
json.dump(d, open(p, "w"), indent=2)
open(p, "a").write("\n")
PY
fi

if command -v vibe >/dev/null 2>&1 || [ -d "$HOME/.vibe" ]; then
  set_toml_key "$HOME/.vibe/config.toml" theme "ansi-$theme_mode"
fi

# cmux (terminal multiplexer): follows the desktop theme when cmux's own
# auto-follow mode is on - `cmux-theme auto` turns it on, any manual
# `cmux-theme set` turns it off, and `cmux-theme sync` (a no-op unless
# following is on) rebuilds and applies the "desktop" theme from the live
# palette. The cmux-lin repo's cmux-theme owns the whole sync.
if command -v cmux-theme >/dev/null 2>&1 && [ -d "$HOME/.config/cmux" ]; then
  cmux-theme sync >/dev/null 2>&1 || true
fi

# VS Code: follow the active desktop theme - the shim rewrites
# workbench.colorTheme in settings.json (JSONC-safe); VS Code watches
# the file and applies the new editor theme live.
~/.local/bin/vscode-theme-sync || true

# Zed: same idea. generate-zed-themes.py (run by rice-gen-driver.py) puts one
# "Rice <Title Case Name>" theme per desktop theme into
# ~/.config/zed/themes/rice-themes.json; point Zed's "theme" setting at the
# active one and Zed applies it live. settings.json is JSONC (comments,
# trailing commas), so it's a regex edit, not a JSON round-trip. A string
# "theme" is replaced; a {mode, light, dark} object gets the matching slot
# (by the theme's appearance) plus "mode", leaving the other slot alone.
# Only touched once Zed has been run (~/.config/zed exists).
ZED_THEMES="$HOME/.config/zed/themes/rice-themes.json"
if [ -d "$HOME/.config/zed" ] && [ -f "$ZED_THEMES" ]; then
  python3 - "$HOME/.config/zed/settings.json" "$ZED_THEMES" \
    "$(cat "$HOME/.config/waybar/current-theme-name" 2>/dev/null)" <<'ZEDEOF' || true
import json, re, sys
settings, themes_path, name = sys.argv[1], sys.argv[2], sys.argv[3].strip()
if not name:
    sys.exit(0)
label = "Rice " + " ".join(w.capitalize() for w in name.replace("-", " ").split())
try:
    family = json.load(open(themes_path, encoding="utf-8"))
except (OSError, ValueError):
    sys.exit(0)
appearance = next((t["appearance"] for t in family.get("themes", [])
                   if t.get("name") == label), None)
if appearance is None:
    sys.exit(0)          # no generated Zed theme for this desktop theme
try:
    src = open(settings, encoding="utf-8").read()
except OSError:
    src = "{\n}\n"

str_pat = re.compile(r'("theme"\s*:\s*)"[^"]*"')
obj_pat = re.compile(r'("theme"\s*:\s*)\{([^{}]*)\}', re.S)
m_obj = obj_pat.search(src)
m_str = str_pat.search(src)
if m_obj and (not m_str or m_obj.start() <= m_str.start()):
    body = m_obj.group(2)
    def setkey(body, key, val):
        p = re.compile(r'("%s"\s*:\s*)"[^"]*"' % key)
        if p.search(body):
            return p.sub(lambda m: m.group(1) + json.dumps(val), body, count=1)
        indent = re.search(r'\n([ \t]*)"', body)
        ind = indent.group(1) if indent else "    "
        return "\n%s%s: %s," % (ind, json.dumps(key), json.dumps(val)) + body
    body = setkey(body, appearance, label)
    body = setkey(body, "mode", appearance)
    out = src[:m_obj.start(2)] + body + src[m_obj.end(2):]
elif m_str:
    out = str_pat.sub(lambda m: m.group(1) + json.dumps(label), src, count=1)
else:
    i = src.find("{")
    out = (src[:i + 1] + "\n  \"theme\": %s," % json.dumps(label) + src[i + 1:]) if i >= 0 \
        else "{\n  \"theme\": %s\n}\n" % json.dumps(label)
if out != src:
    open(settings, "w", encoding="utf-8").write(out)
ZEDEOF
fi

# The portal processes (xdg-desktop-portal{,-gtk,-wlr}) draw GTK file
# dialogs and popovers for apps like Edge, and inherit the systemd user
# manager's env - which the GTK block above just updated. They only read
# it at start, so restart them to follow the switch (they're dbus/
# systemd-run units; try-restart is a no-op if a unit doesn't exist).
systemctl --user try-restart xdg-desktop-portal-manual.service   xdg-desktop-portal-gtk-manual.service xdg-desktop-portal-wlr-manual.service 2>/dev/null || true

# libadwaita apps (gnome-calendar and every GNOME 47+ app) deliberately
# block theme CSS - the only levers GNOME allows are the color-scheme
# (set at the top) and the PRESET accent colors. Map
# the active theme's accent hue to the closest preset so highlights,
# selected-day and buttons follow the rice's hue as closely as GNOME
# permits.
if command -v python3 >/dev/null 2>&1; then
  python3 - "$BORDERS_CURRENT" <<'ACCENTEOF'
import colorsys, re, subprocess, sys
borders = open(sys.argv[1], encoding="utf-8").read() if len(sys.argv) > 1 else ""
m = re.search(r"client\.focused\s+(#[0-9a-fA-F]{6})", borders)
accent = m.group(1) if m else "#cba6f7"
r, g, b = (int(accent[i:i+2], 16) / 255 for i in (1, 3, 5))
h, l, s = colorsys.rgb_to_hls(r, g, b)
if s < 0.15:
    preset = "slate" if l < 0.5 else "slate"
else:
    deg = h * 360
    preset = ("red" if deg < 15 else "orange" if deg < 45 else "yellow" if deg < 70
              else "green" if deg < 160 else "teal" if deg < 190 else "blue"
              if deg < 250 else "purple" if deg < 290 else "pink" if deg < 345 else "red")
subprocess.run(["gsettings", "set", "org.gnome.desktop.interface", "accent-color", preset],
               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
ACCENTEOF
fi
exit 0
EOF
chmod +x "$BIN/app-theme-sync.sh"
"$BIN/app-theme-sync.sh" || true

# Hayabune (Gmail + Google Calendar, github.com/ms4ndst/hayabune) - optional,
# asked at the start. A git clone in ~/.local/share/hayabune: the launcher runs
# from it, so re-running this (or `git pull` there) updates it. Its install.sh
# adds the deps, ~/.local/bin/hayabune and the app-menu entry, and runs
# app-theme-sync.sh so it opens in the desktop theme. Google sign-in goes
# through GNOME Online Accounts; Hayabune's first screen opens it.
if [ "${INSTALL_HAYABUNE:-0}" = "1" ]; then
  HB_DIR="$HOME/.local/share/hayabune"
  if [ -d "$HB_DIR/.git" ]; then
    log "Updating Hayabune..."
    git -C "$HB_DIR" pull -q --ff-only >/dev/null 2>&1 \
      || warn "Updating Hayabune failed (network issue?) - keeping the installed version."
  else
    log "Installing Hayabune (Gmail + Google Calendar)..."
    git clone -q --depth 1 https://github.com/ms4ndst/hayabune "$HB_DIR" >/dev/null 2>&1 || true
  fi
  if [ -f "$HB_DIR/install.sh" ] && ( cd "$HB_DIR" && bash install.sh ) >/dev/null 2>&1; then
    log "Hayabune installed - open it from the app menu and sign in with Google."
  else
    warn "Hayabune install failed. Retry: git clone https://github.com/ms4ndst/hayabune ~/.local/share/hayabune && ~/.local/share/hayabune/install.sh"
  fi
fi

# ----------------------------------------------------------------------------
# 11c2. Cursor theme switcher (Mod+alt+space -> Cursor Theme) - switches
#       between the 6 Qogir variants installed above.
# ----------------------------------------------------------------------------
log "Writing cursor-theme.sh..."
cat > "$BIN/cursor-theme.sh" <<'EOF'
#!/usr/bin/env bash
# Switches the mouse cursor theme between the 6 real Qogir variants
# installed during setup (see the Qogir cursor theme step) - the -Light
# suffix variants aren't offered since they're cursor-identical aliases of
# their non-Light counterpart. Applies live: sway's own root cursor
# updates immediately via `swaymsg seat seat0 xcursor_theme`, the sway
# config's include file is rewritten so a reload keeps the pick, and
# environment.d + GTK settings carry it to newly started apps.
#
# Usage:
#   cursor-theme.sh          # prompts via rofi
#   cursor-theme.sh <name>   # applies directly, no prompt
set -euo pipefail

THEMES=(Qogir Qogir-Dark Qogir-Manjaro Qogir-Manjaro-Dark Qogir-Ubuntu Qogir-Ubuntu-Dark)

CHOSEN="${1:-}"
if [ -z "$CHOSEN" ]; then
  CHOSEN="$(printf '%s\n' "${THEMES[@]}" | rofi -dmenu -i -p "Cursor Theme" -theme ~/.config/rofi/current.rasi)"
  [ -z "$CHOSEN" ] && exit 0
fi

valid=0
for t in "${THEMES[@]}"; do [ "$t" = "$CHOSEN" ] && valid=1; done
if [ "$valid" -ne 1 ]; then
  notify-send "Cursor Theme" "Unknown theme: $CHOSEN"
  exit 1
fi

mkdir -p "$HOME/.config/environment.d"
cat > "$HOME/.config/environment.d/cursor-theme.conf" <<CONF
XCURSOR_THEME=$CHOSEN
XCURSOR_SIZE=24
CONF

# Sway, not X11: the compositor's own pointer comes from the seat's
# xcursor_theme setting, which the main sway config re-applies from this
# include file on every reload (the old hardcoded "xcursor_theme Adwaita"
# line in the config re-pinned Adwaita on each reload, silently undoing
# the switch).
mkdir -p "$HOME/.config/sway"
printf 'seat seat0 xcursor_theme %s 24\n' "$CHOSEN" > "$HOME/.config/sway/cursor-theme.conf"

for gtk_settings in "$HOME/.config/gtk-3.0/settings.ini" "$HOME/.config/gtk-4.0/settings.ini"; do
  [ -f "$gtk_settings" ] && sed -i "s/^gtk-cursor-theme-name=.*/gtk-cursor-theme-name=$CHOSEN/" "$gtk_settings"
done
gsettings set org.gnome.desktop.interface cursor-theme "$CHOSEN" 2>/dev/null || true

# Apply live: sway's seat command retints the pointer immediately, no
# reload needed; reload stays as the belt-and-braces path via the include
# file above.
swaymsg "seat seat0 xcursor_theme $CHOSEN 24" >/dev/null 2>&1 || true
swaymsg reload >/dev/null 2>&1 || true
# Make apps launched via systemd/dbus (portals, search providers) pick up
# the new theme without a re-login too.
systemctl --user set-environment XCURSOR_THEME="$CHOSEN" XCURSOR_SIZE=24 2>/dev/null || true

notify-send "Cursor Theme" "Switched to $CHOSEN"
EOF
chmod +x "$BIN/cursor-theme.sh"
cat > "$BIN/icon-theme.sh" <<'EOF'
#!/usr/bin/env bash
# icon-theme switcher - the icon-theme counterpart of cursor-theme.sh.
#
# WHY THIS EXISTS: on a bare sway session there is no xsettings daemon, so
# GTK3/GTK4 apps read the icon theme from ~/.config/gtk-3.0/settings.ini and
# gtk-4.0/settings.ini - NOT from gsettings (gsettings only matters when a
# settings daemon bridges dconf into xsettings, which nothing here runs).
# lxappearance only writes ~/.gtkrc-2.0 (GTK2), so picking a theme there
# silently never reaches GTK3/4 apps. This script writes every location
# consistently in one shot: settings.ini (gtk-3 + gtk-4), ~/.gtkrc-2.0 and
# gsettings (for any future daemon/portal consumer).
#
# Usage:
#   icon-theme.sh          # prompts via rofi with the installed themes
#   icon-theme.sh <name>   # applies directly, no prompt
set -euo pipefail

# Real icon themes only: an index.theme with an Icon Theme/Name, from both
# /usr/share/icons and ~/.local/share/icons (user installs), deduped.
ALL_DIRS=("$HOME/.local/share/icons" "/usr/share/icons")
declare -A SEEN
THEMES=()
for d in "${ALL_DIRS[@]}"; do
  [ -d "$d" ] || continue
  for t in "$d"/*/; do
    name="$(basename "$t")"
    [ -f "$t/index.theme" ] && [ "${SEEN[$name]:-}" = "" ] || continue
    grep -q "^\[Icon Theme\]" "$t/index.theme" 2>/dev/null || continue
    SEEN[$name]=1
    THEMES+=("$name")
  done
done
if [ "${#THEMES[@]}" -eq 0 ]; then
  notify-send "Icon Theme" "No icon themes found in /usr/share/icons"
  exit 1
fi

CHOSEN="${1:-}"
if [ -z "$CHOSEN" ]; then
  CHOSEN="$(printf '%s\n' "${THEMES[@]}" | rofi -dmenu -i -p "Icon Theme" -theme ~/.config/rofi/current.rasi)"
  [ -n "$CHOSEN" ] || exit 0
fi

valid=0
for t in "${THEMES[@]}"; do [ "$t" = "$CHOSEN" ] && valid=1; done
if [ "$valid" -ne 1 ]; then
  notify-send "Icon Theme" "Unknown icon theme: $CHOSEN"
  exit 1
fi

mkdir -p "$HOME/.config/gtk-3.0" "$HOME/.config/gtk-4.0"
for f in "$HOME/.config/gtk-3.0/settings.ini" "$HOME/.config/gtk-4.0/settings.ini"; do
  if [ -f "$f" ] && grep -q '^gtk-icon-theme-name=' "$f"; then
    sed -i "s/^gtk-icon-theme-name=.*/gtk-icon-theme-name=$CHOSEN/" "$f"
  elif [ -f "$f" ]; then
    sed -i "/^\[Settings\]/a gtk-icon-theme-name=$CHOSEN" "$f"
  else
    printf '[Settings]\ngtk-icon-theme-name=%s\n' "$CHOSEN" > "$f"
  fi
done

if [ -f "$HOME/.gtkrc-2.0" ] && grep -q '^gtk-icon-theme-name=' "$HOME/.gtkrc-2.0"; then
  sed -i "s/^gtk-icon-theme-name=.*/gtk-icon-theme-name=\"$CHOSEN\"/" "$HOME/.gtkrc-2.0"
else
  printf 'gtk-icon-theme-name="%s"\n' "$CHOSEN" >> "$HOME/.gtkrc-2.0"
fi

gsettings set org.gnome.desktop.interface icon-theme "$CHOSEN" 2>/dev/null || true

notify-send "Icon Theme" "Switched to $CHOSEN (newly started apps pick it up)"

# NOTE: already-running apps keep their loaded icon theme until restarted -
# same as every other GTK setting on a session without a settings daemon.
EOF
chmod +x "$BIN/icon-theme.sh"

# ----------------------------------------------------------------------------
# 11d2. Keybinding cheat sheet (Mod+alt+space -> Keybinding Help) - printed in
#       a floating kitty window, dismissed on any keypress.
# ----------------------------------------------------------------------------
log "Writing keybinding cheat sheet script..."
cat > "$BIN/keybindings-help.sh" <<'EOF'
#!/usr/bin/env bash
# Prints this rice's keybinding cheat sheet (same content as the README's
# "Keybinding Cheat Sheet" table) in a floating kitty window, in the
# terminal's own palette - kitty's colors follow the desktop theme, so the
# cheat sheet does too (it used to hardcode Catppuccin Mocha's RGB values).
# Dismisses on any keypress. Reachable from the app menu
# (Mod+alt+space -> Keybinding Help) and standalone.
MAUVE=$'\033[35m'    # magenta (color5) - key column
TEXT=$'\033[39m'     # default foreground - descriptions
SUBTEXT=$'\033[90m'  # bright black (color8) - divider
RESET=$'\033[0m'

# binding|action - same rows as the README cheat sheet table, kept in sync
# by hand (this is a small, curated display list, not something parsed out
# of the sway config, same shape as app-menu.sh's own LABELS/COMMANDS). Sorted
# alphabetically by key; where a key has more than one binding, the plain
# Mod+<key> form comes before any Mod+<modifier>+<key> form, and
# multi-modifier forms come after single-modifier ones - same rule the
# README table's rows follow.
ROWS=(
  "Mod+1..9|Switch to workspace 1-9"
  "Mod+shift+1..9|Move window to workspace 1-9"
  "Mod+a|AI window (Mistral Vibe CLI), toggle show/hide"
  "Mod+shift+a|Mistral Vibe desktop app (web app until installed), toggle show/hide"
  "Mod+shift+F23|Claude Desktop (the Copilot key), toggle show/hide"
  "Mod+b|Split horizontal (for next window)"
  "Mod+c|Toggle caffeine (inhibit screen-lock/sleep)"
  "Mod+shift+c|Reload Sway"
  "Mod+e|File manager (Strata)"
  "Mod+shift+e|Exit Sway (with confirm)"
  "Mod+Escape|Block-art screensaver, on demand"
  "Mod+shift+Escape|Set screensaver / idle-lock timeout"
  "Mod+f|Fullscreen toggle"
  "Mod+shift+f|Floating toggle"
  "Mod+shift+g|Colorpicker (click a pixel, hex copied to clipboard)"
  "Mod+h|Focus left"
  "Mod+ctrl+h|Focus monitor to the left"
  "Mod+shift+h|Move window left"
  "Mod+ctrl+shift+h|Move workspace to the monitor on the left"
  "Mod+i|Show this keybinding help"
  "Mod+j|Focus down"
  "Mod+shift+j|Move window down"
  "Mod+k|Focus up"
  "Mod+shift+k|Move window up"
  "Mod+l|Lock screen"
  "Mod+ctrl+l|Focus monitor to the right"
  "Mod+ctrl+shift+l|Move workspace to the monitor on the right"
  "Mod+m|CLIamp terminal music player, toggle show/hide"
  "Mod+shift+m|CLIamp first-time setup"
  "Mod+n|Toggle Do Not Disturb"
  "Mod+shift+o|Arrange displays left-to-right (extend, not mirror)"
  "Mod+p|Printer setup"
  "Mod+shift+p|Power menu"
  "Print|Screenshot (default tool from App Menu: Greenshot or slurp+grim+satty)"
  "Mod+r|Resize mode (h/j/k/l, Return/Escape to exit)"
  "Mod+shift+r|Reload Sway"
  "Mod+Return|Open kitty"
  "Mod+shift+q|Close focused window"
  "Mod+semicolon|Focus right"
  "Mod+shift+semicolon|Move window right"
  "Mod+space|Rofi app launcher (drun)"
  "Mod+alt+space|App menu (this menu)"
  "Mod+ctrl+space|Toggle tiling/floating focus"
  "Mod+shift+space|Rofi run launcher"
  "Mod+t|Toggle container layout split direction"
  "Mod+v|Split vertical (for next window)"
  "Mod+shift+v|Clipboard history (copyq)"
  "Mod+shift+w|Wallpaper picker"
  "Mod+shift+XF86Assistant|Claude Desktop, toggle show/hide"
  "XF86Audio Play/Next/Prev|Media control (playerctl)"
  "XF86Audio Raise/Lower/Mute Volume|Volume, with a dunst level popup"
  "XF86MonBrightness Up/Down|Brightness, with a dunst level popup"
)

WIDTH=0
for row in "${ROWS[@]}"; do
  binding="${row%%|*}"
  [ "${#binding}" -gt "$WIDTH" ] && WIDTH="${#binding}"
done

clear
echo "${MAUVE}Keybinding Cheat Sheet${RESET}  ${SUBTEXT}(Mod = Super/Windows key)${RESET}"
echo "${SUBTEXT}$(printf '%.0s─' $(seq 1 70))${RESET}"
echo
for row in "${ROWS[@]}"; do
  binding="${row%%|*}"
  action="${row#*|}"
  printf "  ${MAUVE}%-${WIDTH}s${RESET}   ${TEXT}%s${RESET}\n" "$binding" "$action"
done
echo
echo "${SUBTEXT}Press any key to close...${RESET}"
read -r -n 1 -s
EOF
chmod +x "$BIN/keybindings-help.sh"

# ----------------------------------------------------------------------------
# 11e. App menu (Mod+alt+space) - Omarchy-style floating rofi menu for reaching
#      this rice's own utility scripts in one place.
# ----------------------------------------------------------------------------
log "Writing app menu script..."
cat > "$BIN/app-menu.sh" <<'EOF'
#!/usr/bin/env bash
# Floating rofi menu for reaching this rice's own utility scripts in one
# place - inspired by Omarchy's Super-key menu system, scoped down to
# actions that actually exist here rather than Omarchy's much larger
# package/theme management menu (no equivalent in this setup). Actions that
# need interactive input (Set Screensaver) open in their own floating kitty
# window - see the AppMenuTask for_window rule in the sway config - matching how
# copyq/cliamp already float; everything else just runs directly.
# One line per item: add GROUP LABEL COMMAND (label = icon glyph + two spaces + name).
G=(); L=(); C=()
add() { G+=("$1"); L+=("$2"); C+=("$3"); }
# Appearance
add "Appearance" $'  Desktop Theme' "~/.local/bin/waybar-theme.sh"
add "Appearance" $'  Cursor Theme' "~/.local/bin/cursor-theme.sh"
add "Appearance" $'  Icon Theme' "~/.local/bin/icon-theme.sh"
add "Appearance" $'  Set Window Transparency' "~/.local/bin/set-window-opacity.sh"
add "Appearance" $'\uf135  Set Boot Splash Text' "kitty --class AppMenuTask -e ~/.local/bin/set-boot-splash-text.sh"
# Screensaver & Lock
add "Screensaver & Lock" $'  Lock Screen' "~/.local/bin/lock.sh"
add "Screensaver & Lock" $'  Preview Screensaver' "~/.local/bin/lock.sh --screensaver"
add "Screensaver & Lock" $'  Set Screensaver Text/Image' "kitty --class AppMenuTask -e ~/.local/bin/set-screensaver-text.sh"
add "Screensaver & Lock" $'\U000f051f  Set Screensaver Timeout' "~/.local/bin/set-screensaver-timeout.sh"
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
add "Tools" $'  Colorpicker' "~/.local/bin/colorpicker.sh"
add "Tools" $'\uf030  Screenshot Tool' "~/.local/bin/screenshot-tool.sh"
add "Tools" $'  Music Player' "~/.local/bin/cliamp-toggle.sh"
add "Tools" $'\uf0e4  Internet Speed Test' "kitty --class SpeedTest -o background_opacity=1 -e ~/.local/bin/speedtest.py"
add "Tools" $'  Toggle Do Not Disturb' "~/.local/bin/dnd-toggle.sh"
# AI
add "AI" $'  Set AI Window Folder' "kitty --class AppMenuTask -e ~/.local/bin/set-ai-window-folder.sh"
add "AI" $'  AI API Keys' "if [ -x ~/.local/bin/ai-key-manager ]; then ~/.local/bin/ai-key-manager; elif command -v ai-key-manager >/dev/null 2>&1; then ai-key-manager; else notify-send 'AI API Keys' 'ai-key-manager is not installed - run the post-install script and pick the AI Tools category.'; fi"
add "AI" $'󰚩  Install Vibe Desktop' "~/.local/bin/vibe-desktop-install.sh"
# System
add "System" $'  Reload Sway' "swaymsg reload"
add "System" $'  Restart Waybar' "~/.local/bin/waybar-launch.sh"
add "System" $'\uf108  Display Settings' "wdisplays"
add "System" $'\uf07e  Arrange Displays' "~/.local/bin/arrange-displays.sh"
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
EOF
chmod +x "$BIN/app-menu.sh"

log "Writing cliamp-toggle.sh..."
cat > "$BIN/cliamp-toggle.sh" <<'EOF'
#!/usr/bin/env bash
# Toggles the floating Cliamp window via sway's scratchpad instead of leaving
# "quit the TUI" as the only way to get it out of the way (kitty exits the
# moment its child process does, so closing the window has always meant
# killing playback too). cliamp exposes both MPRIS and its own IPC socket
# regardless of whether its window is visible (confirmed directly: still
# listed in `playerctl -l` and answering `cliamp status` with the window
# scratchpad-hidden) - so hiding it doesn't stop playback or lose control,
# the existing polybar-media.sh widget still shows prev/play-pause/next.
# Quitting cliamp itself (q inside the TUI) still fully stops it - this is
# a separate, non-destructive way to just tuck the window away.
#
# `scratchpad show` only toggles a window that has already been moved to
# the scratchpad at least once - on a plain floating window it just fails
# (confirmed: swaymsg reports success:false, does nothing). So the first
# hide request for a freshly-launched window falls back to `move
# scratchpad`; every request after that is a real, working toggle.
#
# The scratchpad's own remembered geometry isn't reliable here - confirmed
# directly: after being hidden and shown again, the window reappeared at
# rect (-350, -250), well off a 1920x1200 screen, instead of the centered
# position it had before. Reassert size/position explicitly every time
# rather than trusting `scratchpad show` to restore it correctly.
# Harmless when the window ends up hidden instead of shown (confirmed:
# repositioning a scratchpad-hidden window doesn't un-hide it).
if pgrep -x cliamp >/dev/null; then
  swaymsg '[con_mark="cliamp-scratch"] scratchpad show' | grep -q '"success": *true' \
    || swaymsg '[con_mark="cliamp-scratch"] move scratchpad' >/dev/null
  swaymsg '[con_mark="cliamp-scratch"] resize set 700 500, move position center' >/dev/null
else
  exec kitty --class Cliamp -e cliamp
fi
EOF
chmod +x "$BIN/cliamp-toggle.sh"

log "Writing cliamp-setup.sh..."
cat > "$BIN/cliamp-setup.sh" <<'EOF'
#!/usr/bin/env bash
# Opens cliamp's own provider-configuration wizard (`cliamp setup`) in a
# floating window - a genuinely different command from bare `cliamp`
# (bound to $mod+m via cliamp-toggle.sh), not the same app in a different
# environment. Bare `cliamp` is just the player; picking/configuring a
# remote source (Navidrome, Plex, Spotify, ...) only happens inside
# `cliamp setup`'s own "Pick a provider to configure" screen, which the
# player's own TUI has no path to (confirmed directly: Tab/Enter/Escape
# inside the player cycle Playlist/Equalizer/Source/Provider views, none
# of which reach the setup wizard). Not scratchpad-toggled like cliamp
# itself - the wizard is a one-shot flow that exits on its own once you're
# done, so it's launched fresh every time rather than minimized/resumed.
exec kitty --class CliampSetup -e cliamp setup
EOF
chmod +x "$BIN/cliamp-setup.sh"

log "Writing ai-window-toggle.sh (Mistral Vibe CLI)..."
cat > "$BIN/ai-window-toggle.sh" <<'EOF'
#!/usr/bin/env bash
# Toggles a floating "AI window" running Mistral Vibe CLI (`vibe`) via sway's
# scratchpad - same show/hide-without-killing pattern as cliamp-toggle.sh,
# so an in-progress Vibe conversation/session isn't lost by just tucking
# the window away.
#
# Doesn't copy cliamp-toggle.sh's "try `scratchpad show`, fall back to
# `move scratchpad` on failure" approach - confirmed live that it's
# unreliable here: `scratchpad show` on this window reported success:true
# while actually leaving it shoved off-screen (negative coordinates) on its
# *current* workspace, still counted visible/focused, instead of actually
# parking it in sway's hidden __i3_scratch workspace. Asking sway directly
# which workspace the marked container is on right now and picking the one
# correct action for that state sidesteps the ambiguous return value
# entirely: no mark found -> launch fresh; already in __i3_scratch -> show
# it; anywhere else (i.e. currently visible) -> hide it. Also sidesteps
# tracking `vibe` by process name, which wouldn't work anyway - it's a
# Python console_scripts entry point, so under `ps`/`pgrep -x` it reports
# as "python3", never "vibe".
mark=ai-window-scratch

current_ws=$(swaymsg -t get_tree | python3 -c "
import json, sys
t = json.load(sys.stdin)
def walk(n, ws=None):
    if n.get('type') == 'workspace':
        ws = n.get('name')
    if 'ai-window-scratch' in n.get('marks', []):
        print(ws or '')
        sys.exit(0)
    for c in n.get('nodes', []) + n.get('floating_nodes', []):
        walk(c, ws)
walk(t)
")

if [ -z "$current_ws" ]; then
  # Startup folder is configurable via the app menu's "Set AI Window
  # Folder" entry (set-ai-window-folder.sh) - $HOME if never set. `vibe
  # --workdir` is its own documented flag for this, not a plain `cd`
  # before exec, so it's scoped correctly regardless of shell/rc.
  workdir="$(cat "$HOME/.config/ai-window/workdir" 2>/dev/null || echo "$HOME")"
  exec kitty --class AIVibe -e vibe --workdir "$workdir"
elif [ "$current_ws" = "__i3_scratch" ]; then
  swaymsg "[con_mark=\"$mark\"] scratchpad show" >/dev/null
  swaymsg "[con_mark=\"$mark\"] resize set 900 650, move position center" >/dev/null
else
  swaymsg "[con_mark=\"$mark\"] move scratchpad" >/dev/null
fi
EOF
chmod +x "$BIN/ai-window-toggle.sh"

log "Writing claude-desktop-toggle.sh..."
cat > "$BIN/claude-desktop-toggle.sh" <<'EOF'
#!/usr/bin/env bash
# Toggles Claude Desktop via sway's scratchpad - same show/hide-without-
# killing pattern as ai-window-toggle.sh/cliamp-toggle.sh, so an
# in-progress conversation isn't lost by just tucking the window away.
# Same direct "ask sway which workspace the marked container is on right
# now" approach as ai-window-toggle.sh, for the same reason: `scratchpad
# show`'s own success:true return doesn't reliably mean the window is
# actually visible.
mark=claude-desktop-scratch

current_ws=$(swaymsg -t get_tree | python3 -c "
import json, sys
t = json.load(sys.stdin)
def walk(n, ws=None):
    if n.get('type') == 'workspace':
        ws = n.get('name')
    if 'claude-desktop-scratch' in n.get('marks', []):
        print(ws or '')
        sys.exit(0)
    for c in n.get('nodes', []) + n.get('floating_nodes', []):
        walk(c, ws)
walk(t)
")

if [ -z "$current_ws" ]; then
  exec claude-desktop-unofficial
elif [ "$current_ws" = "__i3_scratch" ]; then
  swaymsg "[con_mark=\"$mark\"] scratchpad show" >/dev/null
  swaymsg "[con_mark=\"$mark\"] resize set 1200 850, move position center" >/dev/null
else
  swaymsg "[con_mark=\"$mark\"] move scratchpad" >/dev/null
fi
EOF
chmod +x "$BIN/claude-desktop-toggle.sh"

log "Writing mistral-vibe-toggle.sh..."
cat > "$BIN/mistral-vibe-toggle.sh" <<'EOF'
#!/usr/bin/env bash
# Toggles Mistral Vibe (Le Chat was renamed Vibe in 2026) via sway's
# scratchpad, same show/hide-without-killing pattern as
# claude-desktop-toggle.sh. Prefers Mistral's official Vibe Desktop app,
# installed by vibe-desktop-install.sh (App Menu -> Install Vibe Desktop).
# Until then it runs chat.mistral.ai in a Chromium-family browser's --app
# mode (no tabs/toolbar).
# --class only takes effect for a browser's first process, which is why it
# gets its own profile dir: otherwise an already-running browser would
# just open another normal window with the browser's class. Sign in once
# in that profile; it's kept between launches.
mark=mistral-vibe-scratch
url="https://chat.mistral.ai"
profile="$HOME/.local/share/mistral-vibe-app"

current_ws=$(swaymsg -t get_tree | python3 -c "
import json, sys
t = json.load(sys.stdin)
def walk(n, ws=None):
    if n.get('type') == 'workspace':
        ws = n.get('name')
    if 'mistral-vibe-scratch' in n.get('marks', []):
        print(ws or '')
        sys.exit(0)
    for c in n.get('nodes', []) + n.get('floating_nodes', []):
        walk(c, ws)
walk(t)
")

if [ -z "$current_ws" ]; then
  if [ -x "$HOME/.local/bin/vibe-desktop" ] && [ -x "$HOME/.local/share/vibe-desktop/Vibe.AppImage" ]; then
    exec "$HOME/.local/bin/vibe-desktop"
  fi
  for b in google-chrome-stable google-chrome chromium chromium-browser brave-browser microsoft-edge-stable vivaldi-stable vivaldi; do
    if command -v "$b" >/dev/null 2>&1; then
      exec "$b" --user-data-dir="$profile" --class=MistralVibe --ozone-platform=x11 \
        --no-first-run --no-default-browser-check --app="$url"
    fi
  done
  # Flathub builds (OpenMandriva's post-install installs the Chromium browsers
  # as Flatpaks). The profile must live inside the app's sandbox dir.
  if command -v flatpak >/dev/null 2>&1; then
    for id in com.google.Chrome org.chromium.Chromium com.brave.Browser com.microsoft.Edge com.vivaldi.Vivaldi; do
      if flatpak info "$id" >/dev/null 2>&1; then
        exec flatpak run "$id" --user-data-dir="$HOME/.var/app/$id/data/mistral-vibe-app" \
          --class=MistralVibe --ozone-platform=x11 \
          --no-first-run --no-default-browser-check --app="$url"
      fi
    done
  fi
  notify-send "Mistral Vibe" "Install Vibe Desktop (App Menu -> Install Vibe Desktop), or a Chromium-based browser (Chrome, Chromium, Brave, Edge or Vivaldi) for the web app."
elif [ "$current_ws" = "__i3_scratch" ]; then
  swaymsg "[con_mark=\"$mark\"] scratchpad show" >/dev/null
  swaymsg "[con_mark=\"$mark\"] resize set 1200 850, move position center" >/dev/null
else
  swaymsg "[con_mark=\"$mark\"] move scratchpad" >/dev/null
fi
EOF
chmod +x "$BIN/mistral-vibe-toggle.sh"

log "Writing vibe-desktop-install.sh..."
cat > "$BIN/vibe-desktop-install.sh" <<'RICE_EOF'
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
RICE_EOF
chmod +x "$BIN/vibe-desktop-install.sh"
# Mistral Vibe Desktop (Mod+shift+a) - Mistral's official AppImage. Its download
# link and update feed are behind a Cloudflare browser check, so this can only
# install a copy the user already downloaded (newest vibe-*-linux.AppImage in
# ~/Downloads). Without one, Mod+shift+a opens the chat.mistral.ai web app and
# App Menu -> Install Vibe Desktop opens the download page. Once installed the
# app updates itself.
"$BIN/vibe-desktop-install.sh" --quiet || true

# ----------------------------------------------------------------------------
# 12. Wallpaper fallback (solid Catppuccin base color) if none exists
# ----------------------------------------------------------------------------
if [ ! -f "$CONF/sway/wallpaper.png" ]; then
  if command -v convert >/dev/null 2>&1; then
    log "Generating a solid Catppuccin-base fallback wallpaper..."
    convert -size 1920x1080 xc:'#1e1e2e' "$CONF/sway/wallpaper.png"
  else
    warn "ImageMagick not found — drop your own image at $CONF/sway/wallpaper.png"
    touch "$CONF/sway/wallpaper.png"
  fi
fi
# swaybg-restore.sh picks this up at login (exec_always) if no pick was made
# yet - press Mod+shift+w any time to choose a real image; this only seeds one.

# ----------------------------------------------------------------------------
# 13. Base GTK theme - follows the active desktop theme (best-effort, cosmetic only)
# ----------------------------------------------------------------------------
# The active desktop theme's own GTK theme (Rice-<name>, generated by the
# repo's generate-gtk-themes.py in section 15 from the [colors] block
# hancore-theme-gen.py wrote for it) - waybar-theme.sh switches it on every
# theme pick, same as the old collection. The current theme name file is
# seeded by section 6; fall back to the first HANCORE theme if it's missing.
GTK_THEME_NAME="Rice-$(cat "$HOME/.config/waybar/current-theme-name" 2>/dev/null || echo v1)"

# Qogir cursor theme (all 6 real variants - the upstream -Light suffix
# variants are skipped, since they're just aliases with identical cursor
# art to their non-Light counterpart, differing only in icon-theme colors
# this cursor-only install never uses). Without an explicit pick the
# pointer would never change at all - sway's seat default is stock
# Adwaita everywhere (GTK apps too: gtk-cursor-theme-size was already being set
# below, but never gtk-cursor-theme-name, so the size applied to a theme
# that was never actually chosen). No prebuilt cursor-only release exists
# upstream - vinceliuice/Qogir-icon-theme ships cursors bundled inside its
# own combined icon+cursor install.sh, which would also drag in the full
# icon set (this rice already uses Papirus for icons) - so this extracts
# just the cursors/ directory per variant directly from a shallow clone
# instead of running that script, writing a minimal index.theme itself
# (a real Xcursor theme only needs cursors/ + an index.theme with a Name=
# line; the full icon-listing index.theme upstream ships is for the icon
# theme half, not needed here). CURSOR_THEME_NAME below is the default
# active variant - cursor-theme.sh (11e2 below) switches between all 6
# later without re-running this install.
CURSOR_THEME_NAME="Qogir"
if [ ! -d "$HOME/.local/share/icons/Qogir" ]; then
  log "Downloading Qogir cursor theme (6 variants)..."
  QOGIR_TMPDIR="$(mktemp -d)"
  if git clone --depth 1 -q https://github.com/vinceliuice/Qogir-icon-theme.git "$QOGIR_TMPDIR" 2>/dev/null; then
    mkdir -p "$HOME/.local/share/icons"
    QOGIR_THEME_SUFFIXES=("" "-Manjaro" "-Ubuntu" "" "-Manjaro" "-Ubuntu")
    QOGIR_COLOR_SUFFIXES=("" "" "" "-Dark" "-Dark" "-Dark")
    for i in "${!QOGIR_THEME_SUFFIXES[@]}"; do
      qname="Qogir${QOGIR_THEME_SUFFIXES[$i]}${QOGIR_COLOR_SUFFIXES[$i]}"
      qdest="$HOME/.local/share/icons/$qname"
      rm -rf "$qdest"
      mkdir -p "$qdest"
      cp "$QOGIR_TMPDIR/COPYING" "$QOGIR_TMPDIR/AUTHORS" "$qdest/"
      cp -r "$QOGIR_TMPDIR/src/cursors/dist${QOGIR_THEME_SUFFIXES[$i]}${QOGIR_COLOR_SUFFIXES[$i]}/cursors" "$qdest/"
      printf '[Icon Theme]\nName=%s\n' "$qname" > "$qdest/index.theme"
    done
  else
    warn "Qogir cursor theme download failed (network issue?) - the pointer will fall back to whatever's already configured; install it manually later from https://github.com/vinceliuice/Qogir-icon-theme."
  fi
  rm -rf "$QOGIR_TMPDIR"
else
  log "Qogir cursor theme already present, skipping download."
fi

# Two real, live-confirmed gaps beyond XCURSOR_THEME/gtk-cursor-theme-name
# above - GTK apps picked up the theme fine, but polybar (and bare X11/XCB
# toolkit apps generally) kept showing the plain stock X cursor over their
# own windows:
#   1. libxcb-cursor's theme lookup only checks the legacy ~/.icons path,
#      not the XDG ~/.local/share/icons one the theme was actually
#      installed to above - symlinking every variant into ~/.icons too
#      (confirmed via real-world reports of this exact polybar symptom)
#      covers both, and lets cursor-theme.sh switch to any of them later
#      without needing to re-symlink.
#   2. Some xcb-cursor-based apps resolve the theme via the Xcursor.theme/
#      Xcursor.size X resources (X RESOURCE_MANAGER, set by `xrdb`) rather
#      than (or in addition to) the environment variables - this rice never
#      used Xresources/xrdb for anything before, so nothing ever set them.
mkdir -p "$HOME/.icons"
for qvariant in Qogir Qogir-Dark Qogir-Manjaro Qogir-Manjaro-Dark Qogir-Ubuntu Qogir-Ubuntu-Dark; do
  [ -d "$HOME/.local/share/icons/$qvariant" ] && ln -sfn "$HOME/.local/share/icons/$qvariant" "$HOME/.icons/$qvariant"
done
cat > "$HOME/.Xresources" <<EOF
Xcursor.theme: $CURSOR_THEME_NAME
Xcursor.size: 24
EOF

mkdir -p "$CONF/gtk-3.0" "$CONF/gtk-4.0"
for gtk_settings in "$CONF/gtk-3.0/settings.ini" "$CONF/gtk-4.0/settings.ini"; do
  cat > "$gtk_settings" <<EOF
[Settings]
gtk-theme-name=$GTK_THEME_NAME
gtk-icon-theme-name=Papirus-Dark
gtk-application-prefer-dark-theme=1
gtk-font-name=Sans 10
gtk-cursor-theme-name=$CURSOR_THEME_NAME
gtk-cursor-theme-size=24
EOF
done
gsettings set org.gnome.desktop.interface icon-theme 'Papirus-Dark' 2>/dev/null || true
gsettings set org.gnome.desktop.interface gtk-theme "$GTK_THEME_NAME" 2>/dev/null || true
gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' 2>/dev/null || true
# GTK2 apps are rare these days but not extinct - ~/.gtkrc-2.0 is a
# completely different config file/format from gtk-3.0/settings.ini above
# and isn't covered by it. lxappearance (installed in section 1) is the
# standard self-service GUI for this if you'd rather pick interactively;
# this just seeds the same theme/icons so GTK2 apps don't look out of place
# by default.
if [ ! -f "$HOME/.gtkrc-2.0" ]; then
  cat > "$HOME/.gtkrc-2.0" <<EOF
gtk-theme-name="$GTK_THEME_NAME"
gtk-icon-theme-name="Papirus-Dark"
gtk-font-name="Sans 10"
EOF
fi

# GTK4 apps built with libadwaita (gnome-calendar, and others) hardcode
# Adwaita/Adwaita-dark and ignore gtk-theme-name entirely by design - the
# GTK_THEME env var is the one (unsupported but working) override that still
# forces them to load a named theme's CSS. environment.d is read once at
# session start, so this only takes effect after the next login.
mkdir -p "$CONF/environment.d"
cat > "$CONF/environment.d/gtk-theme.conf" <<EOF
GTK_THEME=$GTK_THEME_NAME
EOF

# XCURSOR_THEME/XCURSOR_SIZE - read by libXcursor, which is what actually
# resolves the pointer shape for X11-native apps and anything GTK/Qt-based
# that doesn't go through gtk-cursor-theme-name specifically (set above,
# but that alone doesn't cover non-GTK apps or the root window). Same
# once-per-login caveat as GTK_THEME above.
cat > "$CONF/environment.d/cursor-theme.conf" <<EOF
XCURSOR_THEME=$CURSOR_THEME_NAME
XCURSOR_SIZE=24
EOF

# ----------------------------------------------------------------------------
# 14. HP printer plugin check (best-effort — only runs if an HP device is
#     actually present)
# ----------------------------------------------------------------------------
# CUPS + HPLIP (installed above) cover the open-source rendering path for
# most printers, but several HP models - especially older "host-based"
# LaserJets/inkjets like the LaserJet P1006/P1005/P1018 - also need a
# proprietary HP-supplied plugin for actual rasterization. Without it, jobs
# sit in the queue and silently fail with "hplip.plugin-error" /
# "m_Job initialization failed with error = 48" in
# /var/log/cups/error_log, with no obvious error shown anywhere - confirmed
# directly against a real LaserJet P1006 on this exact setup.
#
# Only checked/installed if an HP device is actually detected (CUPS's
# discovered devices, or USB vendor ID 03f0) - most printers don't need this
# at all, so there's no reason to force an interactive EULA + download on
# everyone. hp-plugin's installed state lives in /var/lib/hp/hplip.state
# under a [plugin] section.
if command -v hp-plugin >/dev/null 2>&1 \
    && (lpinfo -v 2>/dev/null | grep -qi "hp\|hewlett" || lsusb 2>/dev/null | grep -qi "03f0"); then
  if grep -qx "installed = 1" /var/lib/hp/hplip.state 2>/dev/null; then
    log "HP proprietary plugin already installed."
  else
    log "HP printer detected without its proprietary plugin installed - running hp-plugin now (accept the download/license prompts, and your sudo password when asked)..."
    hp-plugin -i || warn "hp-plugin failed or was cancelled - re-run 'hp-plugin -i' manually later if print jobs silently sit in the queue."
  fi
else
  log "No HP printer detected - skipping HP plugin check (harmless if you add one later; just run 'hp-plugin -i' then)."
fi

# ----------------------------------------------------------------------------
# 14b. Audio: pin the Jabra Link 380 to its analog output profile
# ----------------------------------------------------------------------------
# The Jabra Link 380 USB dongle exposes both an Analog Stereo profile and an
# IEC958 (S/PDIF digital) profile. WirePlumber sometimes selects - or auto-
# switches to - the IEC958 one, which plays media (Spotify, YouTube, ...) at a
# heavily attenuated level, while a call that had grabbed the analog/headset
# routing still sounds fine - making it look app-specific when it's really the
# device profile. This drop-in forces the analog profile and disables auto-
# profile switching so it can't flip back. The +input:mono-fallback variant
# keeps the headset microphone available for meetings.
#
# The device.name match is a regex (leading ~) on the vendor portion only, so
# it works regardless of the dongle's serial number (0b0e is Jabra's USB
# vendor id). Harmless on machines without the dongle - the rule simply never
# matches - so it's written unconditionally, ready for the next time one is
# plugged in. Takes effect on the next WirePlumber start; the best-effort
# restart below applies it immediately if a user session is already running.
log "Writing WirePlumber rule to pin the Jabra Link 380 to its analog profile..."
mkdir -p "$CONF/wireplumber/wireplumber.conf.d"
cat > "$CONF/wireplumber/wireplumber.conf.d/51-jabra-analog.conf" <<'EOF'
monitor.alsa.rules = [
  {
    matches = [
      {
        device.name = "~alsa_card.usb.*Jabra_Link_380.*"
      }
    ]
    actions = {
      update-props = {
        device.profile = "output:analog-stereo+input:mono-fallback"
        api.acp.auto-profile = false
      }
    }
  }
]
EOF
if systemctl --user is-active --quiet wireplumber 2>/dev/null; then
  systemctl --user restart wireplumber 2>/dev/null \
    && log "WirePlumber restarted - Jabra rule active in this session." \
    || warn "Could not restart WirePlumber now - the rule applies on next login."
else
  log "WirePlumber not running in this session - the Jabra rule applies on next login."
fi

# ----------------------------------------------------------------------------
# 14c. CLIamp (terminal music player) - Mod+m
# ----------------------------------------------------------------------------
# Not packaged - vendor curl|sh installer fetches a prebuilt
# release binary (no Go/build deps needed) into ~/.local/bin, same shape as
# the Claude Code installer pattern used elsewhere. Best-effort like
# the Nerd Font above - a failed install just logs a warning.
if ! command -v cliamp >/dev/null 2>&1; then
  log "Installing CLIamp (terminal music player)..."
  if curl -fsSL https://cliamp.stream/install.sh | sh >/dev/null 2>&1 \
      && command -v cliamp >/dev/null 2>&1; then
    log "CLIamp installed ($(command -v cliamp)) - launch with Mod+m."
  else
    warn "CLIamp install failed (network issue) - install manually from https://www.cliamp.stream/ if you want it."
  fi
else
  log "CLIamp already installed, skipping."
fi

# ----------------------------------------------------------------------------
# 14d. Strata (GTK4 file manager) - github.com/lgse/strata
# ----------------------------------------------------------------------------
# Not packaged for Fedora - the upstream release ships a generic glibc
# tarball (built on Arch, but there is nothing Arch-specific in it: one
# static-ish binary + desktop metadata). glibc >= 2.39 and GTK >= 4.12
# are required - both satisfied by Fedora 44 and OpenMandriva Rolling.
# Strata is made the DEFAULT file manager: the inode/directory handler
# (per-user mimeapps.list via xdg-mime) and the org.freedesktop.FileManager1
# D-Bus service that backs "Open file location" - the per-user services
# dir shadows the system one (nautilus's here), and the service file is
# renamed to the bus name because D-Bus activation looks up <bus-name>.
# .service. Verified live: xdg-open launches Strata. Strata's own in-app
# updater (Settings -> Updates) can upgrade the binary later.
# Installed as "strata-files", not upstream's "strata": Strata Terminal (an
# unrelated program) also installs ~/.local/bin/strata and moves an existing
# one aside to strata.before-strata, which silently broke Mod+E. A file manager
# from an earlier run is copied to the new name; the check on the app id keeps
# Strata Terminal's launcher from being mistaken for it.
STRATA_BIN="$HOME/.local/bin/strata-files"
if [ ! -x "$STRATA_BIN" ]; then
  for __strata_old in "$HOME/.local/bin/strata" "$HOME/.local/bin/strata.before-strata" "$(command -v strata || true)"; do
    if [ -f "$__strata_old" ] && [ "$(head -c 4 "$__strata_old" | tail -c 3)" = "ELF" ] \
       && grep -qaF 'io.github.lgse.Strata' "$__strata_old"; then
      install -Dm755 "$__strata_old" "$STRATA_BIN" && log "Existing Strata file manager copied to $STRATA_BIN."
      break
    fi
  done
fi
if [ -x "$STRATA_BIN" ]; then
  log "Strata already installed, skipping."
else
  log "Installing Strata (GTK4 file manager)..."
  # runtime deps per the upstream README (package names verified against
  # OpenMandriva Rolling's repos); failures are non-fatal - the bar keeps pcmanfm.
  sudo dnf install -y --setopt=strict=0 \
    gtk4.0 gtksourceview5 lib64poppler-glib bubblewrap gvfs \
    gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-libav \
    ffmpeg ffmpegthumbs lib64raw \
    >/dev/null 2>&1 || warn "Strata runtime deps reported errors - continuing anyway."
  __strata_ver="1.0.0"
  case "$(uname -m)" in
    x86_64)  __strata_target="x86_64-unknown-linux-gnu" ;;
    aarch64) __strata_target="aarch64-unknown-linux-gnu" ;;
    *) __strata_target="" ;;
  esac
  __strata_ok=""
  if [ -n "$__strata_target" ]; then
    __strata_dir="$(mktemp -d)"
    __strata_base="https://github.com/lgse/strata/releases/download/v${__strata_ver}/strata-${__strata_ver}-${__strata_target}"
    if curl -fsSL --max-time 300 -o "$__strata_dir/strata.tar.gz" "${__strata_base}.tar.gz" >/dev/null 2>&1 \
       && curl -fsSL --max-time 60 -o "$__strata_dir/strata.tar.gz.sha256" "${__strata_base}.tar.gz.sha256" >/dev/null 2>&1 \
       && sed "s/strata-${__strata_ver}-${__strata_target}\.tar\.gz/strata.tar.gz/" "$__strata_dir/strata.tar.gz.sha256" \
            | (cd "$__strata_dir" && sha256sum --check - >/dev/null 2>&1) \
       && tar -xzf "$__strata_dir/strata.tar.gz" -C "$__strata_dir"; then
      __strata_src="$__strata_dir/strata-${__strata_ver}-${__strata_target}"
      mkdir -p "$HOME/.local/bin" \
        "$HOME/.local/share/applications" \
        "$HOME/.local/share/icons/hicolor/scalable/apps"
      install -Dm755 "$__strata_src/strata" "$STRATA_BIN"
      sed "s|^Exec=.*|Exec=$STRATA_BIN %U|" \
        "$__strata_src/io.github.lgse.Strata.desktop" \
        > "$HOME/.local/share/applications/io.github.lgse.Strata.desktop"
      install -Dm644 "$__strata_src/io.github.lgse.Strata.svg" \
        "$HOME/.local/share/icons/hicolor/scalable/apps/io.github.lgse.Strata.svg"
      update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1 || true
      gtk-update-icon-cache -qtf "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true
      if [ -x "$STRATA_BIN" ]; then
        log "Strata installed ($STRATA_BIN) - launch from the app menu."
        __strata_ok=1
      fi
    fi
    rm -rf "$__strata_dir"
  fi
  [ -n "$__strata_ok" ] || warn "Strata install failed (network issue or checksum mismatch) - install manually from https://github.com/lgse/strata/releases if you want it."
fi

# Make Strata the default file manager. Idempotent and run even when the
# binary was already present (covers installs from an earlier run of this
# section that predate the default switch). The service file is written
# directly rather than copied from the tarball (which is already cleaned
# up here): D-Bus activation requires it named after the bus name.
if [ -x "$STRATA_BIN" ]; then
  # An entry from an earlier run still points at the old "strata" name.
  if [ -f "$HOME/.local/share/applications/io.github.lgse.Strata.desktop" ]; then
    sed -i "s|^Exec=.*|Exec=$STRATA_BIN %U|" "$HOME/.local/share/applications/io.github.lgse.Strata.desktop"
  fi
  xdg-mime default io.github.lgse.Strata.desktop inode/directory
  xdg-mime default io.github.lgse.Strata.desktop inode/mount-point
  mkdir -p "$HOME/.local/share/dbus-1/services"
  cat > "$HOME/.local/share/dbus-1/services/org.freedesktop.FileManager1.service" <<STRATA_DBUS_EOF
[D-BUS Service]
Name=org.freedesktop.FileManager1
Exec=$STRATA_BIN --gapplication-service
STRATA_DBUS_EOF
  log "Strata is now the default file manager (inode/directory + org.freedesktop.FileManager1)."
fi

# ----------------------------------------------------------------------------
# 15. GTK / Neovim / VS Code themes matching every installed bar theme
# ----------------------------------------------------------------------------
# The HANCORE themes (and any of the old collection the user kept) are
# fed to the repo's own generate-gtk/nvim/vscode-themes.py as [colors]
# blocks in ~/.config/polybar/themes/<name>.ini - the same input format
# the old rice's own themes used - via rice-gen-driver.py, which patches
# the generators' hardcoded THEMES list to every installed theme before
# running them. Best-effort, like the old section: a missing repo dir
# only warns.
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RICEGEN_TMP="$(mktemp -d)"
cat > "$RICEGEN_TMP/rice-gen-driver.py" <<'RICEGENEOF'
#!/usr/bin/env python3
"""Drive the repo's generate-gtk/nvim/vscode/zed-themes.py for EVERY theme
currently installed in ~/.config/polybar/themes - the HANCORE themes'
[colors] blocks written by hancore-theme-gen.py, plus any of the rice's
own themes the user kept (they live in the same place, same format) -
instead of those generators' hardcoded THEMES lists.

Light themes (base color luminance > 0.5, none of the HANCORE set is
light today but the check is cheap) are collected the way the generators
expect LIGHT_THEMES.

Usage: rice-gen-driver.py <repo-dir-containing-the-generators>
"""
import configparser
import glob
import importlib.util
import os
import sys

repo = sys.argv[1]


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def luminance(h):
    h = h.lstrip("#")
    r, g, b = (int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def main():
    themes_dir = os.path.expanduser("~/.config/polybar/themes")
    names = sorted(os.path.basename(p)[:-4]
                   for p in glob.glob(os.path.join(themes_dir, "*.ini")))
    if not names:
        print("rice-gen-driver: no themes in %s, nothing to do" % themes_dir)
        return 0

    light = set()
    for n in names:
        parser = configparser.ConfigParser(interpolation=None)
        parser.read(os.path.join(themes_dir, "%s.ini" % n))
        if parser.has_section("colors") and luminance(parser["colors"]["base"]) > 0.5:
            light.add(n)
    print("rice-gen-driver: %d themes (%d light)" % (len(names), len(light)))

    for gen in ("generate-vscode-themes.py", "generate-gtk-themes.py",
                "generate-nvim-themes.py", "generate-zed-themes.py"):
        path = os.path.join(repo, gen)
        if not os.path.isfile(path):
            print("rice-gen-driver: %s not found, skipping" % gen)
            continue
        mod = load(path, gen.replace("-", "_"))
        mod.THEMES = names
        if hasattr(mod, "LIGHT_THEMES"):
            mod.LIGHT_THEMES = light
        if hasattr(mod, "_vscode_gen"):
            # generate-gtk/nvim/zed re-exec generate-vscode-themes.py as their
            # shared color-resolution module - patch that copy too, since
            # the GTK generator reads LIGHT_THEMES from it at call time.
            mod._vscode_gen.THEMES = names
            mod._vscode_gen.LIGHT_THEMES = light
        print("=== %s" % gen)
        mod.main()
    return 0


if __name__ == "__main__":
    sys.exit(main())
RICEGENEOF
if python3 -I "$RICEGEN_TMP/rice-gen-driver.py" "$REPO_DIR" >/dev/null; then
  log "Matching GTK (Rice-*), Neovim (rice-*) and VS Code themes generated."
else
  warn "GTK/Neovim/VS Code/Zed theme generation failed (repo dir: $REPO_DIR) - run it by hand: python3 sway-build/rice-gen-driver.py \"$REPO_DIR\""
fi
rm -rf "$RICEGEN_TMP"

log "Done."
cat <<'EOF'

────────────────────────────────────────────────────────────
 Next steps
────────────────────────────────────────────────────────────
 1. Log out.
 2. At the GDM login screen, click the gear icon next to the
    password field and select "Sway" (a native Wayland session —
    the sway package registers it automatically).
 3. First login will look mostly bare until waybar spawns (a couple
    seconds). If it doesn't appear, run
        ~/.local/bin/waybar-launch.sh
    from a kitty terminal (Mod+Return) to see errors directly.
 4. Brightness keys need the 'video' group membership added above -
    log out/in (or reboot) once for that to take effect.
 5. Multi-monitor: plug in your monitor(s), run `arandr` to drag them
    into the arrangement you want, then `autorandr --save mylayout` to
    save it. autorandr auto-detects and re-applies saved layouts on
    hotplug from then on, and its postswitch hook re-launches waybar
    and re-restores the wallpaper. By default sway leaves
    workspaces wherever they were first created, which feels like a
    separate desktop per monitor - edit the `workspace <n> output <name>`
    block near the top of the "workspaces" section in ~/.config/sway/config
    (commented out) to pin workspace ranges to specific outputs instead.
 6. udiskie (USB automount) and gammastep (night light) start silently
    in the background - no keybinding needed. Tray icons (1Password,
    Discord, OBS...) show in waybar's native tray. gammastep needs a
    location to compute sunrise/sunset; it uses
    geoclue2 automatically if available, otherwise edit
    ~/.config/gammastep/config.ini to set a fixed lat/lon (see
    `man gammastep`).
 7. Press Mod+shift+w to pick a real wallpaper - a solid dark
    placeholder is set initially so login isn't blank.
 8. Desktop theming comes from the HANCORE waybar collection - pick a
    theme with the app menu (Mod+alt+space -> Desktop Theme) or
    `waybar-theme.sh <name>`; one pick retints waybar, rofi, kitty,
    dunst, starship, sway borders, GTK, Neovim and VS Code together.

 Cheat sheet (Mod = Super/Windows key):
   Mod+Return        open kitty
   Mod+space         app launcher (rofi)
   Mod+e             file manager (Strata)
   Mod+shift+w       wallpaper picker (azote)
   Mod+l             lock screen
   Mod+shift+p       power menu (lock/suspend/logout/reboot/shutdown)
   Mod+shift+v       clipboard history (copyq)
   Print             screenshot (slurp region select + grim, satty annotate)
   Mod+shift+g       colorpicker (click a pixel, hex copied to clipboard)
   Mod+shift+q       close focused window
   Mod+f             fullscreen toggle
   Mod+shift+f       floating toggle
   Mod+1..9          switch workspace
   Mod+shift+1..9    move window to workspace
   Mod+h/j/k/l-ish   focus (h/j/k/; — see config)
   Mod+ctrl+h/l      focus next/prev monitor
   Mod+ctrl+shift+h/l move workspace to next/prev monitor
   Mod+shift+r       reload Sway (same as Mod+shift+c)
   Mod+shift+e       exit Sway (with confirm)
   XF86 media/volume/brightness keys all bound - see config for specifics.

 Waybar widgets are clickable where it makes sense:
   left/right-click the network, bluetooth, battery, clock or tray
   widgets - see each theme's own config.jsonc for specifics.

 Run `fastfetch` in a terminal for the obligatory rice screenshot.
────────────────────────────────────────────────────────────
EOF
