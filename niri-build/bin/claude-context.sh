#!/usr/bin/env bash
# Waybar custom/claude-context backend: how many context tokens the
# CURRENT Claude Code session still has left. Claude Code appends a
# usage record to its transcript jsonl with every response, so "the
# current session" = the transcript with the NEWEST usage record among
# the most recently modified ~/.claude/projects/<project>/<uuid>.jsonl
# (mtime alone is not enough: the session picker/resume preview
# touches old transcripts without appending records, which would oust
# the live session for a stale one). The widget polls it
# (waybar "interval" below) and re-reads only the tail of the file, so
# the number is fresh without rescanning anything.
#
# Output: "CC <6-cell fill bar of the LEFT fraction> <tokens-left>" in
# the v2.1-2 meters' style (10pt bar glyphs, gold filled / muted empty,
# rose-pine love red once under 10% is left, same colours as the DISK
# meter label). The widget also gets waybar class "halfday" (styled
# the same red by the theme's CSS) once >= 80% of the configured
# half-day cap is used - the "breaking point" warning. Tooltip: used/context window, model, project, idle time,
# PLUS the rolling-7-day account-wide usage ("week (7d)") with
# used/left when a cap is configured.
#
#   weekly cap:  the plan's real weekly limit lives server-side (shown
#                by Claude Code's own /usage) and is not written to
#                disk - so the cap here is a one-line override file:
#                echo 2040000000 > ~/.config/claude-context/weekly-limit
#                (tokens per week; leave it out to only see the
#                measured usage). The measured side sums every
#                transcript's usage (cache reads included, "fresh" =
#                input + cache writes + output) account-wide, and is
#                cached in ~/.cache/claude-context/weekly.json with a
#                1h TTL so the 10s poll doesn't rescan 350 MB.
#   week window: matches the plan's reset day when configured:
#                echo "wednesday 06:00" > ~/.config/claude-context/week-anchor
#                (any weekday prefix + HH:MM, local time). Without the
#                file the window is a rolling last-7-days instead.
#   half-day:   the half-day quota Claude Code shows in /usage also
#                lives server-side, so the tooltip's "half-day" line
#                is transcript-measured since the most recent reset
#                moment - 06:00 and 11:40 by default, override with
#                echo "06:00 11:40" > ~/.config/claude-context/halfday-anchors
#                and the cap with
#                echo <tokens> > ~/.config/claude-context/halfday-limit
#                (cached in ~/.cache/claude-context/halfday.json, 10min
#                TTL; transcript sums approximate Anthropic's own
#                accounting, so the % may drift a little from /usage).
#   plan (server): Claude Desktop polls the account-wide usage
#                percentages every 15 min into
#                ~/.config/Claude/plan-usage-history.json ("fh" =
#                five-hour window, "sd" = seven days) - the only
#                local source that includes web/desktop CHAT usage,
#                which never touches the CLI transcripts. Its "plan"
#                tooltip line shows those numbers with the sample
#                age, and the red halfday class prefers a fresh
#                (<45 min) server sample over the transcript
#                estimate. Needs the desktop app running to stay
#                fresh.
#
# The context window itself is not in the transcript either, so it is
# taken from a model map (claude-opus-* => 1M, claude-sonnet-*/haiku =>
# 200k - the 1M side verified live: sessions on this machine peak just
# under 970k) or, when models change, from a one-line override file:
#   ~/.config/claude-context/<model>   holding the new window size.
#
# `claude-context.sh --percent`: the text is only the share of the context
# window still left, e.g. "71%" (the Tokyo themes' pill); same tooltip and
# classes. The heredoc below can't see "$1", so it goes in by environment.
export CLAUDE_CONTEXT_PERCENT=0
[ "${1:-}" = "--percent" ] && CLAUDE_CONTEXT_PERCENT=1
exec python3 - <<'PYEOF'
import datetime
import glob
import json
import os
import time

