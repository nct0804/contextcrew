"""Measure Contextcrew's macOS submit hook with synthetic sessions. CSV goes to stdout."""
import argparse
import csv
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
from uuid import UUID

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / ".build/Contextcrew.app/Contents/MacOS/Contextcrew"
SUPPORT = Path("Library/Application Support/Contextcrew")
# Match the command string in AgentPlugins.swift, including its fail-open exit.
COMMAND = """/bin/sh -c 'h="$HOME/Library/Application Support/Contextcrew/hook"; [ -x "$h" ] && "$h" %s 2>/dev/null; exit 0'"""
IDS = {"claude": "11111111-1111-4111-8111-111111111111",
       "codex": "019b796d-d600-7000-8000-000000000001"}  # UUIDv7 at noon UTC
UNLINKED = "22222222-2222-4222-8222-222222222222"
START = "2026-01-01T12:00:00.000Z"
LATER = "2026-01-01T12:00:05.000Z"
WARMUPS = 3
CASES = ("update", "idle", "unlinked", "long_message", "many_update", "many_unlinked",
         "large", "large_fast")


def line(record):
    return json.dumps(record, separators=(",", ":"), ensure_ascii=False) + "\n"


def fixtures(home, case):
    project = home / "project"
    project.mkdir(exist_ok=True)
    claude = home / ".claude/projects/-project" / (IDS["claude"] + ".jsonl")
    codex = home / ".codex/sessions/2026/01/01" / (
        "rollout-2026-01-01T12-00-00-" + IDS["codex"] + ".jsonl")
    for path in (claude, codex):
        path.parent.mkdir(parents=True, exist_ok=True)

    tasks = []
    if case.startswith("many_"):
        for i in range(20_000):
            tasks.append({"id": str(UUID(int=3*i+1)).upper(), "project": str(project),
                          "created": 0, "updated": 0,
                          "sessions": [{"client": "claude", "uuid": str(UUID(int=3*i+j)).upper()}
                                       for j in (2, 3)]})
    tasks.append({"id": "33333333-3333-4333-8333-333333333333", "project": str(project),
                  "created": 0, "updated": 0,
                  "sessions": [{"client": c, "uuid": u.upper()} for c, u in IDS.items()]})
    archive = home / SUPPORT / "tasks.json"
    archive.write_text(line({"version": 1, "tasks": tasks}), encoding="utf-8")

    # Old tool results occupy 100 MB per side without adding chat messages.
    with claude.open("w", encoding="utf-8") as a, codex.open("w", encoding="utf-8") as b:
        parent = None

        def write_claude(index, stamp, content):
            nonlocal parent
            key = str(UUID(int=index))
            record = {"parentUuid": parent, "uuid": key, "sessionId": IDS["claude"],
                      "isSidechain": False, "cwd": str(project), "timestamp": stamp,
                      "type": "user", "message": {"role": "user", "content": content}}
            if case == "large_fast":
                # Transcript.claude recognizes this prefix without decoding the whole line.
                record = {"parentUuid": parent, "isSidechain": False, **record}
            a.write(line(record))
            parent = key

        b.write(line({"type": "session_meta", "timestamp": START,
                      "payload": {"id": IDS["codex"], "cwd": str(project), "source": "vscode"}}))
        if case in ("large", "large_fast"):
            pad = "x" * 20_000
            tool = line({"type": "response_item", "timestamp": START,
                         "payload": {"type": "function_call_output", "output": pad}})
            for i in range(1, 5001):
                write_claude(i, START, [{"type": "tool_result", "content": pad}])
                b.write(tool)
        write_claude(5001, START, "Shared opening")
        if case != "idle":
            write_claude(5002, LATER, "Update from claude")
            message = "Update from codex"
            if case == "long_message":
                message = (message + " " + "word " * 9000)[:45_000]
            b.write(line({"type": "event_msg", "timestamp": LATER,
                          "payload": {"type": "user_message", "message": message}}))
    return [p.stat().st_size for p in (archive, claude, codex)]


