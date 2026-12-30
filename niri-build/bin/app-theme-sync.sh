#!/usr/bin/env bash
# Brings the terminal apps that draw their OWN colors in line with the
# active desktop theme - kitty's colors alone don't reach them. Run by
# waybar-theme.sh after every theme switch (and once by the setup script),
# reading the theme's kitty palette and niri focus-ring color that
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
BORDERS_CURRENT="$HOME/.config/niri/themes/current.kdl"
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
accent="$(hex "$(awk '/active-color/{ gsub(/[",]/,"",$2); print $2; exit }' "$BORDERS_CURRENT" 2>/dev/null)" "$(hex "$(kc color5)" "$fg")")"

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

# cmux (terminal multiplexer, themed by its own cmux-theme tool): keep a "rice"
# theme in the desktop's colors. It is applied only while it is the active cmux
# theme, so picking any other one there turns the syncing off; `cmux-theme set
# rice` turns it back on.
if command -v cmux-theme >/dev/null 2>&1 && [ -d "$HOME/.config/cmux" ]; then
  # ask before rewriting the file: cmux-theme finds the name by content
  cmux_now="$(cmux-theme current 2>/dev/null)"
  mkdir -p "$HOME/.config/cmux/themes"
  python3 - "$KITTY_CURRENT" "$accent" "$theme_mode" "$HOME/.config/cmux/themes/rice.json" <<'CMUXEOF' || true
import json, os, re, sys
kitty, accent, mode, out = sys.argv[1:5]
k = dict(re.findall(r"^(\w+)\s+(#[0-9a-fA-F]{6})\s*$", open(kitty, encoding="utf-8").read(), re.M))
bg, fg = k["background"], k["foreground"]
def mix(a, b, t):
    return "#" + "".join("%02x" % round(int(a[i:i+2], 16) * (1 - t) + int(b[i:i+2], 16) * t)
                         for i in (1, 3, 5))
bar, hover, active = mix(bg, fg, .05), mix(bg, fg, .10), mix(bg, fg, .16)
line, dim, sub = mix(bg, fg, .30), mix(bg, fg, .50), mix(bg, fg, .72)
theme = {
    "chrome": mode, "border_style": "rounded",
    "border_active": accent, "border_inactive": line,
    "notification_info": k["color4"], "notification_warning": k["color3"],
    "notification_error": k["color1"],
    "sidebar_rail": accent, "sidebar_active_bg": hover, "sidebar_selected_bg": hover,
    "sidebar_fg": sub, "sidebar_selected_fg": fg, "sidebar_dim_fg": dim, "sidebar_border": line,
    "tab_rail": accent, "tab_bg": hover, "tab_active_bg": active, "tab_bar_bg": bar,
    "status_bg": bar, "status_fg": sub, "status_active_bg": hover, "status_active_fg": fg,
    "status_dim_fg": dim, "selection_background": mix(bg, accent, .30), "dim_inactive": True,
    "menu_bg": bar, "menu_fg": fg, "menu_border": line,
    "menu_selected_bg": active, "menu_selected_fg": fg,
    "prompt_bg": bg, "prompt_fg": sub, "prompt_border": line,
    "toast_bg": hover, "toast_fg": fg,
}
ghostty = {"background": bg, "foreground": fg, "cursor-color": accent,
           "selection-background": mix(bg, accent, .30), "selection-foreground": fg,
           "palette": {str(i): k["color%d" % i] for i in range(16)}}
with open(out + ".tmp", "w") as f:
    json.dump({"theme": theme, "ghostty": ghostty}, f, indent=2)
    f.write("\n")
os.replace(out + ".tmp", out)
CMUXEOF
  [ "$cmux_now" = rice ] && cmux-theme set rice >/dev/null 2>&1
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
  python3 - "$BORDERS_CURRENT" "$accent" <<'ACCENTEOF'
import colorsys, re, subprocess, sys
# argv[2] is the accent the shell above already resolved from current.kdl's
# active-color; re-parse the file (niri KDL, then sway syntax) only if missing.
accent = sys.argv[2] if len(sys.argv) > 2 and re.fullmatch(r"#[0-9a-fA-F]{6}", sys.argv[2]) else ""
if not accent:
    try:
        borders = open(sys.argv[1], encoding="utf-8").read()
    except (IndexError, OSError):
        borders = ""
    m = (re.search(r'active-color\s+"(#[0-9a-fA-F]{6})"', borders)
         or re.search(r"client\.focused\s+(#[0-9a-fA-F]{6})", borders))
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
