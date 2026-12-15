#!/usr/bin/env bash
# Waybar custom/claude-context backend: how much of the Claude PLAN limits
# is used - the same two percentages as Settings > Usage: the 5-hour
# session window and the 7-day window, e.g. "58% · 86%".
#
# Source: Claude Desktop polls the server every ~15 min into
# ~/.config/Claude/plan-usage-history.json ("fh" = five-hour window, "sd" =
# seven days). It is the only local source with the real numbers (chat,
# Cowork and Claude Code together), and it only updates while the desktop
# app runs, so:
#   - a sample older than 45 min is marked with "~" ("~58% · ~86%");
#   - a window that must have reset since the sample shows "–" (5 h old for
#     the session window; past the weekly reset for the 7-day one, see
#     week-anchor below).
#
# Output: "CC <6-cell bar of the USED 5-hour window> 58% · 86%" in the
# v2.1-2 meters' style (10pt bar glyphs, gold filled / muted empty, red when
# a limit is close). With --percent: only "58% · 86%" (the Tokyo themes'
# pill). Classes, styled red by the theme's CSS, from a fresh sample only:
#   halfday   5-hour window >= 80% used
#   critical  either window >= 90% used
#
# Tooltip: both windows with the sample's age, then the context window of
# the current Claude Code session. "The current session" = the transcript
# with the NEWEST usage record among the most recently modified
# ~/.claude/projects/<project>/<uuid>.jsonl (mtime alone is not enough: the
# session picker touches old transcripts without appending records).
#
# Without any server sample (no Claude Desktop) the bar shows "-" and the
# tooltip falls back to token counts summed from this machine's Claude Code
# transcripts. Those are estimates: they miss chat and Cowork, and the caps
# are guesses. Optional one-line files in ~/.config/claude-context/:
#   week-anchor      "wednesday 06:00" - the weekly reset, local time (also
#                    used for the server sample; default: rolling 7 days)
#   halfday-anchors  "06:00 11:40"     - fallback half-day reset moments
#   weekly-limit, halfday-limit        - fallback token caps
#   <model>                            - context window size of that model,
#                    when the built-in map (opus 1M, others 200k) is wrong
#
# The heredoc below can't see "$1", so it goes in by environment.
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
PLAN_FRESH = 2700  # older server samples are marked "~" and never turn red
FIVE_HOURS = 5 * 3600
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
    """(fh_pct, sd_pct, sample age secs) from Claude Desktop's newest
    sample, or None. A percentage is None when its window must have
    reset since the sample was taken."""
    try:
        with open(PLAN_CACHE) as f:
            samples = json.load(f).get("samples") or []
        if not samples:
            return None
        s = samples[-1]
        u = s.get("u") or {}
        if u.get("fh") is None or u.get("sd") is None:
            return None
        taken = s["t"] / 1000.0
        fh, sd = int(u["fh"]), int(u["sd"])
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return None
    secs = max(0, time.time() - taken)
    if secs >= FIVE_HOURS:
        fh = None
    if taken < week_window()[1].timestamp():
        sd = None
    return fh, sd, secs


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


def emit(filled, colour, text, tooltip, css_class=""):
    if not PERCENT:
        text = "CC %s %s" % (bar(filled, colour), text)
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


def session_lines():
    """Tooltip lines about the current Claude Code session's context."""
    def mtime(p):
        try:
            return os.path.getmtime(p)
        except OSError:
            return 0
    # Newest usage record wins among the most recently modified files:
    # a merely-touched old transcript must not displace the live session.
    model, used, rec_ts, path = "", 0, "", None
    for cand in sorted(glob.glob(os.path.expanduser(
            "~/.claude/projects/*/*.jsonl")), key=mtime, reverse=True)[:8]:
        try:
            m, u, ts = last_usage(cand)
        except OSError:
            continue
        if m and ts > rec_ts:
            model, used, rec_ts, path = m, u, ts, cand
    if not model:
        return ["Claude Code: no session with a response yet"]
    window = window_for(model)
    left = max(0, window - used)
    project = os.path.basename(os.path.dirname(path)).lstrip("-")
    # Idle time from the usage record itself: a picker-touch would make
    # the file look minutes fresh while the record is weeks old.
    try:
        mt = datetime.datetime.fromisoformat(
            rec_ts.replace("Z", "+00:00")).timestamp()
    except ValueError:
        mt = mtime(path)
    return ["Claude Code context: %d%% left" % round(100.0 * left / window),
            "%s used of %s - %s left" % (fmt(used), fmt(window), fmt(left)),
            "model: %s" % model,
            "%s - idle %s" % (project, age(max(0, time.time() - mt)))]


def estimate_lines():
    """Fallback tooltip lines, summed from this machine's transcripts."""
    out = ["No plan usage found (Claude Desktop writes it).",
           "Estimates from this machine's Claude Code only:"]
    for (label, start), cache, ttl, cap_name in (
            (halfday_window(), HALFDAY_CACHE, HALFDAY_TTL, "halfday-limit"),
            (week_window(), WEEK_CACHE, WEEK_TTL, "weekly-limit")):
        if not label:
            continue
        _, total, fresh = window_totals(label, start, cache, ttl)
        cap = cap_from(cap_name)
        if cap:
            out.append("%s: %s of %s cap (%.0f%% used)"
                       % (label, fmt(total), fmt(cap), 100.0 * total / cap))
        else:
            out.append("%s: %s tokens - %s fresh"
                       % (label, fmt(total), fmt(fresh)))
    return out


def pct(value, mark=""):
    return "–" if value is None else "%s%d%%" % (mark, value)


plan = plan_usage()
if plan:
    fh, sd, secs = plan
    is_fresh = secs < PLAN_FRESH
    classes = []
    if is_fresh and max(fh or 0, sd or 0) >= 90:
        classes.append("critical")
    if is_fresh and (fh or 0) >= 80:
        classes.append("halfday")
    mark = "" if is_fresh else "~"
    usage = ["Claude plan usage (all apps)",
             "5-hour session: %s" % ("reset since the last update"
                                     if fh is None else "%d%% used" % fh),
             "7 days: %s" % ("reset since the last update"
                             if sd is None else "%d%% used" % sd),
             "updated %s ago%s" % (age(secs), "" if is_fresh else
                                   " - open Claude Desktop to refresh")]
    emit(min(CELLS, max(0, round((fh or 0) / 100.0 * CELLS))),
         RED if classes else GOLD,
         "%s · %s" % (pct(fh, mark), pct(sd, mark)),
         "\n".join(usage + [""] + session_lines()), " ".join(classes))
else:
    emit(0, MUTED, "-", "\n".join(estimate_lines() + [""] + session_lines()))
PYEOF
