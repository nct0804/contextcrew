#!/usr/bin/env python3
"""Draws the figures in docs/charts from benchmarks/data and the screenshots in docs.

    python3 benchmarks/scripts/charts.py

Needs rsvg-convert, which turns the text into outlines so it looks the same everywhere, and the
Inter and IBM Plex Mono fonts. Point FONTCONFIG_FILE at them if they are not installed.
"""
import base64
import csv
import os
import re
import subprocess
from html import escape
from pathlib import Path
from statistics import mean, median

ROOT = Path(__file__).resolve().parents[2]
DATA, DOCS = ROOT / "benchmarks/data", ROOT / "docs"
OUT = DOCS / "charts"
THEMES = {
    "light": dict(ink="#0f1412", soft="#5c6661", line="#d5dbd8", faint="#f3f6f4", track="#e3e8e5", page="#ffffff", miss="#c2410c", main="#1c7a54", other="#b3bcb7", claude="#a84721", codex="#145cc7"),
    "dark": dict(ink="#f0f4f2", soft="#99a39e", line="#333b38", faint="#171e1b", track="#29312e", page="#0b1210", miss="#fb923c", main="#57c492", other="#56605b", claude="#f29e75", codex="#85bdff"),
}
W = 1000
ROBOT = ["....XX....", "....XX....", ".XXXXXXXX.", ".X......X.", "XX.X..X.XX", "XX......XX", ".XXXXXXXX."]


def rows(name):
    with open(DATA / f"{name}.csv", newline="") as file:
        return list(csv.DictReader(file))


class Figure:
    def __init__(self, theme):
        self.theme, self.t, self.items, self.h = theme, THEMES[theme], [], 0

    def add(self, item):
        self.items.append(item)

    def text(self, x, y, value, size=15, color="ink", weight=400, anchor="start", mono=False, spacing=0):
        family = "IBM Plex Mono" if mono else "Inter"
        self.add(f'<text x="{x:.1f}" y="{y:.1f}" font-family="{family}" font-size="{size}" font-weight="{weight}" fill="{self.t[color]}" '
                 f'text-anchor="{anchor}" letter-spacing="{spacing}">{escape(str(value))}</text>')

    def mono(self, x, y, value, size=13, color="soft", weight=400, anchor="start"):
        self.text(x, y, value, size, color, weight, anchor, mono=True)

    # A claim in ink, and what it means in grey on the next line.
    def title(self, claim, rest):
        self.text(0, 34, claim, 32, weight=600, spacing=-0.9)
        self.text(0, 73, rest, 32, "soft", 600, spacing=-0.9)

    def rule(self, y, x=0, w=W):
        self.add(f'<path d="M{x} {y}h{w}" stroke="{self.t["line"]}"/>')

    def rect(self, x, y, w, h, color, radius=0):
        self.add(f'<rect x="{x:.1f}" y="{y:.1f}" width="{max(w, 2):.1f}" height="{h:.1f}" rx="{radius}" fill="{self.t[color]}"/>')

    # Square where it starts, rounded where the value ends.
    def bar(self, x, y, w, h, color, radius=4):
        w, r = max(w, 2), min(radius, w, h / 2)
        self.add(f'<path d="M{x:.1f} {y:.1f}h{w - r:.1f}q{r} 0 {r} {r}v{h - 2 * r:.1f}q0 {r} {-r} {r}h{r - w:.1f}z" fill="{self.t[color]}"/>')

    def robot(self, x, y, color, cell=4):
        for j, line in enumerate(ROBOT):
            for i, char in enumerate(line):
                if char == "X":
                    self.rect(x + i * cell, y + j * cell, cell + .2, cell + .2, color)

    def note(self, y, lead, lines):
        self.rule(y)
        self.mono(0, y + 26, lead, 12.5, "ink", 600)
        indent = len(lead) * 7.5 + 10
        for i, line in enumerate(lines):
            self.mono(indent, y + 26 + i * 19, line, 12.5)
        self.h = y + 26 + (len(lines) - 1) * 19 + 32

    # Entries: (label, note, value, shown, highlighted). One panel has one scale.
    def bars(self, x, y, w, heading, entries, left, room, step=56):
        self.mono(x, y, heading)
        self.rule(y + 12, x, w)
        top, span = max(e[2] for e in entries), w - left - room
        y += 24
        for label, note, value, shown, highlighted in entries:
            self.text(x, y + (16 if note else 21), label, 15, weight=600 if highlighted else 500)
            self.mono(x, y + 34, note, 12)
            self.bar(x + left, y + 9, span * value / top, 14, "main" if highlighted else "other")
            self.mono(x + left + max(span * value / top, 2) + 10, y + 21, shown, 14, "ink", 600)
            y += step
        return y

    def save(self, name, png=False):
        svg = (f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 {W} {self.h:.0f}" '
               f'width="{W}" height="{self.h:.0f}">{"".join(self.items)}</svg>')
        kind = ["-z", "2", "-f", "png"] if png else ["-f", "svg"]
        path = OUT / f"{name}-{self.theme}.{'png' if png else 'svg'}"
        drawn = subprocess.run(["rsvg-convert", *kind], input=svg.encode(), check=True, capture_output=True,
                               env={**os.environ, "PANGOCAIRO_BACKEND": "fc"}).stdout
        path.write_bytes(drawn if png else re.sub(rb"\d+\.\d{3,}", lambda m: b"%.2f" % float(m[0]), drawn))


