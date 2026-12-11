#!/usr/bin/env python3
"""Desktop Theme picker with a preview of every bar (GTK 4).

Run by waybar-theme.sh in place of its plain rofi list. Each row shows the
theme's name and a picture of its waybar (rendered in advance with demo data,
see niri-build/render-waybar-previews.py; the installers put the pictures in
~/.local/share/waybar-theme-previews/). Prints the chosen theme name.

Keys: type to filter, Up/Down (or Tab) to move, Enter or double-click to
apply, Esc to cancel.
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
"""


ROW_WIDTH = 1220   # window 1280 minus row padding


class Picker(Gtk.ApplicationWindow):
    def __init__(self, app, args):
        super().__init__(application=app, title="Desktop Theme")
        self.args, self.result = args, None
        self.set_default_size(1280, 760)
        names = sorted(n for n in os.listdir(args.themes)
                       if os.path.isfile(os.path.join(args.themes, n, "config.jsonc")))

        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        self.search = Gtk.SearchEntry(placeholder_text="Desktop Theme - type to filter")
        self.search.connect("search-changed", lambda *_: self.refilter())
        self.search.connect("activate", lambda *_: self.choose_selected())
        box.append(self.search)

        self.list = Gtk.ListBox(selection_mode=Gtk.SelectionMode.BROWSE)
        self.list.set_filter_func(self.filter_row)
        self.list.connect("row-activated", lambda _l, row: self.choose(row.name))
        sw = Gtk.ScrolledWindow(vexpand=True, hscrollbar_policy=Gtk.PolicyType.NEVER)
        sw.set_child(self.list)
        box.append(sw)
        hint = Gtk.Label(label="Enter apply  ·  Esc cancel  ·  previews use demo data", xalign=0)
        hint.add_css_class("hint")
        box.append(hint)
        self.set_child(box)

        active_row = None
        for n in names:
            row = self.make_row(n)
            self.list.append(row)
            if n == args.active:
                active_row = row
        first = active_row or self.list.get_row_at_index(0)
        self.sw = sw
        if first:
            self.list.select_row(first)
            # Rows have no size until the window is laid out: retry until the
            # list has a height, then centre the current theme.
            self._tries = 0
            GLib.timeout_add(50, self.initial_scroll, first)

        keys = Gtk.EventControllerKey()
        keys.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)
        keys.connect("key-pressed", self.on_key)
        self.add_controller(keys)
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
        if k == "Escape":
            self.close(); return True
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
