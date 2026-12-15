#!/usr/bin/env python3
"""Generate Zed editor themes matching this rice's desktop themes.

Same source and color roles as generate-vscode-themes.py (loaded by file
path, like generate-gtk/nvim-themes.py - a hyphenated filename can't be
imported directly): every theme's [colors] block in
~/.config/polybar/themes/<name>.ini becomes one Zed theme, and the syntax
colors follow the same role choices as the VS Code token colors (keywords
accent, strings green, functions blue, types yellow, ...).

All themes go into ONE theme-family file, ~/.config/zed/themes/rice-themes.json
(Zed's v0.2.0 theme schema), each named "Rice <Title Case Name>" - the same
title-casing generate-vscode-themes.py uses. app-theme-sync.sh then points
Zed's "theme" setting at the active one on every desktop theme switch, and
Zed applies settings.json changes live.

Usage:
    python3 generate-zed-themes.py
(normally run for every installed theme by sway-build/rice-gen-driver.py).
Idempotent - always rewrites its own output file.
"""
import importlib.util
import json
import os

_here = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location(
    "generate_vscode_themes", os.path.join(_here, "generate-vscode-themes.py")
)
_vscode_gen = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_vscode_gen)

THEMES = _vscode_gen.THEMES
LIGHT_THEMES = _vscode_gen.LIGHT_THEMES
POLYBAR_THEMES_DIR = _vscode_gen.POLYBAR_THEMES_DIR
parse_theme_colors = _vscode_gen.parse_theme_colors
resolve = _vscode_gen.resolve
title_case = _vscode_gen.title_case

ZED_THEMES_DIR = os.path.expanduser("~/.config/zed/themes")
OUT_PATH = os.path.join(ZED_THEMES_DIR, "rice-themes.json")
FAMILY = "Rice"


def theme_label(name):
    return f"{FAMILY} {title_case(name)}"


def mix(a, b, t):
    """Blend hex color a toward b by t (0..1)."""
    a, b = a.lstrip("#"), b.lstrip("#")
    ca = [int(a[i:i + 2], 16) for i in (0, 2, 4)]
    cb = [int(b[i:i + 2], 16) for i in (0, 2, 4)]
    return "#" + "".join("%02x" % round(x + (y - x) * t) for x, y in zip(ca, cb))


def alpha(hex_color, a):
    return hex_color[:7] + a