perf = {r["operation"]: float(r["value"]) for r in rows("performance")}
sizes = {r["run"]: r for r in rows("codex-prompt-size-ab")}
turns = {r["run"]: r for r in rows("codex-first-turn-repeats")}
chains = rows("pingpong-chains")
base = {r["metric"]: int(r["value"]) for r in rows("token-baselines") if r["value"].isdigit()}
extra = {k: int(r["extra_input_vs_base"]) for k, r in sizes.items() if r["extra_input_vs_base"]}
before, after = int(turns["W4"]["input_tokens"]), int(turns["W1"]["input_tokens"])


def screenshot(f, name, x, width, height):
    shown = width / 410
    data = base64.b64encode((DOCS / f"{name}-{f.theme}.png").read_bytes()).decode()
    f.add(f'<clipPath id="c"><rect x="{x}" y="1" width="{width}" height="{height * shown:.1f}" rx="14"/></clipPath>'
          f'<image x="{x}" y="1" width="{width}" height="{height * shown:.1f}" xlink:href="data:image/png;base64,{data}" clip-path="url(#c)"/>'
          f'<rect x="{x}" y="1" width="{width}" height="{height * shown:.1f}" rx="14" fill="none" stroke="{f.t["line"]}" stroke-width="1.5"/>')
    f.h = height * shown + 3
    return shown


def callouts(f, scale, edge, notes, right=True):
    for y, head, lines in notes:
        y *= scale
        x = edge + 62 if right else 110
        f.add(f'<path d="M{edge + 8 if right else edge - 8} {y:.1f}h{44 if right else -44}" stroke="{f.t["main"]}" stroke-width="1.5"/>')
        f.rect(edge + 5 if right else edge - 11, y - 3, 6, 6, "main")
        f.text(x, y + 6, head, 19, weight=600, spacing=-0.3)
        for i, line in enumerate(lines):
            f.text(x, y + 30 + i * 21, line, 15, "soft")


def sessions(f):
    scale = screenshot(f, "sessions", 0, 500, 558)
    callouts(f, scale, 500, [
        (162, "See who is still working", ["Each running conversation names its agent,", "and so does its project."]),
        (227, "Move it with one click", ["Open in Codex, or Open in Claude. The other", "agent has the conversation. Keep typing."]),
        (365, "The original stays", ["It is never changed. Linked sessions show", "where a task started and where it went."]),
        (486, "One list for both agents", ["Every local conversation, grouped by project,", "with search."])])
    f.save("sessions", png=True)


def accounts(f):
    scale = screenshot(f, "dashboard", 500, 499, 405)
    callouts(f, scale, 500, [
        (119, "Both agents at a glance", ["What is used of the 5-hour and weekly", "limits, before you start a long task."]),
        (201, "Know when it resets", ["What is used and when it refills, for each", "account, with a warning when it runs low."]),
        (284, "Keep several accounts", ["Switch without signing out and in again."])], right=False)
    f.save("accounts", png=True)


