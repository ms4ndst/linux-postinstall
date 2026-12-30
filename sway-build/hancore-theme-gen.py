#!/usr/bin/env python3
"""Adapt HANCORE-linux/waybar-themes to this rice's Sway/Fedora setup.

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
    "custom/gpu-usage",                     # gpu-usage-waybar not on Fedora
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
