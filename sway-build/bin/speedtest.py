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