FACTS = ("said_of_7", "ran_of_5", "back_said_of_2", "back_ran_of_2")
WAYS = (("Contextcrew", "you just type", "crewwork"), ("HANDOFF.md", "a notes file", "notes"), ("GitHub issue", "a stand-in", "issue"), ("Summary", "pasted", "summary"))


def handoffs(method):
    # The same runs again with the newest version. The other ways do not depend on it.
    return [r for r in rows("handoff-compare-016" if method == "crewwork" else "handoff-compare") if r["method"] == method]


def middle(runs, key):
    return median(float(r[key]) for r in runs)


def results(f):
    ours, notes = handoffs("crewwork"), handoffs("notes")
    f.title("Under half the time. A third of the writing.", "Against keeping a HANDOFF.md.")
    x, w = 250, 560
    f.rect(x, 107, 12, 12, "main", 2)
    f.mono(x + 20, 118, "Contextcrew")
    f.rect(x + 130, 107, 12, 12, "track", 2)
    f.mono(x + 150, 118, "HANDOFF.md = 100%")
    f.rule(132)
    y = 150
    for name, note, key, shown in (("Time", "there and back", "seconds", "{:.0f} s"), ("Text the agents write", "tokens", "output", "{:,.0f}"),
                                   ("Read from the cache", "tokens", "cached", "{:,.0f}"), ("Read anew", "tokens", "uncached", "{:,.0f}")):
        mine, other = middle(ours, key), middle(notes, key)
        f.text(0, y + 17, name, 16, weight=600)
        f.mono(0, y + 36, note, 12.5)
        f.bar(x, y + 8, w, 24, "track")
        f.bar(x, y + 8, w * mine / other, 24, "main")
        f.text(x + w * mine / other - 12, y + 25.5, shown.format(mine), 15, "page", 600, "end")
        f.mono(x + w + 10, y + 25, shown.format(other), 13)
        f.text(W, y + 30, f"{100 * (mine / other - 1):.0f}%".replace("-", "\u2212"), 30, weight=600, anchor="end", spacing=-1)
        y += 62
    f.note(y + 6, "Method.", ["Median of 15 runs each, on one Mac. Every bar is a share of what the notes file took.", "Data: handoff-compare.csv, handoff-compare-016.csv"])
    f.save("results")


def flow(f):
    f.title("Tool output stays behind.", "The conversation moves on.")
    top, left, right = 184, 330, 610
    for x, agent, color, size in [(0, "Codex", "codex", "messages and tool output"), (right, "Claude", "claude", "messages, as earlier turns")]:
        f.robot(x, 108, color)
        f.text(x + 54, 125, agent, 19, weight=600, spacing=-0.3)
        f.mono(x + 54, 144, size)
        f.rule(162, x, left if x == 0 else W - right)
    # (kind, width): messages move on, tool output stays.
    rows_ = [("goal", 210), ("tool", 3), ("ask", 150), ("tool", 4), ("ask", 185), ("tool", 5), ("ask", 130), ("tool", 3), ("last", 200), ("last", 270)]
    y, picks = top, []
    for kind, size in rows_:
        if kind == "tool":
            for i in range(size):
                f.rect(18, y, [290, 240, 305, 265, 200][i], 4, "line")
                y += 9
            y += 7
        else:
            f.rect(0, y, 4, 12, "main")
            f.rect(18, y + 1, size, 10, "main")
            picks.append((y + 6, size, kind))
            y += 24
    bottom = y
    names = {0: "your goal, in your words", 1: "requests and replies", 4: "the latest messages"}
    for i, (y0, size, kind) in enumerate(picks):
        y1 = top + 16 + i * 25 + (28 if i else 0) + (28 if i > 3 else 0)
        f.add(f'<path d="M{size + 28} {y0}H{left}C{left + 130} {y0} {right - 140} {y1} {right - 12} {y1}" fill="none" stroke="{f.t["main"]}" stroke-width="1.3" stroke-opacity=".55"/>')
        f.rect(right, y1 - 6, 4, 12, "main")
        f.rect(right + 18, y1 - 5, size, 10, "main")
        if i in names:
            f.mono(right + 18, y1 - 15, names[i], 12.5)
    box = bottom - 50
    f.add(f'<rect x="{right}" y="{box}" width="{W - right - 1}" height="44" rx="10" fill="none" stroke="{f.t["ink"]}" stroke-width="1.5"/>')
    f.rect(right + 18, box + 13, 2, 18, "main")
    f.text(right + 28, box + 27, "Type your next request", 15, "soft")
    f.note(bottom + 16, "Reading the figure.", ["Green moves to the new session, grey tool output stays in the old one. Claude to Codex",
                                               "works the same way. A sketch, not to scale."])
    f.save("flow")


