#!/usr/bin/env python3
"""Port fedora-niri-setup.sh -> openmandriva-niri-setup.sh.

Mirrors sway-build/port_openmandriva.py (the Sway OM port): the overwhelming
majority of the source - the niri config, every heredoc config, the HANCORE
theme pipeline, all helper scripts - is distro-independent and carried over
byte-for-byte. Only the package-manager surface changes.

To avoid two copies of the OpenMandriva infrastructure drifting apart, the
repo-setup preamble and the source-build section are IMPORTED from the Sway
port and reused verbatim (same rofi/dunst/gammastep/udiskie builds). This port
then layers on what is niri-specific:

  - niri itself is PACKAGED on OpenMandriva Rolling (ROME) and Cooker (verified
    via repology / the OpenMandrivaAssociation/niri package), so the Fedora
    yalter/niri COPR block is dropped entirely - niri comes straight from the
    dnf install. An older edition (Rock) without the package is caught by the
    existing mandatory-niri check, which bails with a clear message.
  - the niri config's `spawn-sh-at-startup ... dex-autostart` becomes a systemd
    xdg-autostart-generator spawn (OpenMandriva ships no dex-autostart), the
    niri analogue of the Sway port's dex replacement.
  - the Sway-only wdisplays source build is removed; niri uses nwg-displays,
    which is pipx-installed here when OpenMandriva doesn't package it.
  - satty is installed from its upstream GitHub release binary (not packaged on
    OpenMandriva); screenshot.sh falls back to a plain save+copy if that fails.
  - package renames shared with the Sway port (network-manager-applet ->
    networkmanager-applet, ImageMagick -> imagemagick, pipewire-pulseaudio ->
    pipewire-pulse, pipx -> python-pipx, jetbrains-mono-fonts ->
    fonts-ttf-nerd-jetbrains-mono, solaar-udev / dex-autostart dropped) plus
    the niri-only python3-gobject -> python-gobject3, python3-cairo ->
    python-cairo, gtk4 -> gtk4.0. --setopt=strict=0 skips any name OpenMandriva
    doesn't carry instead of aborting.

Every step is anchored on unique strings - never line numbers. WARN on a stale
anchor so drift gets noticed. Run the Fedora build first, then this.

Usage: python3 -I port_openmandriva_niri.py
"""
import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent
SRC = ROOT / "fedora-niri-setup.sh"
DST = ROOT / "openmandriva-niri-setup.sh"

# Reuse the Sway port's OpenMandriva infrastructure verbatim (DRY - the repo
# treats the OM port as byte-for-byte parity; one source of truth for the repo
# preamble and the rofi/dunst/gammastep/udiskie builds).
sys.path.insert(0, str(ROOT / "sway-build"))
import port_openmandriva as sp  # noqa: E402

OM_PREAMBLE = sp.OM_PREAMBLE

# Niri source-build section = the Sway one MINUS the wdisplays block (niri uses
# nwg-displays) PLUS an nwg-displays pipx install.
NWG_DISPLAYS_BLOCK = r'''# nwg-displays (the niri/sway display-layout GUI wired to the app menu's
# "Display Settings") - OpenMandriva may not package it and PyPI doesn't carry
# it, so pipx installs the pinned upstream tag from git when missing, with access to the system GTK/PyGObject bindings
# (--system-site-packages). It calls wlr-randr/niri at runtime. wlr-randr (CLI)
# and ~/.local/bin/arrange-displays.sh (Mod+Shift+o) manage monitors without it,
# so this is best-effort like the rest of section 1a.
if ! command -v nwg-displays >/dev/null 2>&1; then
  log "Installing nwg-displays (pipx - not packaged for OpenMandriva)..."
  om_build_deps python python-ensurepip python-gi wlr-randr \
    'typelib(Gtk) = 3.0' 'typelib(GtkLayerShell)' gtk-layer-shell
  OM_PIPX=""
  if command -v pipx >/dev/null 2>&1; then
    OM_PIPX="$(command -v pipx)"
  elif sudo curl -fsSL --retry 3 -o /usr/local/bin/pipx https://github.com/pypa/pipx/releases/latest/download/pipx.pyz 2>/dev/null \
      && sudo chmod 755 /usr/local/bin/pipx; then
    OM_PIPX=/usr/local/bin/pipx
  fi
  if [ -n "$OM_PIPX" ] \
      && sudo env PATH="/usr/local/bin:$PATH" "$OM_PIPX" install --global --system-site-packages "git+https://github.com/nwg-piotr/nwg-displays@v0.5.0" >/dev/null 2>&1 \
      && command -v nwg-displays >/dev/null 2>&1; then
    log "nwg-displays installed."
  else
    warn "nwg-displays install failed - use Mod+Shift+o (arrange-displays) or wlr-randr (CLI) for monitor management."
  fi
fi

'''

