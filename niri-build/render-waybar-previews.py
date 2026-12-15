#!/usr/bin/env python3
"""Render a preview image of every waybar theme for the Desktop Theme picker.

Maintainer tool, not run by the installers: the installers download the
finished images (waybar-previews/*.png, packed as waybar-previews.tar).

Each bar is drawn by a real waybar in a private headless sway (its own
XDG_RUNTIME_DIR and a throwaway HOME), so the live desktop is never touched.
Everything a bar shows comes from demo data, never from this machine:
  - the custom modules' scripts are replaced by stubs with fixed output
    (weather, updates, power profile, caffeine, DND, Claude usage),
  - the network module's text is rewritten to a made-up Wi-Fi name, and
  - each waybar gets its own empty session D-Bus (dbus-run-session), so no
    media player, tray icon or window title from this machine can appear.
niri modules are swapped for their sway twins (same CSS ids), since niri has
no headless mode.

Usage:
  python3 -I niri-build/render-waybar-previews.py [--themes DIR] [--out DIR] [NAME...]
    --themes  generated themes (default ~/.config/waybar/themes)
    --out     output dir (default <repo>/waybar-previews)
Then pack them:  tar -C waybar-previews -cf waybar-previews.tar .
Needs sway, waybar, grim and python3-pillow.
"""
import argparse, glob, json, os, re, shutil, signal, subprocess, sys, tempfile, time

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BG = (58, 58, 76)          # solid "wallpaper" behind the bar
WIDTH, HEIGHT = 1600, 600  # headless output; the bar is cropped out of it
DEMO_SSID = "Example Wi-Fi"

STUBS = {
    # name in ~/.local/bin (or on PATH) -> fixed output
    "hancore-update-check": "printf '\\U000f00aa %s\\n' 3",
    "caffeine-state.sh": """printf '{"text":"\\U000f06e9","class":"deactivated","tooltip":"Caffeine: OFF"}\\n'""",
    "dnd-indicator.sh": """printf '{"text":"\\uf0f3","class":"","tooltip":"Notifications: on"}\\n'""",
    "power-profile.sh": """printf '{"text":"\\uf24e","alt":"balanced","class":"balanced","tooltip":"Power profile: balanced"}\\n'""",
    "claude-context.sh": """if [ "${1:-}" = --percent ]; then printf '{"text":"42%% · 35%%","class":"","tooltip":"Claude usage (demo)"}\\n'; else printf "{\\"text\\":\\"CC <span size='10pt' color='#f2b35c'>███░░░</span> 42%% · 35%%\\",\\"class\\":\\"\\",\\"tooltip\\":\\"Claude usage (demo)\\"}\\n"; fi""",
    "hayabune-waybar": """case " $* " in *" --plain "*) printf '{"text":"3 · 9m","class":["unread","soon"],"tooltip":"Hayabune (demo)"}\\n';; *" --vertical "*) printf '{"text":"\\uf0e0\\\\n3\\\\n9m","class":["unread","soon"],"tooltip":"Hayabune (demo)"}\\n';; *) printf '{"text":"\\uf0e0 3  \\uf073 9m Standup","class":["unread","soon"],"tooltip":"Hayabune (demo)"}\\n';; esac""",
    "wttrbar": """printf '{"text":"\\U000f0599 18°","alt":"Sunny","tooltip":"Sunny: 18°C"}\\n'""",
    # Anything reaching for the network, the session bus or niri gets nothing.
    "playerctl": "exit 1",
    "busctl": "exit 1",
    "niri": "exit 1",
    "curl": "exit 1",
}


def strip_jsonc(s):
    """Drop // and /* */ comments and trailing commas outside strings."""
    out, i, n, in_str = [], 0, len(s), False
    while i < n:
        c = s[i]
        if in_str:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(s[i + 1]); i += 2; continue
            if c == '"':
                in_str = False
            i += 1
        elif c == '"':
            in_str = True; out.append(c); i += 1
        elif s.startswith("//", i):
            while i < n and s[i] != "\n":
                i += 1
        elif s.startswith("/*", i):
            j = s.find("*/", i + 2)
            i = n if j < 0 else j + 2
        else:
            out.append(c); i += 1
    return re.sub(r",(\s*[}\]])", r"\1", "".join(out))