def memory(f):
    f.title("It remembers as much as reading everything.", "With a ninth of the tokens.")
    picks = [("A", "Contextcrew", "about 14,000 characters"), ("D", "Shared notes file", "the agent read all of it"),
             ("C2", "Short, told to read a file", "the agent opened it"), ("B", "Shorter handoff", "about 6,000 characters"),
             ("C", "Short, file mentioned", "the agent never opened it")]
    f.mono(0, 118, "What the next agent received")
    f.mono(300, 118, "Six questions about the work")
    f.mono(560, 118, "Tokens added to its first turn")
    f.rule(130)
    y, top = 144, max(extra[k] for k, _, _ in picks)
    for k, name, note in picks:
        ours, right = k == "A", int(sizes[k]["correct"])
        f.text(0, y + 16, name, 15, weight=600 if ours else 500)
        f.mono(0, y + 34, note, 12)
        for i in range(6):
            f.rect(300 + i * 24, y + 7, 18, 18, ("main" if ours else "soft") if i < right else "faint")
        f.mono(454, y + 21, f"{right}/6", 14, "ink", 600)
        f.rect(560, y + 9, 340 * extra[k] / top, 14, "main" if ours else "other")
        f.mono(560 + 340 * extra[k] / top + 10, y + 21, f"{extra[k]:,}", 14, "ink", 600)
        y += 56
    f.note(y + 4, "Method.", ["Codex got the same long conversation in five forms and answered the same six questions. One run",
                              "each, 17 December 2026. Data: codex-prompt-size-ab.csv"])
    f.save("memory")


def cost(f):
    fresh = median(int(r["claude_cache_write"]) for r in chains if r["agent"] == "claude" and r["method"] == "new+full prompt")
    f.title("It waits for your request.", "And it doesn’t reload an old session.")
    a = f.bars(0, 118, 470, "Tokens used before you ask for anything", [
        ("Contextcrew", "“wait for the user”", after, f"{after:,}", True),
        ("Earlier wording", "“check the results first”", before, f"{before:,}", False)], 190, 80)
    b = f.bars(530, 118, 470, "Tokens stored again after a 3-hour break", [
        ("New handoff", "short conversations", fresh, f"{fresh:,.0f}", True),
        ("Long session", "typical return", base["resume_after_3h_rewritten"], f"{base['resume_after_3h_rewritten']:,}", False),
        ("Long session", "one in ten, or more", base["resume_after_3h_rewritten_p90"], f"{base['resume_after_3h_rewritten_p90']:,}", False)], 170, 80)
    f.mono(0, a + 14, f"The earlier wording ran {turns['W4']['tool_calls']} commands on its own.", 12.5)
    f.note(max(a, b) + 6, "Method.", ["Left: one Codex conversation, two instructions; most of the longer bar was cached input. Right: 93 real",
                                      "returns to Claude Code, and 4 new sessions. Data: codex-first-turn-repeats.csv, token-baselines.csv"])
    f.save("cost")