# xwayland-satellite is niri-ONLY: niri has no built-in XWayland, whereas Sway
# (wlroots) does - so this block is appended only to the niri source-builds, not
# the shared OM_SOURCE_BUILDS.
XWAYLAND_SATELLITE_BLOCK = r'''# xwayland-satellite - niri has NO built-in XWayland (unlike Sway/wlroots), so
# X11 apps need it - notably the Greenshot editor, which is an Avalonia app on
# the X11 backend. niri 26+ auto-spawns the binary when it is on PATH and points
# DISPLAY at it (no niri config needed). OpenMandriva does not package it (only
# an open request, OpenMandrivaAssociation/distribution#3534), so build the Rust
# source and install to /usr/local/bin. The Xwayland server itself is the runtime
# dependency (its package name differs across editions, so try both, strict=0).
if ! command -v xwayland-satellite >/dev/null 2>&1 && [ ! -x /usr/local/bin/xwayland-satellite ]; then
  log "Building xwayland-satellite from source (not packaged for OpenMandriva; niri needs it for X11 apps like Greenshot)..."
  sudo dnf install -y --setopt=strict=0 xwayland x11-server-xwayland >/dev/null 2>&1 || true
  om_build_deps cargo rust clang pkgconf lib64xcb-devel lib64xcb-cursor-devel
  OMT="$(mktemp -d)"
  if d="$(om_fetch_tarball https://github.com/Supreeeme/xwayland-satellite/archive/refs/tags/v0.8.3.tar.gz "$OMT")" \
      && (cd "$d" && cargo build --release >/dev/null 2>&1) \
      && sudo install -m755 "$d/target/release/xwayland-satellite" /usr/local/bin/ \
      && [ -x /usr/local/bin/xwayland-satellite ]; then
    log "xwayland-satellite installed to /usr/local/bin - log out and back in so niri auto-spawns it; X11 apps (Greenshot) then work."
  else
    warn "xwayland-satellite build failed - X11 apps (e.g. Greenshot) will not run under niri on this OpenMandriva release."
  fi
  sudo rm -rf "$OMT"   # sudo install steps leave root-owned files in the tree
fi

'''

_sb = sp.OM_SOURCE_BUILDS
_wd = "# wdisplays (the Wayland/wlroots display GUI"
if _wd in _sb:
    _sb = _sb[:_sb.index(_wd)]
else:
    print("WARN: wdisplays marker not found in the Sway source-builds - carrying it over as-is")
OM_SOURCE_BUILDS_NIRI = (
    _sb.rstrip("\n") + "\n\n"
    + NWG_DISPLAYS_BLOCK.rstrip("\n") + "\n\n"
    + XWAYLAND_SATELLITE_BLOCK.rstrip("\n") + "\n\n"
)

# niri comes from OpenMandriva's own repos - the OM repo preamble replaces the
# Fedora COPR enable, so the repos are live before the dnf install below.
OM_NIRI_SOURCE = OM_PREAMBLE + '''# niri is PACKAGED in OpenMandriva's own repositories (Rolling/ROME and Cooker,
# verified against the repo metadata) - no COPR is needed, unlike Fedora. It is
# pulled in by the dnf install below. On an older edition (e.g. Rock) that
# predates the niri package, switch to ROME/Cooker: the mandatory check further
# down bails with a clear message rather than configuring an absent compositor.
'''

# satty: GitHub release binary (assets are satty-<arch>-unknown-linux-gnu.tar.gz,
# unversioned filename under the vX.Y.Z tag).
OM_SATTY = r'''# satty (screenshot annotator) - not packaged on OpenMandriva; install the
# upstream GitHub release binary into /usr/local/bin. screenshot.sh falls back
# to a plain save+copy if this fails.
if ! command -v satty >/dev/null 2>&1; then
  log "Installing satty from its GitHub release (not packaged for OpenMandriva)..."
  case "$(uname -m)" in
    x86_64)  __satty_arch="x86_64" ;;
    aarch64) __satty_arch="aarch64" ;;
    *)       __satty_arch="" ;;
  esac
  if [ -n "$__satty_arch" ]; then
    __satty_tag=$(curl -fsSL https://api.github.com/repos/gabm/Satty/releases/latest 2>/dev/null \
      | grep -oE '"tag_name":[[:space:]]*"v[0-9.]+"' | grep -oE 'v[0-9.]+' || true)
    [ -z "$__satty_tag" ] && __satty_tag=v0.22.0
    __satty_tmp="$(mktemp -d)"
    if curl -fsSL --retry 3 --max-time 120 -o "$__satty_tmp/satty.tar.gz" \
         "https://github.com/gabm/Satty/releases/download/${__satty_tag}/satty-${__satty_arch}-unknown-linux-gnu.tar.gz" 2>/dev/null \
       && tar -xzf "$__satty_tmp/satty.tar.gz" -C "$__satty_tmp" 2>/dev/null \
       && __satty_bin="$(find "$__satty_tmp" -type f -name satty | head -1)" \
       && [ -n "$__satty_bin" ] \
       && sudo install -m755 "$__satty_bin" /usr/local/bin/satty; then
      log "satty installed to /usr/local/bin."
    else
      warn "satty install failed - screenshots fall back to a plain save+copy. Install satty later (github.com/gabm/Satty)."
    fi
    rm -rf "$__satty_tmp"
  fi
fi
'''

DEX_REPLACEMENT_NIRI = (
    'spawn-sh-at-startup "systemctl --user set-environment XDG_CURRENT_DESKTOP=niri; '
    'systemctl --user daemon-reload; systemctl --user start xdg-desktop-autostart.target"'
)