def rename_niri(v):
    if isinstance(v, str):
        return re.sub(r"^niri/", "sway/", v)
    if isinstance(v, list):
        return [rename_niri(x) for x in v]
    return v


def demo_text(v):
    """Replace placeholders that would show this machine's network."""
    if isinstance(v, str):
        v = re.sub(r"\{essid\}", DEMO_SSID, v)
        v = re.sub(r"\{ifname\}", "wlan0", v)
        v = re.sub(r"\{ipaddr\}", "192.0.2.10", v)
        v = re.sub(r"\{gwaddr\}", "192.0.2.1", v)
        return v
    if isinstance(v, list):
        return [demo_text(x) for x in v]
    if isinstance(v, dict):
        return {k: demo_text(x) for k, x in v.items()}
    return v


def preview_config(cfg):
    bars = cfg if isinstance(cfg, list) else [cfg]
    out = []
    for bar in bars:
        nb = {}
        for k, v in bar.items():
            if k == "output":          # pinned to a real monitor name
                continue
            k2 = rename_niri(k)
            if k.startswith("modules-") or (isinstance(v, dict) and "modules" in v):
                v = rename_niri(v) if not isinstance(v, dict) else {**v, "modules": rename_niri(v["modules"])}
            if k2.startswith("network") and isinstance(v, dict):
                v = demo_text(v)
                # Same text whatever this machine's link state is.
                wifi = v.get("format-wifi") or v.get("format") or ""
                for f in ("format", "format-wifi", "format-ethernet", "format-linked",
                          "format-disconnected", "format-disabled"):
                    v[f] = wifi
                v["tooltip"] = False
            if k2 == "sway/workspaces" and isinstance(v, dict):
                v = dict(v)
                v.pop("all-outputs", None)
                v["persistent-workspaces"] = {str(i): [] for i in range(1, 6)}
            if isinstance(v, dict):
                v = {kk: vv for kk, vv in v.items() if not kk.startswith("on-")}
            nb[k2] = v
        out.append(nb)
    return out if isinstance(cfg, list) else out[0]


def make_home(home, theme_dir, name):
    bin_dir = os.path.join(home, ".local/bin")
    stub_dir = os.path.join(home, "stub")
    os.makedirs(bin_dir); os.makedirs(stub_dir)
    for n, body in STUBS.items():
        for d in (bin_dir, stub_dir):
            p = os.path.join(d, n)
            with open(p, "w") as f:
                f.write("#!/bin/bash\n" + body + "\n")
            os.chmod(p, 0o755)
    # real (harmless) rice helpers the bars run: the custom/clock themes'
    # clock text comes from waybar-clock.py
    for n in ("waybar-clock.py",):
        shutil.copy(os.path.join(os.path.dirname(os.path.abspath(__file__)), "bin", n),
                    os.path.join(bin_dir, n))
    wb = os.path.join(home, ".config/waybar")
    os.makedirs(os.path.join(wb, "themes"))
    dst = os.path.join(wb, "themes", name)
    shutil.copytree(theme_dir, dst)
    for f in os.listdir(dst):                     # the picker copies these up
        if os.path.isfile(os.path.join(dst, f)):
            shutil.copy(os.path.join(dst, f), os.path.join(wb, f))
    with open(os.path.join(wb, "current-theme-name"), "w") as f:
        f.write(name + "\n")
    cfg = json.loads(strip_jsonc(open(os.path.join(dst, "config.jsonc"), encoding="utf-8").read()))
    with open(os.path.join(wb, "preview.json"), "w") as f:
        json.dump(preview_config(cfg), f, indent=1, ensure_ascii=False)
    return wb