def idle(f):
    f.title("Quiet in the menu bar.", "Close to zero while you work.")
    trace = rows("app-cpu-trace")
    x0, x1, y0, y1 = 48, 740, 330, 130
    end = max(float(r["seconds"]) for r in trace)
    px, py = lambda s: x0 + (x1 - x0) * s / end, lambda v: y0 - (y0 - y1) * v / 110
    f.mono(0, 112, "Processor use, percent of one core")
    for v in (0, 50, 100):
        f.add(f'<path d="M{x0} {py(v):.1f}H{x1}" stroke="{f.t["line"]}"/>')
        f.mono(x0 - 10, py(v) + 4, v, 12, anchor="end")
    for s in (0, 20, 40, 60):
        f.mono(px(s), y0 + 20, f"{s} s", 12, anchor="middle" if s else "start")
    for build, color in (("old", "other"), ("new", "main")):
        points = [(px(float(r["seconds"])), py(float(r["cpu_percent"]))) for r in trace if r["build"] == build]
        line = "L".join(f"{x:.1f} {y:.1f}" for x, y in points)
        if build == "old":
            f.add(f'<path d="M{points[0][0]:.1f} {y0}L{line}L{points[-1][0]:.1f} {y0}z" fill="{f.t[color]}" fill-opacity=".35"/>')
        f.add(f'<path d="M{line}" fill="none" stroke="{f.t[color]}" stroke-width="2.2" stroke-linejoin="round"/>')
    f.add(f'<path d="M{px(35.5):.1f} {y1 - 4}V{y0}" stroke="{f.t["ink"]}" stroke-dasharray="3 4"/>')
    f.mono(px(35.5) - 10, y1 + 6, "window open", 12, "ink", anchor="end")
    f.mono(px(38.5) + 8, y1 + 6, "window closed", 12, "ink")
    for y, color, name, keys in ((158, "other", "Last build", "before"), (252, "main", "This release", "after")):
        f.rect(784, y - 11, 12, 12, color)
        f.text(806, y, name, 15, weight=600)
        f.mono(806, y + 23, f"{perf[f'CPU with the Sessions tab open ({keys})']:g}% open", 13, "ink")
        f.mono(806, y + 42, f"{perf[f'CPU with the window closed ({keys})']:g}% closed", 13, "ink")
        f.mono(806, y + 61, f"{perf[f'Memory ({keys})']:.0f} MB peak memory", 13, "ink")
    f.note(366, "Method.", ["Both builds side by side with 271 real sessions. The line is one recording from launch, one point every",
                            "2 s. The averages on the right are from a separate run. Data: app-cpu-trace.csv, performance.csv"])
    f.save("idle")


def price(f):
    own = lambda agent, method, only="ABC": [float(r["own_cost"]) for r in chains if r["chain"] in only and r["agent"] == agent and r["method"] == method]
    hop = lambda chain: next(float(r["own_cost"]) for r in chains if r["chain"] == chain and r["hop"] == "5")
    paste, ready = median(own("codex", "new+full prompt")), median(own("codex", "import"))
    f.title("Not sending a prompt costs a little more.", "Moving the whole conversation costs far more.")
    a = f.bars(0, 118, 300, "First turn in Codex, credits", [
        ("Ready to use", "", ready, f"{ready:.1f}", True), ("Pasted", "", paste, f"{paste:.1f}", False)], 116, 50, 40)
    f.bars(350, 118, 300, "First turn in Claude, US dollars", [
        ("Ready to use", "", hop("native"), f"${hop('native'):.2f}", True), ("Pasted", "", hop("A"), f"${hop('A'):.2f}", False)], 116, 56, 40)
    full, trimmed = base["full_import_estimate_long_session"], base["trimmed_import_estimate"]
    f.bars(700, 118, 300, "Conversation size, tokens", [
        ("Contextcrew", "", trimmed, f"{trimmed:,}", True), ("Everything", "", full, f"{full:,}", False)], 100, 80, 40)
    f.note(a + 8, "Method.", ["Codex: median of 3 pasted and 2 ready handoffs. Claude: one run each. Size: Codex’s own estimate for a",
                              "conversation with 113 requests. Data: pingpong-chains.csv, token-baselines.csv"])
    f.save("price")


def away(f):
    get = lambda note, agent: next(float(r["own_cost"]) for r in chains if r["chain"] in ("cold", "base") and r["agent"] == agent and note in r["method"])
    f.title("Come back within minutes and it is cheap.", "After an hour, a new session costs about the same or less.")
    a = 0
    for x, agent, heading, late, unit in ((0, "claude", "Claude Code, US dollars", "65 min", "${:.2f}"), (530, "codex", "Codex, credits", "over 1 h (B", "{:.1f}")):
        values = get("6 min", agent), get(late, agent), get("new session", agent)
        a = f.bars(x, 118, 470, heading, [(n, "", v, unit.format(v), i == 0) for i, (n, v) in enumerate(zip(
            ("Back after 6 minutes", "Back after an hour", "New session"), values))], 180, 60, 40)
    f.note(a + 8, "Method.", ["The price of one tiny message (“Reply with OK.”), one run each, in short test conversations. A long one",
                              "costs more to pick up again. Data: pingpong-chains.csv"])
    f.save("away")