HEADER = '''#!/usr/bin/env bash
# ============================================================================
# Niri "hackerbox" post-install script - OpenMandriva Linux (HANCORE waybar themes)
#
# A scrolling-tiling Wayland rice built on niri (github.com/YaLTeR/niri), the
# sibling of this repo's Sway rice. It reuses the SAME theme collection and
# switcher: HANCORE-linux/waybar-themes, fetched and adapted at install time, so
# one pick retints waybar, rofi, kitty, dunst, starship, the niri focus-ring,
# GTK, Neovim and VS Code together.
#
# Ported from this repo's fedora-niri-setup.sh. Almost all of this file - the
# niri config, every heredoc config, the HANCORE theme pipeline, all helper
# scripts - is distro-independent and carried over byte-for-byte. Only the
# package-manager surface changes: OpenMandriva repo-tree detection +
# extra/restricted/non-free enabling, --setopt=strict=0 installs, verified
# package renames, and source/pip/binary installs for what OpenMandriva doesn't
# package (Wayland rofi, current dunst, gammastep on Rock, udiskie, nwg-displays,
# satty). niri itself is PACKAGED on OpenMandriva Rolling (ROME) and Cooker - no
# COPR is needed (unlike Fedora); an older edition without the niri package is
# caught by the mandatory check below.
#
# Installs: niri (OpenMandriva repos), waybar, swaybg, swayidle, swaylock, rofi
#           (Wayland, source), dunst (source), kitty, grim/slurp/satty (GitHub
#           release binary; screenshot.sh falls back to save+copy if absent),
#           imagemagick, brightnessctl, playerctl, fastfetch, Nerd Font
#           (fonts-ttf-nerd-jetbrains-mono), tray helpers, GTK/icon themes,
#           copyq, udiskie (pipx), gammastep, azote, nwg-displays (pipx),
#           volume/brightness OSD popups, and NiriMod (github.com/srinivasr/
#           NiriMod) - a GTK4 settings editor for niri, bound to Mod+Shift+S.
#
# Idempotent-ish: safe to re-run, but back up existing configs first if you
# have your own dotfiles - this OVERWRITES the files listed above.
# ===============================================================================
'''



OM_MOORING = r"""# ----------------------------------------------------------------------------
# 8b. Mooring - Android phone hub (PyQt6; github.com/ms4ndst/mooring)
# ----------------------------------------------------------------------------
# Fedora installs Mooring's prebuilt noarch RPM; on OpenMandriva that RPM is
# unusable (it hardcodes /usr/lib/python3.14 site-packages and Fedora package
# names), so install the tagged source with pipx against the system PyQt6
# (--system-site-packages) and copy its .desktop/icon/metainfo. Runtime backend
# under OM's names: kdeconnect, sshfs, android-tools (adb), scrcpy.
log "Installing Mooring (Android phone hub)..."
if command -v mooring >/dev/null 2>&1; then
  log "Mooring already installed, skipping."
else
  sudo dnf install -y --setopt=strict=0 kdeconnect sshfs android-tools scrcpy \
    python-qt6 python-jeepney python-imaging python-pip >/dev/null 2>&1 || true
  OM_PIPX=""
  if command -v pipx >/dev/null 2>&1; then
    OM_PIPX="$(command -v pipx)"
  elif sudo curl -fsSL --retry 3 -o /usr/local/bin/pipx https://github.com/pypa/pipx/releases/latest/download/pipx.pyz 2>/dev/null \
      && sudo chmod 755 /usr/local/bin/pipx; then
    OM_PIPX=/usr/local/bin/pipx
  fi
  MOORING_TAG="$(curl -fsSL https://api.github.com/repos/ms4ndst/mooring/releases/latest 2>/dev/null \
    | grep -oE '"tag_name":[[:space:]]*"[^"]+"' | grep -oE 'v[0-9][^"]*' || true)"
  MOORING_TMP="$(mktemp -d)"
  if [ -n "$OM_PIPX" ] && [ -n "$MOORING_TAG" ] \
      && d="$(om_fetch_tarball "https://github.com/ms4ndst/mooring/archive/refs/tags/$MOORING_TAG.tar.gz" "$MOORING_TMP")" \
      && sudo env PATH="/usr/local/bin:$PATH" "$OM_PIPX" install --global --system-site-packages "$d" >/dev/null 2>&1 \
      && command -v mooring >/dev/null 2>&1; then
    sudo install -Dm644 "$d/data/io.github.ms4ndst.Mooring.desktop" \
      /usr/local/share/applications/io.github.ms4ndst.Mooring.desktop 2>/dev/null || true
    sudo install -Dm644 "$d/data/io.github.ms4ndst.Mooring.metainfo.xml" \
      /usr/local/share/metainfo/io.github.ms4ndst.Mooring.metainfo.xml 2>/dev/null || true
    __m_icon="$(find "$d" -name 'io.github.ms4ndst.Mooring.svg' 2>/dev/null | head -1 || true)"
    [ -n "$__m_icon" ] && sudo install -Dm644 "$__m_icon" \
      /usr/local/share/icons/hicolor/scalable/apps/io.github.ms4ndst.Mooring.svg 2>/dev/null || true
    log "Mooring $MOORING_TAG installed - pair your phone in KDE Connect; the tray icon shows in Waybar."
    # Optional PyAV for the embedded Mirror page - best-effort, into Mooring's venv.
    if sudo env PATH="/usr/local/bin:$PATH" "$OM_PIPX" inject --global mooring av >/dev/null 2>&1; then
      log "PyAV (av) installed - Mooring's embedded Mirror page is enabled."
    else
      warn "Optional PyAV not installed - Mooring's Pop out mirror (scrcpy window) still works."
    fi
  else
    warn "Mooring install failed - install manually from github.com/ms4ndst/mooring (pipx install --system-site-packages <source dir>)."
  fi
  sudo rm -rf "$MOORING_TMP"   # pipx built the tree as root (build/, *.egg-info)
fi

"""