def crop_bar(full, out_png):
    from PIL import Image, ImageChops
    im = Image.open(full).convert("RGB")
    diff = ImageChops.difference(im, Image.new("RGB", im.size, BG)).convert("L")
    box = diff.point(lambda v: 255 if v > 8 else 0).getbbox()
    if not box:
        return None
    x0, y0, x1, y1 = box
    w, h = x1 - x0, y1 - y0
    pad = 6
    if w >= h:   # horizontal bar: full width, its own height plus a little
        crop = (0, max(0, y0 - pad), im.width, min(im.height, y1 + pad))
    else:        # vertical (left/right) bar: keep it upright, the picker
        crop = (max(0, x0 - pad), 0, min(im.width, x1 + pad), im.height)  # shows it as a tall strip
    img = im.crop(crop)
    img.save(out_png, optimize=True)
    return img.size


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--themes", default=os.path.expanduser("~/.config/waybar/themes"))
    ap.add_argument("--out", default=os.path.join(REPO, "waybar-previews"))
    ap.add_argument("names", nargs="*")
    a = ap.parse_args()
    names = a.names or sorted(os.path.basename(d) for d in glob.glob(os.path.join(a.themes, "*"))
                              if os.path.isfile(os.path.join(d, "config.jsonc")))
    os.makedirs(a.out, exist_ok=True)
    work = tempfile.mkdtemp(prefix="waybar-previews-")
    rt = os.path.join(work, "rt"); os.mkdir(rt, 0o700)
    conf = os.path.join(work, "sway.conf")
    with open(conf, "w") as f:
        f.write("output HEADLESS-1 resolution %dx%d bg #%02x%02x%02x solid_color\n" % ((WIDTH, HEIGHT) + BG))
        f.write("default_border none\n")
    base_env = {"PATH": os.environ["PATH"], "XDG_RUNTIME_DIR": rt, "LANG": "C.UTF-8",
                "HOME": os.path.join(work, "swayhome")}
    os.mkdir(base_env["HOME"])
    sway = subprocess.Popen(["sway", "-c", conf], env=dict(base_env, WLR_BACKENDS="headless",
                            WLR_LIBINPUT_NO_DEVICES="1", WLR_RENDERER="pixman"),
                            stdout=subprocess.DEVNULL, stderr=open(os.path.join(work, "sway.log"), "w"))
    try:
        for _ in range(100):
            socks = glob.glob(os.path.join(rt, "sway-ipc.*.sock"))
            wls = glob.glob(os.path.join(rt, "wayland-?"))
            if socks and wls:
                break
            time.sleep(0.1)
        time.sleep(1)
        env = dict(base_env, WAYLAND_DISPLAY=os.path.basename(wls[0]), SWAYSOCK=socks[0],
                   XDG_SESSION_TYPE="wayland", XDG_CURRENT_DESKTOP="sway")
        ok = 0
        for name in names:
            home = os.path.join(work, "home-" + name)
            wb = make_home(home, os.path.join(a.themes, name), name)
            e = dict(env, HOME=home, PATH=os.path.join(home, "stub") + ":" + env["PATH"])
            # dbus-run-session: a fresh, empty session bus (waybar needs one;
            # this keeps it off the real session's media players and tray).
            wbar = subprocess.Popen(["dbus-run-session", "--", "waybar", "-c", os.path.join(wb, "preview.json"),
                                     "-s", os.path.join(wb, "style.css")], env=e, cwd=home,
                                    stdout=subprocess.DEVNULL, stderr=open(os.path.join(work, name + ".log"), "w"),
                                    start_new_session=True)
            time.sleep(3)
            full = os.path.join(work, name + "-full.png")
            subprocess.run(["grim", full], env=e, check=False)
            try:
                os.killpg(wbar.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            try:
                wbar.wait(3)
            except subprocess.TimeoutExpired:
                os.killpg(wbar.pid, signal.SIGKILL); wbar.wait()
            size = crop_bar(full, os.path.join(a.out, name + ".png")) if os.path.exists(full) else None
            print("%-10s %s" % (name, size or "NO BAR (see %s.log)" % os.path.join(work, name)), flush=True)
            ok += bool(size)
        print("%d/%d rendered into %s" % (ok, len(names), a.out))
    finally:
        sway.terminate()
        try:
            sway.wait(5)
        except subprocess.TimeoutExpired:
            sway.kill()
    if not os.environ.get("KEEP_WORK"):
        shutil.rmtree(work, ignore_errors=True)
    else:
        print("work dir kept:", work)


if __name__ == "__main__":
    main()