def switch(f):
    f.title("Switch the account.", "Keep the conversation.")
    chats = [("Add Apple Pay to the checkout", "checkout-web"), ("Fix the flaky payment tests", "checkout-web"), ("Update the icon set", "design-system")]
    width, top, bottom = 390, 112, 356
    for x, address, plan in ((0, "alex@example.com", "Plus"), (W - width - 1, "studio@example.com", "Team")):
        f.add(f'<rect x="{x + 1}" y="{top}" width="{width - 1}" height="{bottom - top}" rx="14" fill="none" stroke="{f.t["line"]}" stroke-width="1.5"/>')
        f.robot(x + 20, top + 20, "codex", 3)
        f.text(x + 62, top + 30, address, 16, weight=600)
        f.mono(x + 62, top + 49, f"Codex, {plan}", 12.5)
        f.rule(top + 66, x + 1, width - 1)
        for i, (name, project) in enumerate(chats):
            y = top + 78 + i * 53
            if i == 0:
                f.rect(x + 12, y, width - 24, 48, "faint", 8)
                f.rect(x + 12, y + 8, 4, 32, "main", 2)
            f.text(x + 28, y + 21, name, 15, weight=600 if i == 0 else 500)
            f.mono(x + 28, y + 39, project, 12)
    middle, y = W / 2, top + 102
    f.text(middle, y - 34, "Click the account", 15, weight=600, anchor="middle")
    f.add(f'<path d="M{width + 16} {y}H{W - width - 18}m-9 -6l9 6l-9 6" fill="none" stroke="{f.t["main"]}" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"/>')
    for i, line in enumerate(("Codex restarts,", "after asking you")):
        f.mono(middle, y + 28 + i * 18, line, 12.5, anchor="middle")
    f.note(bottom + 24, "Reading the figure.", ["A sketch with sample data. Both accounts open the same conversations, stored on your Mac.",
                                                "Nothing is copied or summarized."])
    f.save("switch")


def relay(f):
    data = rows("account-switches")
    names = sorted({r["account"] for r in data})
    f.title("The account changed seven times.", "The conversation never started over.")
    x0, top, step = 130, 146, 48
    total = sum(int(r["usage_records"]) for r in data)
    f.mono(0, 118, "One real Codex conversation, from start to end")
    f.rule(130)
    lane = lambda name: top + names.index(name) * step
    for name in names:
        f.text(0, lane(name) + 23, f"Account {name}", 15, weight=600)
        f.add(f'<path d="M{x0} {lane(name) + 18}H{W}" stroke="{f.t["line"]}" stroke-dasharray="2 5"/>')
    x, before = x0, None
    for r in data:
        width, y = (W - x0) * int(r["usage_records"]) / total, lane(r["account"])
        if before is not None:
            f.add(f'<path d="M{x:.1f} {before + 18}V{y + 18}" stroke="{f.t["main"]}" stroke-width="2"/>')
        x, before = x + width, y
    x = x0
    for r in data:
        width = (W - x0) * int(r["usage_records"]) / total
        f.rect(x, lane(r["account"]) + 6, width, 24, "main", 4)
        x += width
    y = top + len(names) * step + 12
    f.text(0, y + 17, "Conversation", 15, weight=600)
    f.rect(x0, y, W - x0, 24, "other", 4)
    f.mono(x0, y + 44, "start", 12.5)
    f.mono(W, y + 44, f"{float(data[-1]['end_hour']):.0f} hours later, same conversation", 12.5, anchor="end")
    f.note(y + 66, "Method.", ["Width shows how much was done under each account, by usage records. The accounts are inferred",
                               "from their limit reset times (E19), December 2026. Data: account-switches.csv"])
    f.save("relay")


