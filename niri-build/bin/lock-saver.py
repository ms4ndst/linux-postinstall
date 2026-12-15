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