CELLS = 6
GOLD, RED, MUTED = "#f2b35c", "#eb6f92", "#6e6a86"
TAILS = (262144, 2097152, 16777216)  # grow the tail read until a
# usage record is found: the newest Claude Code versions append bulky
# non-usage records after each response (api-request, last-prompt,
# ai-title, ... - a single prompt's worth can exceed 256 KiB), so a
# fixed tail often lands past the last usage record and the meter
# would go blank mid-conversation.
WEEK_TTL = 3600
HALFDAY_TTL = 600
CONF_DIR = os.path.expanduser("~/.config/claude-context")
WEEK_CACHE = os.path.expanduser("~/.cache/claude-context/weekly.json")
HALFDAY_CACHE = os.path.expanduser("~/.cache/claude-context/halfday.json")
HALFDAY_ANCHORS = "06:00 11:40"
PLAN_CACHE = os.path.expanduser("~/.config/Claude/plan-usage-history.json")
PLAN_FRESH = 2700  # a server sample counts for the red class this long
_WEEKDAYS = ("monday", "tuesday", "wednesday", "thursday", "friday",
             "saturday", "sunday")


def window_for(model):
    try:
        with open(os.path.join(CONF_DIR, model)) as f:
            return int(f.read().strip())
    except (OSError, ValueError):
        pass
    if model.startswith("claude-opus"):
        return 1000000
    if model.startswith(("claude-sonnet", "claude-haiku")):
        return 200000
    return 200000


def cap_from(name):
    """Optional token cap from ~/.config/claude-context/<name>."""
    try:
        with open(os.path.join(CONF_DIR, name)) as f:
            cap = int(f.read().strip())
            return cap if cap > 0 else None
    except (OSError, ValueError):
        return None


def week_window():
    """(label, local cutoff datetime) for the weekly usage window. With
    ~/.config/claude-context/week-anchor ("<weekday> HH:MM", local time,
    e.g. "wednesday 06:00") the window starts at the most recent
    occurrence of that moment - matching a plan that resets weekly on
    a fixed day. Without the file: a rolling last-7-days window."""
    try:
        with open(os.path.join(CONF_DIR, "week-anchor")) as f:
            spec = f.read().strip().lower()
    except OSError:
        spec = ""
    parts = spec.split()
    if len(parts) == 2:
        for i, name in enumerate(_WEEKDAYS):
            if name.startswith(parts[0][:3]):
                hhmm = parts[1].split(":")
                try:
                    hour, minute = int(hhmm[0]), int(hhmm[1])
                except (ValueError, IndexError):
                    break
                now = datetime.datetime.now()
                start = (now - datetime.timedelta(
                    days=(now.weekday() - i) % 7)).replace(
                    hour=hour, minute=minute, second=0, microsecond=0)
                if start > now:
                    start -= datetime.timedelta(days=7)
                return "week (%s %02d:%02d)" % (parts[0][:3], hour, minute), start
    return "week (7d)", datetime.datetime.now() - datetime.timedelta(days=7)


def halfday_window():
    """(label, local start datetime) for the half-day quota window.
    ~/.config/claude-context/halfday-anchors holds the reset moments
    ("HH:MM HH:MM ...", local time; default "06:00 11:40"). The window
    starts at the most recent moment that has already passed today -
    or at the latest moment yesterday when now is before all of them
    (e.g. 03:00 before a 06:00 reset)."""
    try:
        with open(os.path.join(CONF_DIR, "halfday-anchors")) as f:
            spec = f.read().strip()
    except OSError:
        spec = HALFDAY_ANCHORS
    moments = []
    for part in spec.split():
        hhmm = part.split(":")
        try:
            moments.append((int(hhmm[0]), int(hhmm[1])))
        except (ValueError, IndexError):
            continue
    now = datetime.datetime.now()
    today = []
    for hour, minute in moments:
        try:
            today.append(now.replace(hour=hour, minute=minute,
                                     second=0, microsecond=0))
        except ValueError:
            continue
    if not today:
        return "", None
    past = [m for m in today if m <= now]
    start = max(past) if past else max(today) - datetime.timedelta(days=1)
    return "half-day (since %02d:%02d)" % (start.hour, start.minute), start


