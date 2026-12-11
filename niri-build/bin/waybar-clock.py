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