OM_YAZI = r"""# ----------------------------------------------------------------------------
# 9f2. Yazi (terminal file manager, Mod+Y) - floating toggle like cliamp.
# Packaged on OpenMandriva Rolling/Cooker; Rock doesn't carry it, so fall back
# to the upstream release binary (github.com/sxyazi/yazi) in /usr/local/bin.
# Pairs with the GUI Strata (Mod+E).
# ----------------------------------------------------------------------------
if command -v yazi >/dev/null 2>&1; then
  log "Yazi already installed, skipping."
else
  log "Installing Yazi (terminal file manager)..."
  # yazi plus the preview/helper tools it uses when present (video thumbnails,
  # archives, PDF/JSON/SVG/image previews, search, clipboard) - OM names.
  sudo dnf install -y --setopt=strict=0 \
    yazi \
    ffmpegthumbnailer p7zip jq poppler \
    fd-find rust-ripgrep fzf zoxide resvg imagemagick wl-clipboard \
    >/dev/null 2>&1 || true
  if ! command -v yazi >/dev/null 2>&1; then
    case "$(uname -m)" in
      x86_64|aarch64) __yazi_arch="$(uname -m)" ;;
      *)              __yazi_arch="" ;;
    esac
    __yazi_tmp="$(mktemp -d)"
    if [ -n "$__yazi_arch" ] \
        && curl -fsSL --retry 3 -o "$__yazi_tmp/yazi.zip" \
             "https://github.com/sxyazi/yazi/releases/latest/download/yazi-${__yazi_arch}-unknown-linux-gnu.zip" 2>/dev/null \
        && (cd "$__yazi_tmp" && python3 -m zipfile -e yazi.zip . >/dev/null 2>&1) \
        && __yazi_dir="$(dirname "$(find "$__yazi_tmp" -type f -name yazi | head -1)")" \
        && [ -f "$__yazi_dir/yazi" ] \
        && sudo install -m755 "$__yazi_dir/yazi" /usr/local/bin/yazi \
        && { [ ! -f "$__yazi_dir/ya" ] || sudo install -m755 "$__yazi_dir/ya" /usr/local/bin/ya; }; then
      :
    fi
    rm -rf "$__yazi_tmp"
  fi
  if command -v yazi >/dev/null 2>&1; then
    log "Yazi installed - summon with Mod+Y."
  else
    warn "Yazi install failed - get it from github.com/sxyazi/yazi/releases into /usr/local/bin."
  fi
fi

"""


# Shared with the Sway port (sway-build/port_openmandriva.py).
OM_ALARM_LAUNCH = sp.OM_ALARM_LAUNCH

