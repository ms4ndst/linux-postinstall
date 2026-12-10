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
__wid="$(niri msg --json windows 2>/dev/null | jq -r '[.[] | select(.app_id=="WeatherFloat")][0].id // empty' 2>/dev/null)"
if [ -n "${__wid:-}" ]; then
  niri msg action focus-window --id "$__wid" >/dev/null 2>&1
  niri msg action close-window >/dev/null 2>&1
else
  kitty --class WeatherFloat -o background_opacity=1 -e "$0" --show >/dev/null 2>&1 &
  disown 2>/dev/null || true
fi