def returning(f):
    data = rows("desktop-relay")
    facts = data[-1]
    f.title(f"{len(data) - 1} handoffs. Still two conversations.", f"{facts['correct']} of {facts['checks']} facts were right at the end.")
    x0, step, lanes = 176, 88, {"claude": 170, "codex": 258}
    f.mono(0, 114, "One message in each column, in the order they were sent")
    for agent, name in (("claude", "Claude Code"), ("codex", "Codex")):
        f.robot(0, lanes[agent] - 14, agent, 3)
        f.text(40, lanes[agent] + 5, name, 15, weight=600)
        f.add(f'<path d="M{x0 - 24} {lanes[agent]}H{W}" stroke="{f.t["line"]}" stroke-dasharray="2 5"/>')
    points = [(x0 + i * step, lanes[r["agent"]]) for i, r in enumerate(data)]
    f.add('<path d="M' + "L".join(f"{x} {y}" for x, y in points) + f'" fill="none" stroke="{f.t["main"]}" stroke-width="2" stroke-linejoin="round"/>')
    for (x, y), r in zip(points, data):
        up = r["agent"] == "claude"
        f.add(f'<circle cx="{x}" cy="{y}" r="9" fill="{f.t[r["agent"]]}"/>')
        label = "start" if r["phase"] == "seed" else f"{r['correct']}/{r['checks']}"
        f.mono(x, y - 20 if up else y + 33, label, 14, "ink", 600, anchor="middle")
    f.note(320, "Method.", ["Facts asked for and answered correctly, typed by hand in both desktop apps. One short test, one Mac,",
                            "nothing to compare it with. Some switches used the menu, some only the window. Data: desktop-relay.csv"])
    f.save("return")



def again(f):
    data = [r for r in rows("return-tokens")]
    def anew(hop, policy):
        return median([int(r["input_tokens"]) - int(r["from_cache"]) for r in data if r["hop"] == hop and r["policy"] == policy])
    f.title("Go back right away: 68 to 87% less to read anew.", "After an hour, that saving is gone.")
    a = 0
    for x, agent, soon, hour in ((0, "Claude Code", "3", "7"), (530, "Codex", "4", "6")):
        a = f.bars(x, 118, 470, f"{agent}, tokens not from the cache", [
            (label, "", value, f"{value:,.0f}", back) for label, value, back in (
                ("Right away: back", anew(soon, "return"), True), ("Right away: new", anew(soon, "new"), False),
                ("After an hour: back", anew(hour, "return"), True), ("After an hour: new", anew(hour, "new"), False))], 180, 76, 40)
    f.note(a + 8, "Method.", ["Median of 3 runs each: one small task, no personal settings. All six questions were answered correctly in",
                              "every run. “After an hour” is 65 minutes. Data: return-tokens.csv"])
    f.save("again")


def compared(f):
    routes = (("claude", "claude", "Claude to Claude"), ("claude", "codex", "Claude to Codex"), ("codex", "claude", "Codex to Claude"))
    f.title("Nothing lost in 15 of 15 runs.", "Written handoffs missed something in 6 to 9.")
    x0, step, gap, r = 176, 38, 22, 13
    f.mono(W, 118, "Facts known", anchor="end")
    for i, (_, _, name) in enumerate(routes):
        f.mono(x0 - r + i * (5 * step + gap), 118, name)
    f.rule(132)
    y = 170
    for name, note, key in WAYS:
        runs, ours = handoffs(key), key == "crewwork"
        if ours:
            f.rect(-0, y - 27, W, 54, "faint", 10)
        f.text(12, y - 1, name, 16, weight=600 if ours else 500)
        f.mono(12, y + 17, note, 12)
        for i, (start, end, _) in enumerate(routes):
            for j, run in enumerate(r for r in runs if (r["from"], r["to"]) == (start, end)):
                x, lost = x0 + i * (5 * step + gap) + j * step, 16 - sum(int(run[k]) for k in FACTS)
                if lost:
                    f.add(f'<circle cx="{x}" cy="{y}" r="{r - 1}" fill="none" stroke="{f.t["miss"]}" stroke-width="2"/>')
                    f.text(x, y + 5, f"\u2212{lost}", 13, weight=600, anchor="middle")
                else:
                    f.add(f'<circle cx="{x}" cy="{y}" r="{r}" fill="{f.t["main" if ours else "other"]}"/>')
        known = sum(int(run[k]) for run in runs for k in FACTS)
        f.text(W - 58, y + 9, known, 26, weight=600, anchor="end", spacing=-0.8)
        f.mono(W - 12, y + 8, f"/{16 * len(runs)}", 14, anchor="end")
        y += 62
    y -= 18
    f.add(f'<circle cx="7" cy="{y + 2}" r="7" fill="{f.t["main"]}"/><circle cx="25" cy="{y + 2}" r="7" fill="{f.t["other"]}"/>'
          f'<circle cx="{x0 + 40}" cy="{y + 2}" r="6" fill="none" stroke="{f.t["miss"]}" stroke-width="2"/>')
    f.mono(40, y + 6, "one run, complete")
    f.mono(x0 + 54, y + 6, "one run with facts missing, and how many of 16")
    f.note(y + 28, "Method.", ["The same task, models and questions for each way. The agents were allowed to run the lookup, which Claude Code",
                               "otherwise asks about. One Mac, small tasks. Data: handoff-compare.csv, handoff-compare-016.csv"])
    f.save("compared")