def scan_week(cutoff_utc):
    """Token totals since the window's cutoff, account-wide."""
    cutoff_epoch = datetime.datetime.strptime(
        cutoff_utc, "%Y-%m-%dT%H:%M:%S").replace(
            tzinfo=datetime.timezone.utc).timestamp()
    total = fresh = 0
    for path in glob.glob(os.path.expanduser("~/.claude/projects/*/*.jsonl")):
        try:
            if os.path.getmtime(path) < cutoff_epoch:
                continue  # untouched since the cutoff - nothing inside counts
            with open(path) as f:
                for line in f:
                    if '"usage"' not in line or '"timestamp"' not in line:
                        continue
                    try:
                        d = json.loads(line)
                    except ValueError:
                        continue
                    u = (d.get("message") or {}).get("usage")
                    if not u or (d.get("timestamp") or "")[:19] < cutoff_utc:
                        continue
                    # sidechain lines are subagent exchanges - weekly
                    # usage counts them too, so they stay in.
                    read = u.get("cache_read_input_tokens", 0)
                    made = (u.get("input_tokens", 0)
                            + u.get("cache_creation_input_tokens", 0)
                            + u.get("output_tokens", 0))
                    total += read + made
                    fresh += made
        except OSError:
            continue
    return total, fresh


def window_totals(label, cutoff_local, cache_path, ttl):
    """(label, total, fresh) for a usage window, cached per cutoff."""
    cutoff_utc = cutoff_local.astimezone(
        datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S")
    try:
        with open(cache_path) as f:
            cached = json.load(f)
        if (cached.get("cutoff") == cutoff_utc
                and time.time() - cached.get("computed", 0) < ttl):
            return label, cached["total"], cached["fresh"]
    except (OSError, ValueError, KeyError, TypeError):
        pass
    total, fresh = scan_week(cutoff_utc)
    try:
        os.makedirs(os.path.dirname(cache_path), exist_ok=True)
        tmp = cache_path + ".tmp." + str(os.getpid())
        with open(tmp, "w") as f:
            json.dump({"cutoff": cutoff_utc, "computed": time.time(),
                       "total": total, "fresh": fresh}, f)
        os.replace(tmp, cache_path)
    except OSError:
        pass
    return label, total, fresh


def plan_usage():
    """(fh_pct, sd_pct, sample age secs) from Claude Desktop's
    plan-usage-history.json: the desktop app polls the server every
    15 min and stores the account-wide usage percentages - the only
    local source that includes web/desktop chat usage."""
    try:
        with open(PLAN_CACHE) as f:
            samples = json.load(f).get("samples") or []
        if not samples:
            return None
        s = samples[-1]
        u = s.get("u") or {}
        if u.get("fh") is None or u.get("sd") is None:
            return None
        return (int(u["fh"]), int(u["sd"]),
                max(0, time.time() - s["t"] / 1000.0))
    except (OSError, ValueError, KeyError, TypeError):
        return None


def fmt(n):
    if n >= 1000000000:
        return "%.1fB" % (n / 1000000000.0)
    if n >= 1000000:
        return "%.1fM" % (n / 1000000.0)
    if n >= 1000:
        return "%dk" % int(round(n / 1000.0))
    return str(n)


def age(secs):
    if secs < 60:
        return "%ds" % secs
    if secs < 3600:
        return "%dm" % (secs // 60)
    return "%dh" % (secs // 3600)


PERCENT = os.environ.get("CLAUDE_CONTEXT_PERCENT") == "1"


def emit(text, tooltip, css_class=""):
    if PERCENT and text.startswith("CC "):
        text = "-"          # no session / no response yet
    print(json.dumps({"text": text, "tooltip": tooltip, "class": css_class}))


def bar(filled, colour):
    return ("<span size='10pt' color='%s'>%s%s</span>"
            % (colour, "█" * filled, "░" * (CELLS - filled)))


def last_usage(path):
    """(model, used, record timestamp) of the newest non-sidechain
    usage record in the file's tail."""
    size = os.path.getsize(path)
    for tail in TAILS:
        with open(path, "rb") as f:
            f.seek(max(0, size - tail))
            chunk = f.read().decode("utf-8", errors="replace")
        lines = chunk.split("\n")
        if size > tail and lines:
            lines = lines[1:]  # drop the leading partial line
        for line in reversed(lines):
            if '"usage"' not in line:
                continue
            try:
                d = json.loads(line)
            except ValueError:
                continue
            # sidechain records are subagent exchanges: they never sat
            # in the main session's window, so skip them.
            if d.get("isSidechain"):
                continue
            msg = d.get("message") or {}
            usage = msg.get("usage")
            if not usage:
                continue
            used = (usage.get("input_tokens", 0)
                    + usage.get("cache_creation_input_tokens", 0)
                    + usage.get("cache_read_input_tokens", 0)
                    + usage.get("output_tokens", 0))
            return msg.get("model", ""), used, (d.get("timestamp") or "")
        if size <= tail:
            break  # whole file read - no point growing the window
    return "", 0, ""


sessions = sorted(glob.glob(os.path.expanduser("~/.claude/projects/*/*.jsonl")),
                 key=lambda p: os.path.getmtime(p), reverse=True)
if not sessions:
    emit("CC " + bar(0, MUTED) + " -",
         "Claude Code: no sessions found on this machine")
    raise SystemExit
# Newest usage record wins among the most recently modified files:
# a merely-touched old transcript must not displace the live session.
model, used, rec_ts, path = "", 0, "", None
for cand in sessions[:8]:
    m, u, ts = last_usage(cand)
    if m and ts > rec_ts:
        model, used, rec_ts, path = m, u, ts, cand
if not model:
    emit("CC " + bar(0, MUTED) + " -",
         "Claude Code: session found but no response yet")
    raise SystemExit

window = window_for(model)
left = max(0, window - used)
ratio = left / float(window)
project = os.path.basename(os.path.dirname(path)).lstrip("-")
# Idle time from the usage record itself: a picker-touch would make
# the file look minutes fresh while the record is weeks old.
try:
    mt = datetime.datetime.fromisoformat(
        rec_ts.replace("Z", "+00:00")).timestamp()
except ValueError:
    mt = os.path.getmtime(path)

wlabel, wtotal, wfresh = window_totals(*(week_window() + (WEEK_CACHE,
                                                          WEEK_TTL)))
cap = cap_from("weekly-limit")
if cap:
    wleft = max(0, cap - wtotal)
    week = ("%s: %s of %s cap - %s left (%.0f%% used)"
            % (wlabel, fmt(wtotal), fmt(cap), fmt(wleft), 100.0 * wtotal / cap))
else:
    week = ("%s: %s tokens - %s fresh (no cap set; "
            "~/.config/claude-context/weekly-limit)"
            % (wlabel, fmt(wtotal), fmt(wfresh)))

hdlabel, hdstart = halfday_window()
hdtotal, hdcap, halfday = 0, None, ""
if hdlabel:
    _, hdtotal, hdfresh = window_totals(hdlabel, hdstart, HALFDAY_CACHE,
                                        HALFDAY_TTL)
    hdcap = cap_from("halfday-limit")
    if hdcap:
        hdleft = max(0, hdcap - hdtotal)
        halfday = ("%s: %s of %s cap - %s left (%.0f%% used)"
                   % (hdlabel, fmt(hdtotal), fmt(hdcap), fmt(hdleft),
                      100.0 * hdtotal / hdcap))
    else:
        halfday = ("%s: %s tokens - %s fresh (no cap set; "
                   "~/.config/claude-context/halfday-limit)"
                   % (hdlabel, fmt(hdtotal), fmt(hdfresh)))

plan = plan_usage()
if plan:
    plan_line = ("plan (server, incl. chat): 5h window %d%% - 7d %d%%"
                 " (sampled %s ago)" % (plan[0], plan[1], age(plan[2])))
else:
    plan_line = ""

classes = []
if ratio <= 0.10:
    classes.append("critical")
if plan and plan[2] < PLAN_FRESH:
    # fresh server sample: the authoritative half-day breaking point
    if plan[0] >= 80:
        classes.append("halfday")
elif hdcap and hdtotal >= 0.8 * hdcap:
    classes.append("halfday")

emit("%d%%" % round(ratio * 100) if PERCENT else
     "CC %s %s" % (bar(round(ratio * CELLS), RED if ratio <= 0.10 else GOLD),
                   fmt(left)),
     "\n".join(filter(None, [
         "Claude Code context",
         "%s used of %s - %s left" % (fmt(used), fmt(window), fmt(left)),
         "model: %s" % model,
         "%s - idle %s" % (project, age(max(0, time.time() - mt))),
         halfday, plan_line, week])),
     " ".join(classes))
PYEOF