def environment(home):
    # Foundation and the shell resolve the home directory independently.
    (home / SUPPORT).mkdir(parents=True)
    return {"HOME": str(home), "CFFIXED_USER_HOME": str(home), "TMPDIR": str(home),
            "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "TZ": "UTC"}


def timed(command, event, env):
    start = time.perf_counter_ns()
    run = subprocess.run(command, input=event, capture_output=True, check=True,
                         env=env, cwd=env["HOME"], timeout=6)
    return time.perf_counter_ns() - start, run.stdout


def validate(output, client, case):
    if case.endswith("unlinked") or case == "idle":
        if output:
            raise ValueError(f"{case}: unexpected hook output")
        return
    other = "codex" if client == "claude" else "claude"
    reply = json.loads(output)["hookSpecificOutput"]
    text = reply["additionalContext"]
    if (reply["hookEventName"] != "UserPromptSubmit" or text.count("Update from " + other) != 1
            or "Update from " + client in text or "Shared opening" in text
            or f"[End of record]\ncontextcrew-ref:{other}:{IDS[other]}:" not in text):
        raise ValueError(f"{case}: incorrect update for {client}")
    if case == "long_message" and ("[…]" not in text or len(text) >= 10_000):
        raise ValueError("Long message was not shortened as expected")


def percentile(samples, fraction):
    return sorted(samples)[math.ceil(len(samples) * fraction) - 1] / 1e6


def benchmark(root, samples, cases):
    active = environment(root / "active")
    control = environment(root / "absent")
    home = Path(active["HOME"])
    (home / SUPPORT / "hook").symlink_to(APP)
    rows = []
    for case in cases:
        sizes = fixtures(home, case)
        for client, session in IDS.items():
            if case == "long_message" and client != "claude":
                continue
            event = line({"session_id": UNLINKED if case.endswith("unlinked") else session,
                          "hook_event_name": "UserPromptSubmit"}).encode()
            command = ["/bin/sh", "-c", COMMAND % client]
            totals, deltas = [], []
            for n in range(1 - WARMUPS, samples + 1):
                if n % 2:
                    base, empty = timed(command, event, control)
                    elapsed, output = timed(command, event, active)
                else:
                    elapsed, output = timed(command, event, active)
                    base, empty = timed(command, event, control)
                if empty:
                    raise ValueError("Control returned output")
                validate(output, client, case)
                if n > 0:
                    totals.append(elapsed)
                    deltas.append(elapsed - base)
                    rows.append([case, client, n, *sizes, base, elapsed, elapsed - base, len(output)])
            print(case, client, "total and paired delta (ms, p50 p95):",
                  *(f"{percentile(values, q):.2f}" for values in (totals, deltas) for q in (.50, .95)),
                  file=sys.stderr, flush=True)
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--samples", type=int, default=50, help="measured pairs per case and client")
    parser.add_argument("--case", choices=CASES, help="run a single fixture instead of all cases")
    args = parser.parse_args()
    if args.samples < 1:
        parser.error("--samples must be positive")
    if sys.platform != "darwin" or not os.access(APP, os.X_OK) or b"contextcrew-ref:" not in APP.read_bytes():
        parser.error("Build the hook-enabled macOS app with sh build-macos.sh first")
    digest = hashlib.sha256(APP.read_bytes()).hexdigest()
    print("Executable SHA-256:", digest, file=sys.stderr)
    with tempfile.TemporaryDirectory(prefix="relay-") as tmp:
        rows = benchmark(Path(tmp).resolve(), args.samples, [args.case] if args.case else CASES)
    if hashlib.sha256(APP.read_bytes()).hexdigest() != digest:
        raise RuntimeError("The build changed during measurement")
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(["case", "destination", "sample", "tasks_bytes", "claude_bytes", "codex_bytes",
                     "shell_ns", "total_ns", "delta_ns", "stdout_bytes"])
    writer.writerows(rows)


if __name__ == "__main__":
    main()