def build_style(c, light):
    base, mantle = c["base"], c["mantle"]
    s0 = c.get("surface0", mantle)
    s1 = c.get("surface1", s0)
    s2 = c.get("surface2", s1)
    text, sub = c["text"], c["subtext"]
    accent = resolve(c, "accent")
    red, green, yellow = resolve(c, "red"), resolve(c, "green"), resolve(c, "yellow")
    blue, cyan = resolve(c, "blue"), resolve(c, "cyan")
    orange, pink = resolve(c, "orange"), resolve(c, "pink")

    def status(name, color):
        return {name: color,
                f"{name}.background": alpha(color, "26"),
                f"{name}.border": alpha(color, "66")}

    style = {
        "background": mantle,
        "border": s0,
        "border.variant": mix(mantle, s0, 0.5),
        "border.focused": accent,
        "border.selected": accent,
        "border.transparent": "#00000000",
        "border.disabled": s0,
        "elevated_surface.background": mantle,
        "surface.background": mantle,
        "element.background": s0,
        "element.hover": s1,
        "element.active": s2,
        "element.selected": s1,
        "element.disabled": s0,
        "drop_target.background": alpha(accent, "33"),
        "ghost_element.background": "#00000000",
        "ghost_element.hover": alpha(s1, "99"),
        "ghost_element.active": s1,
        "ghost_element.selected": s1,
        "ghost_element.disabled": "#00000000",
        "text": text,
        "text.muted": sub,
        "text.placeholder": s2,
        "text.disabled": s2,
        "text.accent": accent,
        "icon": text,
        "icon.muted": sub,
        "icon.disabled": s2,
        "icon.placeholder": s2,
        "icon.accent": accent,
        "status_bar.background": mantle,
        "title_bar.background": mantle,
        "title_bar.inactive_background": mantle,
        "toolbar.background": base,
        "tab_bar.background": mantle,
        "tab.inactive_background": mantle,
        "tab.active_background": base,
        "search.match_background": alpha(accent, "40"),
        "panel.background": mantle,
        "panel.focused_border": accent,
        "pane.focused_border": accent,
        "pane_group.border": s0,
        "scrollbar.thumb.background": alpha(s2, "80"),
        "scrollbar.thumb.hover_background": s2,
        "scrollbar.thumb.border": "#00000000",
        "scrollbar.track.background": "#00000000",
        "scrollbar.track.border": "#00000000",
        "editor.foreground": text,
        "editor.background": base,
        "editor.gutter.background": base,
        "editor.subheader.background": mantle,
        "editor.active_line.background": alpha(s0, "80"),
        "editor.highlighted_line.background": alpha(s0, "80"),
        "editor.line_number": s2,
        "editor.active_line_number": accent,
        "editor.invisible": s1,
        "editor.wrap_guide": alpha(s1, "80"),
        "editor.active_wrap_guide": s1,
        "editor.indent_guide": alpha(s1, "80"),
        "editor.indent_guide_active": s2,
        "editor.document_highlight.read_background": alpha(accent, "1f"),
        "editor.document_highlight.write_background": alpha(accent, "33"),
        "link_text.hover": accent,
        "terminal.background": base,
        "terminal.foreground": text,
        "terminal.bright_foreground": text,
        "terminal.dim_foreground": sub,
        "terminal.ansi.black": s1 if not light else sub,
        "terminal.ansi.red": red,
        "terminal.ansi.green": green,
        "terminal.ansi.yellow": yellow,
        "terminal.ansi.blue": blue,
        "terminal.ansi.magenta": pink,
        "terminal.ansi.cyan": cyan,
        "terminal.ansi.white": sub if not light else s1,
        "terminal.ansi.bright_black": s2,
        "terminal.ansi.bright_red": red,
        "terminal.ansi.bright_green": green,
        "terminal.ansi.bright_yellow": yellow,
        "terminal.ansi.bright_blue": blue,
        "terminal.ansi.bright_magenta": pink,
        "terminal.ansi.bright_cyan": cyan,
        "terminal.ansi.bright_white": text,
        "players": [
            {"cursor": accent, "background": accent, "selection": alpha(accent, "40")},
            {"cursor": blue, "background": blue, "selection": alpha(blue, "40")},
            {"cursor": green, "background": green, "selection": alpha(green, "40")},
            {"cursor": orange, "background": orange, "selection": alpha(orange, "40")},
            {"cursor": pink, "background": pink, "selection": alpha(pink, "40")},
            {"cursor": cyan, "background": cyan, "selection": alpha(cyan, "40")},
        ],
    }
    style.update(status("error", red))
    style.update(status("warning", yellow))
    style.update(status("success", green))
    style.update(status("info", blue))
    style.update(status("hint", cyan))
    style.update(status("created", green))
    style.update(status("modified", yellow))
    style.update(status("deleted", red))
    style.update(status("renamed", blue))
    style.update(status("conflict", orange))
    style.update(status("predictive", s2))
    style.update(status("unreachable", sub))
    style.update(status("hidden", s2))
    style.update(status("ignored", s2))

    def syn(color, font_style=None, weight=None):
        d = {"color": color}
        if font_style:
            d["font_style"] = font_style
        if weight:
            d["font_weight"] = weight
        return d

    # Same role choices as generate-vscode-themes.py's build_token_colors().
    style["syntax"] = {
        "comment": syn(sub, "italic"),
        "comment.doc": syn(sub, "italic"),
        "string": syn(green),
        "string.escape": syn(orange),
        "string.regex": syn(cyan),
        "string.special": syn(cyan),
        "string.special.symbol": syn(orange),
        "number": syn(orange),
        "boolean": syn(orange),
        "constant": syn(orange),
        "keyword": syn(accent),
        "function": syn(blue),
        "constructor": syn(yellow),
        "type": syn(yellow),
        "enum": syn(yellow),
        "variant": syn(orange),
        "variable": syn(text),
        "variable.special": syn(orange, "italic"),
        "property": syn(cyan),
        "attribute": syn(yellow),
        "tag": syn(accent),
        "label": syn(blue),
        "operator": syn(sub),
        "punctuation": syn(sub),
        "punctuation.bracket": syn(sub),
        "punctuation.delimiter": syn(sub),
        "punctuation.list_marker": syn(accent),
        "punctuation.special": syn(pink),
        "preproc": syn(pink),
        "embedded": syn(text),
        "title": syn(accent, None, 700),
        "emphasis": syn(text, "italic"),
        "emphasis.strong": syn(text, None, 700),
        "link_text": syn(blue, "italic"),
        "link_uri": syn(blue),
        "text.literal": syn(green),
        "hint": syn(s2, "italic"),
        "predictive": syn(s2, "italic"),
    }
    return style


def build_theme(name):
    c = parse_theme_colors(os.path.join(POLYBAR_THEMES_DIR, f"{name}.ini"))
    light = name in LIGHT_THEMES
    return {
        "name": theme_label(name),
        "appearance": "light" if light else "dark",
        "style": build_style(c, light),
    }


def main():
    themes = []
    for name in THEMES:
        ini = os.path.join(POLYBAR_THEMES_DIR, f"{name}.ini")
        if not os.path.isfile(ini):
            print(f"  skip {name}: no {ini}")
            continue
        themes.append(build_theme(name))
    if not themes:
        print("generate-zed-themes: no themes found, nothing written")
        return
    family = {
        "$schema": "https://zed.dev/schema/themes/v0.2.0.json",
        "name": FAMILY,
        "author": "linux-postinstall (generated from the desktop themes)",
        "themes": themes,
    }
    os.makedirs(ZED_THEMES_DIR, exist_ok=True)
    tmp = OUT_PATH + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(family, f, indent=2)
        f.write("\n")
    os.replace(tmp, OUT_PATH)
    print(f"generate-zed-themes: {len(themes)} themes -> {OUT_PATH}")


if __name__ == "__main__":
    main()