def effort(f):
    f.title("The least time, and the least to write.", "Only a pasted summary reads fewer tokens anew.")
    y = 118
    for i, (heading, key, shown) in enumerate((("Seconds for a handoff and back", "seconds", "{:.0f} s"), ("Tokens the agents wrote", "output", "{:,.0f}"),
                                               ("Tokens read from the cache", "cached", "{:,.0f}"), ("Tokens read anew, not from the cache", "uncached", "{:,.0f}"))):
        values = {k: middle(handoffs(k), key) for _, _, k in WAYS}
        x, best = i % 2 * 530, min(values.values())
        f.text(x, y, heading, 16, weight=600)
        f.rule(y + 14, x, 470)
        for j, (name, _, k) in enumerate(WAYS):
            top, width = y + 30 + j * 34, 262 * values[k] / max(values.values())
            f.text(x, top + 15, name, 14.5, "ink" if k == "crewwork" else "soft", 600 if k == "crewwork" else 500)
            f.bar(x + 118, top, width, 20, "main" if k == "crewwork" else "other")
            f.mono(x + 118 + width + 10, top + 15, shown.format(values[k]), 14, "ink", 600 if values[k] == best else 400)
        y += i % 2 * 196
    f.note(y - 14, "Method.", ["Median of the same 15 runs each. Shorter is better. The lowest number of each group is bold.", "Data: handoff-compare.csv, handoff-compare-016.csv"])
    f.save("effort")


def quiet(f):
    data = rows("background")
    span, used = (float(data[-1][k]) - float(data[0][k]) for k in ("seconds", "cpu_seconds"))
    assert all(r["window"] == "closed" for r in data)
    part = used / span * 1000
    filled = max(1, round(part))
    f.title("Quiet in the menu bar.", "Less than a thousandth of one processor core." if part < 1 else f"{filled} thousandths of one processor core.")
    cell, y0 = 7, 136
    f.mono(0, 118, "One core. Each square is a thousandth of its time")
    for i in range(1000):
        f.rect(i // 10 * cell, y0 + i % 10 * cell, cell - 2, cell - 2, "main" if i < filled else "track", 1)
    f.add(f'<path d="M732 106v{y0 + 10 * cell - 108}" stroke="{f.t["line"]}"/>')
    f.mono(766, 118, "Memory, at most")
    f.text(766, 176, f"{max(float(r['memory_mb']) for r in data):.0f} MB", 46, weight=600, spacing=-1.8)
    f.note(y0 + 10 * cell + 24, "Method.", [f"The installed app for {span / 60:.0f} minutes with its window closed, while an agent was at work: {used:.2f} s of", "processor time. One Mac, one recording. Data: background.csv"])
    f.save("quiet")


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    for draw in (sessions, accounts, results, flow, switch, relay, memory, cost, idle, price, away, returning, again, compared, effort, quiet):
        for theme in THEMES:
            draw(Figure(theme))
    print("Wrote", OUT.relative_to(ROOT))