def main():
    src = SRC.read_text(encoding="utf-8")
    out = src
    misses = []

    def sub(old, new, count=1, why=""):
        nonlocal out
        n = out.count(old)
        if n < count:
            misses.append("%s (%d/%d found)%s" % (old[:60], n, count, ": " + why if why else ""))
            return
        out = out.replace(old, new, count)

    def soft(old, new):
        """Prose replacement that is fine to be absent (no miss warning)."""
        nonlocal out
        out = out.replace(old, new)

    # ---- header ----------------------------------------------------------
    marker = "# ===============================================================================\n"
    hdr_end = src.index("# ===============================================================================\nset -euo pipefail")
    out = out.replace(src[:hdr_end + len(marker)], HEADER, 1)

    # ---- dnf gate --------------------------------------------------------
    sub('  echo "This script targets Fedora (dnf not found). Aborting." >&2',
        '  echo "This script targets OpenMandriva Linux (dnf not found). Aborting." >&2')

    # ---- snapper description ---------------------------------------------
    sub('--description "before fedora-niri-setup.sh"',
        '--description "before openmandriva-niri-setup.sh"')

    # ---- COPR enable block -> OM repo preamble + "niri from OM repos" note -
    sub('''# niri is not in Fedora's repos; the upstream author maintains the yalter/niri
# COPR (stable). dnf5's copr plugin ships with dnf-plugins-core.
log "Enabling the yalter/niri COPR (upstream niri builds for Fedora)..."
sudo dnf install -y dnf-plugins-core >/dev/null 2>&1 || true
if ! sudo dnf copr enable -y yalter/niri 2>/dev/null; then
  warn "Could not enable the yalter/niri COPR automatically. If niri fails to install below, enable it manually: sudo dnf copr enable yalter/niri"
fi''',
        OM_NIRI_SOURCE.rstrip("\n"))

    # ---- main dnf install block ------------------------------------------
    sub('''log "Installing niri + the Wayland rice toolkit via dnf..."
# --skip-unavailable: dnf5 otherwise cancels the WHOLE transaction over a single
# name the repos don't carry (nwg-displays once did exactly that - it isn't
# packaged for Fedora, see the pipx install in section 9b).
sudo dnf install -y --skip-unavailable \\
  niri \\
  waybar swaybg swayidle swaylock \\
  cava btop \\
  grim slurp wl-clipboard \\
  rofi-wayland dunst kitty \\
  xdg-desktop-portal xdg-desktop-portal-gtk xdg-desktop-portal-gnome \\
  network-manager-applet blueman lxqt-policykit pipewire-pulseaudio wireplumber \\
  copyq udiskie gammastep libnotify gnome-calendar qalculate-gtk \\
  azote wlr-randr \\
  system-config-printer \\
  lxappearance papirus-icon-theme adwaita-cursor-theme \\
  fastfetch git curl unzip jq ImageMagick fortune-mod xdotool \\
  brightnessctl playerctl pipx dex-autostart dnf-utils gtk-layer-shell \\
  solaar solaar-udev evolution-data-server \\
  plymouth plymouth-plugin-script \\
  gtk4 libadwaita python3-gobject python3-cairo \\
  jetbrains-mono-fonts \\
  || warn "Some packages failed to install - check the dnf output above; the rice still works without the optional ones."''',
        '''log "Installing niri + the Wayland rice toolkit via dnf (--setopt=strict=0: names OpenMandriva doesn't carry are skipped, then built or substituted below)..."
# Package-name deltas verified against OpenMandriva's repository metadata:
#   rofi-wayland dropped (OM's rofi is X11-only; Wayland rofi is built from
#     source in section 1a), dex-autostart dropped (systemd's
#     xdg-autostart-generator takes over in the niri config), solaar-udev
#     dropped (solaar ships its own udev rules), network-manager-applet ->
#     networkmanager-applet, ImageMagick -> imagemagick, pipewire-pulseaudio ->
#     pipewire-pulse, pipx -> python-pipx (Rolling; Rock gets pipx from the
#     upstream pipx.pyz in section 1a), jetbrains-mono-fonts ->
#     fonts-ttf-nerd-jetbrains-mono, gtk4 -> gtk4.0, python3-gobject ->
#     python-gobject3, python3-cairo -> python-cairo. gammastep/udiskie aren't
#     on Rock - strict=0 skips them and section 1a covers them. satty and
#     nwg-displays are installed further down (GitHub release binary / pipx)
#     when dnf doesn't carry them. OM splits GObject typelibs into
#     lib64*-gir* packages that its azote RPM doesn't require, so Gtk/Gdk 3.0 +
#     GdkPixbuf are named explicitly (without them azote dies at import);
#     likewise NiriMod's Gtk 4.0 + Adw typelibs (libadwaita -> lib64adwaita +
#     lib64adwaita-gir, + lib64gtk-gir4.0).
sudo dnf install -y --setopt=strict=0 \\
  niri \\
  waybar swaybg swayidle swaylock \\
  cava btop \\
  grim slurp wl-clipboard \\
  dunst kitty \\
  xdg-desktop-portal xdg-desktop-portal-gtk xdg-desktop-portal-gnome \\
  networkmanager-applet blueman lxqt-policykit pipewire-pulse wireplumber \\
  copyq udiskie gammastep libnotify gnome-calendar qalculate-gtk \\
  azote wlr-randr lib64gtk-gir3.0 lib64gdk-gir3.0 lib64gdk_pixbuf-gir2.0 \\
  system-config-printer \\
  lxappearance papirus-icon-theme adwaita-cursor-theme \\
  fastfetch git curl unzip jq imagemagick fortune-mod xdotool \\
  brightnessctl playerctl python-pipx dnf-utils nwg-displays \\
  solaar evolution-data-server \\
  plymouth plymouth-plugin-script \\
  gtk4.0 lib64gtk-gir4.0 lib64adwaita lib64adwaita-gir python-gobject3 python-cairo \\
  fonts-ttf-nerd-jetbrains-mono \\
  || warn "Some packages failed to install - check the dnf output above; the rice still works without the optional ones."''')

    # ---- mandatory-niri check: drop the COPR mention from the comment ----
    sub("# niri itself is mandatory - bail early with a clear message if the COPR step\n"
        "# did not land it, rather than writing configs for a compositor that is absent.",
        "# niri itself is mandatory - bail early with a clear message if the dnf install\n"
        "# did not land it, rather than writing configs for a compositor that is absent.")

    # ---- mandatory-niri bail message: no COPR on OpenMandriva ------------
    sub('''  warn "niri is not installed. Enable the COPR and install it, then re-run:"
  warn "  sudo dnf copr enable yalter/niri && sudo dnf install niri"''',
        '''  warn "niri is not installed. OpenMandriva packages niri in its Rolling (ROME)"
  warn "and Cooker repositories - switch to one of those editions, then re-run:"
  warn "  sudo dnf install niri"''')

    # ---- satty: GitHub release binary ------------------------------------
    sub('''# satty (screenshot annotator) - not packaged for Fedora; install the upstream
# GitHub release binary into /usr/local/bin (the Sway rice does the same).
# screenshot.sh falls back to a plain save+copy if this fails.
if ! command -v satty >/dev/null 2>&1; then
  case "$(uname -m)" in
    x86_64)  __satty_arch="x86_64" ;;
    aarch64) __satty_arch="aarch64" ;;
    *)       __satty_arch="" ;;
  esac
  if [ -n "$__satty_arch" ]; then
    log "Installing satty from its GitHub release (not packaged for Fedora)..."
    __satty_tag=$(curl -fsSL https://api.github.com/repos/gabm/Satty/releases/latest 2>/dev/null \\
      | grep -oE '"tag_name":[[:space:]]*"v[0-9.]+"' | grep -oE 'v[0-9.]+' || true)
    [ -z "$__satty_tag" ] && __satty_tag=v0.22.0
    __satty_tmp="$(mktemp -d)"
    if curl -fsSL --retry 3 --max-time 120 -o "$__satty_tmp/satty.tar.gz" \\
         "https://github.com/gabm/Satty/releases/download/${__satty_tag}/satty-${__satty_arch}-unknown-linux-gnu.tar.gz" 2>/dev/null \\
       && tar -xzf "$__satty_tmp/satty.tar.gz" -C "$__satty_tmp" 2>/dev/null \\
       && __satty_bin="$(find "$__satty_tmp" -type f -name satty | head -1)" \\
       && [ -n "$__satty_bin" ] \\
       && sudo install -m755 "$__satty_bin" /usr/local/bin/satty; then
      log "satty installed to /usr/local/bin."
    else
      warn "satty install failed - screenshots fall back to a plain save+copy. Install satty later (github.com/gabm/Satty)."
    fi
    rm -rf "$__satty_tmp"
  else
    warn "satty: no prebuilt binary for $(uname -m) - screenshots fall back to a plain save+copy."
  fi
fi''',
        OM_SATTY.rstrip("\n"))

    # ---- section 1a source builds, inserted before section 2 -------------
    anchor2 = "# ----------------------------------------------------------------------------\n# 2. Nerd Font"
    sub(anchor2, OM_SOURCE_BUILDS_NIRI + anchor2)

    # ---- section-2 heading: OM ships the patched font --------------------
    sub("# 2. Nerd Font (JetBrainsMono) — official Fedora repos don't ship patched fonts",
        "# 2. Nerd Font (JetBrainsMono) — OpenMandriva ships the patched font\n"
        "#    (fonts-ttf-nerd-jetbrains-mono), so this section usually skips itself")

    # ---- niri config: dex spawn -> systemd xdg-autostart generator -------
    sub('spawn-sh-at-startup "command -v dex-autostart >/dev/null && dex-autostart -a -e niri"',
        DEX_REPLACEMENT_NIRI)

    # ---- screensaver / set-logo artwork: Fedora -> OpenMandriva ----------
    sub('FEDORA_SVG="/usr/share/fedora-logos/fedora_logo.svg"',
        'OPENMANDRIVA_SVG="/usr/share/icons/hicolor/scalable/apps/openmandriva.svg"\n'
        '[ -f "$OPENMANDRIVA_SVG" ] || OPENMANDRIVA_SVG="/usr/share/icons/openmandriva.svg"\n'
        '[ -f "$OPENMANDRIVA_SVG" ] || OPENMANDRIVA_SVG="/usr/share/icons/hicolor/scalable/apps/distributor-logo.svg"',
        count=2)
    out = out.replace('[ -f "$FEDORA_SVG" ]', '[ -f "$OPENMANDRIVA_SVG" ]')
    out = out.replace('magick -background none "$FEDORA_SVG" -auto-orient',
                      'magick -background none "$OPENMANDRIVA_SVG" -auto-orient', 2)
    sub('  [ -s "$LOGO" ] || fastfetch --logo Fedora -s none > "$LOGO"',
        '  [ -s "$LOGO" ] || fastfetch --logo OpenMandriva -s none > "$LOGO"')
    sub('    command -v fastfetch >/dev/null 2>&1 && fastfetch --logo Fedora -s none >"$LOGO"',
        '    command -v fastfetch >/dev/null 2>&1 && fastfetch --logo OpenMandriva -s none >"$LOGO"')
    soft("# Fall back to the old typed-letter banner if ImageMagick or the Fedora",
         "# Fall back to the old typed-letter banner if ImageMagick or the distro")
    soft('  echo "  Fedora:        sudo dnf install ImageMagick" >&2',
         '  echo "  OpenMandriva:  sudo dnf install imagemagick" >&2')

    # ---- znver1 arch in the update-count regex ---------------------------
    sub(r"grep -cE '^\S+\.(x86_64|noarch|i686|aarch64|s390x|ppc64le)[[:space:]]'",
        r"grep -cE '^\S+\.(x86_64|noarch|i686|aarch64|znver1|s390x|ppc64le)[[:space:]]'",
        count=1)

    # ---- Strata runtime deps: OpenMandriva package names -----------------
    sub('''  sudo dnf install -y --skip-unavailable \\
    gtk4 gtksourceview5 poppler-glib bubblewrap gvfs \\
    gstreamer1-plugins-base gstreamer1-plugins-good gstreamer1-plugin-libav \\
    ffmpegthumbnailer LibRaw \\
    >/dev/null 2>&1 || warn "Strata runtime deps reported errors - continuing anyway."
  # ffmpeg: keep an existing one (RPM Fusion's full "ffmpeg" conflicts with
  # Fedora's ffmpeg-free, and plain "ffmpeg" isn't in Fedora's own repos);
  # otherwise install Fedora's ffmpeg-free.
  command -v ffmpeg >/dev/null 2>&1 || sudo dnf install -y ffmpeg-free >/dev/null 2>&1 || true''',
        '''  sudo dnf install -y --setopt=strict=0 \\
    gtk4.0 gtksourceview5 lib64poppler-glib bubblewrap gvfs \\
    gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-libav \\
    ffmpeg ffmpegthumbs lib64raw \\
    >/dev/null 2>&1 || warn "Strata runtime deps reported errors - continuing anyway."''')

    # ---- remaining Fedora prose -> distro (soft; fine if absent) ---------
    soft("# Not packaged for Fedora", "# Not packaged for OpenMandriva")
    soft("no usable Fedora package or COPR exists", "no usable package exists on either distro")
    # generated niri config's own header line
    soft("// Niri rice config - Fedora. Written by fedora-niri-setup.sh.",
         "// Niri rice config - OpenMandriva. Written by openmandriva-niri-setup.sh.")
    # user-visible screensaver prompt + its surrounding helper-script comments
    soft("for the Fedora default: \" INPUT", "for the distro default: \" INPUT")
    soft("# half-block art (█▀▄) the Fedora logo uses in screensaver.sh. Matches",
         "# half-block art (█▀▄) the distro logo uses in screensaver.sh. Matches")
    soft("# screensaver.sh's own lazy Fedora-logo generation, which only writes if",
         "# screensaver.sh's own lazy distro-logo generation, which only writes if")
    soft("# conversion screensaver.sh runs on the Fedora logo SVG.",
         "# conversion screensaver.sh runs on the distro logo SVG.")
    soft("# Reset mode - regenerates the exact same Fedora block-art logo",
         "# Reset mode - regenerates the exact same distro block-art logo")
    soft("# pipeline against the real Fedora SVG, reusing this script's own",
         "# pipeline against the real distro SVG, reusing this script's own")
    soft("# Same fallback screensaver.sh itself uses if the Fedora SVG isn't",
         "# Same fallback screensaver.sh itself uses if the distro SVG isn't")
    soft("# installed (non-Fedora system) or the pipeline above produced nothing.",
         "# installed (non-standard install) or the pipeline above produced nothing.")
    soft("# correctly the same way the Fedora SVG is in screensaver.sh. Otherwise",
         "# correctly the same way the distro SVG is in screensaver.sh. Otherwise")
    soft("# visual scale as the block Fedora logo (which targets an 80-column",
         "# visual scale as the block distro logo (which targets an 80-column")
    soft("# \"Caffeine\" toggle - no packaged equivalent exists for Fedora (neither dnf",
         "# \"Caffeine\" toggle - no packaged equivalent exists for this distro (neither dnf")
    soft('"custom/gpu-usage",                     # gpu-usage-waybar not on Fedora',
         '"custom/gpu-usage",                     # gpu-usage-waybar not packaged')
    soft("this rice's Sway/Fedora setup.", "this rice's Sway setup.")
    soft("The real wttrbar (github.com/bjesus/wttrbar) is a Go binary not packaged for\nFedora. This implements the subset",
         "The real wttrbar (github.com/bjesus/wttrbar) is a Go binary not packaged for\nFedora or OpenMandriva. This implements the subset")

    # Mooring + Yazi: the Fedora blocks use COPRs and a .fc44 RPM, so swap each
    # whole block (by its banner markers) for an OpenMandriva-native install.
    # Mooring's RPM can't be reused: it hardcodes /usr/lib/python3.14 while OM
    # Rolling is on 3.15, and its Requires are Fedora names (kde-connect,
    # fuse-sshfs) - so pipx-install the tagged source instead.
    def swap_block(start, end, repl, what):
        nonlocal out
        if start in out and end in out:
            i, j = out.index(start), out.index(end)
            out = out[:i] + repl + out[j:]
        else:
            misses.append(f"{what}: block markers not found")
    swap_block("# ----------------------------------------------------------------------------\n# 8b. Mooring",
               "# ----------------------------------------------------------------------------\n# 9. Base GTK theme",
               OM_MOORING, "Mooring swap")
    swap_block("# ----------------------------------------------------------------------------\n# 9f2. Yazi",
               "# ----------------------------------------------------------------------------\n# 9g. Audio",
               OM_YAZI, "Yazi swap")

    # ---- calendar reminders: evolution-alarm-notify instead of the daemon --
    # calendar-reminder-daemon.py needs the EDataServer/ECal GObject typelibs,
    # but OpenMandriva builds evolution-data-server WITHOUT introspection (no
    # typelibs on Rolling or Rock) and its libical is 4.0, not 3.0 - the daemon
    # dies at import. Use EDS's own evolution-alarm-notify in tray-only mode
    # instead: no dialogue window, and each reminder goes out as a GNotification,
    # which outside GNOME Shell GLib routes via org.freedesktop.Notifications to
    # dunst (themed, honours Do Not Disturb). Recurrence/timezone/VALARM maths is
    # EDS's own. Same startup hook, so the niri config line stays untouched.
    sub("pgrep -f calendar-reminder-daemon.py >/dev/null || exec python3 ~/.local/bin/calendar-reminder-daemon.py\n",
        OM_ALARM_LAUNCH)
    sub("""# evolution-alarm-notify's own GTK reminder popup is replaced by
# calendar-reminder-daemon.py (themed dunst notifications). It is D-Bus
# activatable, so masking the user unit is needed in addition to Hidden=true.
cat > "$CONF/autostart/org.gnome.Evolution-alarm-notify.desktop" <<EOF
[Desktop Entry]
Name=Evolution Alarm Notify
Exec=evolution-alarm-notify
Type=Application
Hidden=true
EOF
systemctl --user mask evolution-alarm-notify.service >/dev/null 2>&1 || true
""", """# Calendar reminders on OpenMandriva come from evolution-data-server's own
# evolution-alarm-notify (its EDS has no GObject typelibs, so the Fedora
# calendar-reminder-daemon.py can't run). calendar-reminder-daemon-launch.sh
# switches it to tray-only mode (no popup window - reminders become dunst
# notifications) and starts it at every niri login. Undo any earlier mask
# from a previous run of this script.
rm -f "$CONF/autostart/org.gnome.Evolution-alarm-notify.desktop"
systemctl --user unmask evolution-alarm-notify.service >/dev/null 2>&1 || true
gsettings set org.gnome.evolution-data-server.calendar notify-with-tray true 2>/dev/null || true
""")

    # ---- 9f3 keybind-app prereqs: Greenshot .NET acquisition --------------
    # Fedora gets .NET 10 from the dnf package; OpenMandriva has no such package,
    # so pull Microsoft's dotnet-install.sh into /usr/share/dotnet (same root as
    # post-install-openmandriva's install_dotnet) and expose it on PATH. The rest
    # of the Greenshot block (clone + packaging/install.sh) is distro-neutral.
    sub(r'''  # --- .NET 10 SDK (Fedora: dnf package) ---
  if ! dotnet --list-sdks 2>/dev/null | grep -q '^10\.'; then
    sudo dnf install -y dotnet-sdk-10.0 >/dev/null 2>&1 || true
  fi
  # --- end .NET 10 SDK ---''',
        r'''  # --- .NET 10 SDK (OpenMandriva: Microsoft dotnet-install.sh into /usr/share/dotnet) ---
  if ! dotnet --list-sdks 2>/dev/null | grep -q '^10\.'; then
    sudo dnf install -y --setopt=strict=0 lib64icuuc lib64icui18n lib64gssapi_krb5_2 lib64ssl3 lib64z1 >/dev/null 2>&1 || true
    __om_dnet="$(mktemp -d)"
    if curl -fsSL --retry 3 -o "$__om_dnet/dotnet-install.sh" https://dot.net/v1/dotnet-install.sh 2>/dev/null \
        && sudo bash "$__om_dnet/dotnet-install.sh" --channel 10.0 --install-dir /usr/share/dotnet >/dev/null 2>&1; then
      sudo ln -sf /usr/share/dotnet/dotnet /usr/local/bin/dotnet 2>/dev/null || true
      printf 'export DOTNET_ROOT=/usr/share/dotnet\nexport PATH="$PATH:/usr/share/dotnet"\n' | sudo tee /etc/profile.d/dotnet.sh >/dev/null 2>&1 || true
      export DOTNET_ROOT=/usr/share/dotnet
    fi
    rm -rf "$__om_dnet"
  fi
  # --- end .NET 10 SDK ---''',
        why="greenshot .NET acquisition")

    # ---- 9f3 keybind-app prereqs: Claude Desktop repo install -------------
    # The unofficial .repo ships gpgcheck/repo_gpgcheck=1; the signing key isn't
    # importable in this unattended context on OM, so relax it and tolerate
    # Fedora-named Requires with strict=0 (same idiom as the rest of the OM port).
    sub(r'''  # --- claude-desktop install (Fedora) ---
  sudo dnf makecache >/dev/null 2>&1 || true
  sudo dnf install -y claude-desktop-unofficial >/dev/null 2>&1 || true
  # --- end claude-desktop install ---''',
        r'''  # --- claude-desktop install (OpenMandriva) ---
  # Deliberate trade-off: the .repo ships gpgcheck/repo_gpgcheck=1, but OM's rpm
  # (legacy OpenPGP parser, not Sequoia) can't parse this vendor's key -
  # `rpm --import` fails and the repo becomes unreadable, which breaks every
  # later dnf command. So it relies on HTTPS-only trust, exactly like
  # post-install-openmandriva.sh's OM_UNVERIFIABLE_REPOS; skip_if_unavailable
  # keeps a repo outage from failing dnf.
  sudo sed -i 's/^gpgcheck=1/gpgcheck=0/; s/^repo_gpgcheck=1/repo_gpgcheck=0/' \
    /etc/yum.repos.d/claude-desktop-unofficial.repo 2>/dev/null || true
  grep -q '^skip_if_unavailable' /etc/yum.repos.d/claude-desktop-unofficial.repo 2>/dev/null \
    || echo 'skip_if_unavailable=1' | sudo tee -a /etc/yum.repos.d/claude-desktop-unofficial.repo >/dev/null 2>&1 || true
  sudo dnf makecache >/dev/null 2>&1 || true
  sudo dnf install -y --setopt=strict=0 claude-desktop-unofficial >/dev/null 2>&1 || true
  # --- end claude-desktop install ---''',
        why="claude-desktop repo install")

    if misses:
        print("WARN: %d stale anchors:" % len(misses))
        for m in misses:
            print("  -", m)
    DST.write_text(out, encoding="utf-8")
    print("wrote %s (%d lines)" % (DST, out.count("\n") + 1))
    return 1 if misses else 0


if __name__ == "__main__":
    sys.exit(main())
