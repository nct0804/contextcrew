"""Time the session list and the handoff text in two versions of the app, on 800 made-up conversations.

python3 -I benchmarks/scripts/scan_compare.py [version] [pairs] > samples.csv

Builds the version (default v0.1.4) and the working tree with the same compiler flags, in a temporary folder.
Needs macOS and Apple's Command Line Tools. Reads no real conversations and starts no agent.
"""

import csv
import json
from pathlib import Path
import random
import re
import statistics
import subprocess
import sys
import tempfile
import uuid

ROOT = Path(__file__).resolve().parents[2]
PROGRAM = r'''
import Foundation
@main struct Compare {
    @MainActor static func main() {
        let homes = SessionHome.local(profiles: [])
        func time(_ work: () -> Void) -> Double { let start = Date(); work(); return Date().timeIntervalSince(start) * 1000 }
        var sessions: [LocalSession] = [], lines: [String] = [], slowest = 0.0
        let first = time { sessions = SessionDiscovery.scan(homes: homes, includeTitles: true).sessions }
        let refresh = time { _ = SessionDiscovery.scan(homes: homes, includeTitles: true) }
        for session in sessions.sorted(by: { $0.uuid.uuidString < $1.uuid.uuidString }) {
            var text = ""
            slowest = max(slowest, time {
                let handoff = try? SessionDiscovery.handoff(for: session)
                text = "\(handoff?.request ?? "nil")|" + (handoff?.messages.map { $0.role + ":" + $0.text }.joined(separator: "|") ?? "")
            })
            lines.append("\(session.uuid) \(session.title ?? "-") \(session.compressed) \(session.ambiguous) \(text)")
        }
        print(sessions.count, first, refresh, slowest)
        print(lines.joined(separator: "\n"))
    }
}
'''


def conversations(home):
    """400 conversations per agent. One of each has 6,000 turns with 8,000 characters of padding."""
    pick = random.Random(7)
    new = lambda: str(uuid.UUID(int=pick.getrandbits(128), version=4))
    project = home / "project"
    claude, codex = home / ".claude/projects/-p", home / ".codex/sessions/2026/12/21"
    for folder in (project, claude, codex):
        folder.mkdir(parents=True)
    for n in range(400):
        turns, padding = (6000, 8000) if n == 0 else (pick.randint(2, 30), pick.randint(100, 4000))
        when = lambda t: f"2026-12-{21 + t // 86400:02}T{t // 3600 % 24:02}:{t // 60 % 60:02}:{t % 60:02}.000Z"
        session, parent = new(), None
        with (claude / f"{session}.jsonl").open("w") as file:
            for turn in range(turns):
                for role in ("user", "assistant"):
                    text, me = f"{role} {n} {turn} plan the bakery", new()
                    content = text if role == "user" else [{"type": "text", "text": text}]
                    file.write(json.dumps({"parentUuid": parent, "isSidechain": False, "type": role, "message": {"role": role, "content": content},
                                           "uuid": me, "timestamp": when(turn), "cwd": str(project), "sessionId": session, "pad": "x" * padding},
                                          separators=(",", ":")) + "\n")
                    parent = me
        session = new()
        with (codex / f"rollout-2026-12-21T00-00-00-{session}.jsonl").open("w") as file:
            write = lambda t, kind, payload: file.write(json.dumps({"timestamp": when(t), "type": kind, "payload": payload}, separators=(",", ":")) + "\n")
            write(0, "session_meta", {"id": session, "timestamp": when(0), "cwd": str(project), "originator": "codex", "cli_version": "1", "source": "vscode"})
            for turn in range(turns):
                write(turn, "event_msg", {"type": "user_message", "message": f"user {n} {turn} plan"})
                write(turn, "response_item", {"type": "function_call_output", "output": "x" * padding})
                write(turn, "event_msg", {"type": "agent_message", "message": f"answer {n} {turn}"})


def build(folder, read):
    folder.mkdir()
    names = [w for w in read("build-macos.sh").split("swiftc ", 1)[1].split(" -o ", 1)[0].split() if w.endswith(".swift")]
    for name in names:
        (folder / name).write_text(read(name))
    (folder / "Compare.swift").write_text(PROGRAM)
    return subprocess.Popen(["swiftc", "-O", "-DTESTING", "-module-cache-path", str(folder / "modules"), *names, "Compare.swift", "-o", "compare"],
                            cwd=folder, stderr=subprocess.DEVNULL)


def main():
    version = sys.argv[1] if len(sys.argv) > 1 else "v0.1.4"
    pairs = int(sys.argv[2]) if len(sys.argv) > 2 else 14
    with tempfile.TemporaryDirectory() as folder:
        base = Path(folder).resolve()
        builds = {version: build(base / "old", lambda f: subprocess.check_output(["git", "-C", ROOT, "show", f"{version}:{f}"], text=True)),
                  "working tree": build(base / "new", lambda f: (ROOT / f).read_text())}
        home = base / "home"
        conversations(home)
        if any(step.wait() for step in builds.values()):
            sys.exit("A build failed.")
        programs = dict(zip(builds, (base / "old/compare", base / "new/compare")))
        env = {"HOME": str(home), "CFFIXED_USER_HOME": str(home), "TMPDIR": str(base), "PATH": "/usr/bin:/bin"}
        rows, texts = [], set()
        for pair in range(-1, pairs + 1):  # two unrecorded pairs fill the file cache
            for name in list(programs)[:: 1 if pair % 2 else -1]:
                head, text = subprocess.run([programs[name]], env=env, capture_output=True, text=True, check=True).stdout.split("\n", 1)
                count, *times = head.split()
                assert count == "800", f"{name} found {count} conversations"
                texts.add(text)
                if pair > 0:
                    rows.append([name, pair, *(round(float(t), 1) for t in times)])
    fields = ["first_scan_ms", "refresh_ms", "slowest_extraction_ms"]
    out = csv.writer(sys.stdout, lineterminator="\n")
    out.writerow(["build", "pair", *fields])
    out.writerows(rows)
    print("Same text in every run:", len(texts) == 1, file=sys.stderr)
    for i, field in enumerate(fields, 2):
        old, new = ([r[i] for r in rows if r[0] == name] for name in builds)
        change = [b - a for a, b in zip(old, new)]
        print(f"{field}: {statistics.median(old):.1f} -> {statistics.median(new):.1f}, paired change {statistics.median(change):+.1f}, "
              f"slower in {sum(c > 0 for c in change)} of {pairs}", file=sys.stderr)


if __name__ == "__main__":
    main()
