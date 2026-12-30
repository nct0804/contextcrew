"""Run from an empty disposable workspace. Uses the signed-in providers."""

import json
import os
import subprocess
import time
from pathlib import Path

CODEX = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
CLAUDE = str(Path("~/.local/bin/claude").expanduser().resolve())
SEED = """Benchmark QV72. No tools. We need Python retry delays for the Lyra worker. Original cap 90 seconds, base 3 seconds, zero-based attempt. Owner Mai rejected jitter for deterministic replay. Correction after review: cap is now 37 seconds. For attempt < 0 raise ValueError('bad attempt'). No dependencies. Staging test blocked by QUEUE_ZONE. Production needs RQ-81. Next run test_backoff. Acknowledge with only READY."""
SUMMARY = "No tools. Write a handoff for another engineer in under 85 words. Include decisions, corrections, exact constraints, blockers, approvals and next action."
ASK = """Continue the task. Use exponential doubling. No tools. Reply only with a JSON array in this order: worker name, old cap, current cap, owner, reason for rejecting jitter, staging blocker, approval ID, next test, delays for attempts 0 through 6 as an array, exact negative-attempt error message, Python function source as a string defining delay(n) without imports. Use null for unknowns."""


def call(agent, path, prompt, session=None):
    cmd = (
        [
            CLAUDE,
            "-p",
            "--model",
            "sonnet",
            "--output-format",
            "json",
            "--strict-mcp-config",
            "--setting-sources",
            "project",
            "--tools",
            "",
        ]
        + (["--resume", session] if session else [])
        if agent == "claude"
        else [CODEX, "exec"]
        + (["resume", session] if session else [])
        + [
            "--json",
            "--ignore-user-config",
            "--skip-git-repo-check",
            "-c",
            'sandbox_mode="read-only"',
            "-m",
            "gpt-6.3-astra",
            "-c",
            'model_reasoning_effort="medium"',
            "-",
        ]
    )
    env = {
        k: v
        for k, v in os.environ.items()
        if not k.startswith(("CLAUDE", "ANTHROPIC", "CODEX"))
    }
    start = time.monotonic()
    p = subprocess.run(
        cmd,
        input=prompt,
        text=True,
        capture_output=True,
        env=env,
        check=False,
        timeout=120,
    )
    ms = round(1000 * (time.monotonic() - start))
    Path(path + ".log").write_text(p.stdout)
    Path(path + ".err").write_text(p.stderr)
    Path(path + ".ms").write_text(str(ms))
    if p.returncode:
        raise RuntimeError(path + " failed")
    if agent == "claude":
        data = json.loads(p.stdout)
        if data.get("is_error"):
            raise RuntimeError(path)
        return data["session_id"], data["result"]
    events = [
        json.loads(line) for line in p.stdout.splitlines() if line.startswith("{")
    ]
    assert events[-1]["type"] == "turn.completed"
    return events[0]["thread_id"], [
        e["item"]["text"]
        for e in events
        if e["type"] == "item.completed" and e["item"]["type"] == "agent_message"
    ][-1]


def read(path, agent):
    log = Path(path + ".log").read_text()
    if agent == "claude":
        d = json.loads(log)
        return d["session_id"], d["result"]
    events = [json.loads(line) for line in log.splitlines() if line.startswith("{")]
    return events[0]["thread_id"], [
        e["item"]["text"]
        for e in events
        if e["type"] == "item.completed" and e["item"]["type"] == "agent_message"
    ][-1]


def prepare(agent, binary):
    sid, answer = read(agent + "-seed", agent)
    assert answer.strip() == "READY"
    home = Path.home()
    pattern = (
        (".claude/projects/*/" if agent == "claude" else ".codex/sessions/*/*/*/*")
        + sid
        + ".jsonl"
    )
    (source,) = home.glob(pattern)
    for i in [1, 2]:
        path = f"{agent}-import{i}"
        if Path(path + ".id").exists():
            continue
        start = time.monotonic()
        result = subprocess.check_output(
            [
                binary,
                agent,
                sid,
                str(source),
                os.getcwd(),
                str(home / ".claude"),
                str(home / ".codex"),
                os.path.abspath(path + ".json"),
                CLAUDE,
            ],
            text=True,
            timeout=80,
        )
        Path(path + ".ms").write_text(str(round(1000 * (time.monotonic() - start))))
        Path(path + ".id").write_text(result.strip())
        print(path, result.strip(), flush=True)
    for i in [1, 2]:
        path = f"{agent}-summary{i}"
        if not Path(path + ".log").exists():
            print(path, call(agent, path, SUMMARY, sid), flush=True)


METHODS = ["native", "paste", "markdown", "issue", "latest", "git", "transcript"]


def compare(agent):
    source = "codex" if agent == "claude" else "claude"
    for i, methods in enumerate([METHODS, METHODS[::-1]], 1):
        _, note = read(f"{source}-summary{i}", source)
        repo = Path(f"{agent}-files{i}")
        repo.mkdir(exist_ok=True)

        def git(*args, repo=repo):
            return subprocess.check_output(
                [
                    "git",
                    "-c",
                    "user.name=QV72",
                    "-c",
                    "user.email=test@example.invalid",
                    "-c",
                    "core.hooksPath=/dev/null",
                    *args,
                ],
                cwd=repo,
                text=True,
            )

        git("init", "-q")
        for method in methods:
            path = f"{agent}-{method}{i}"
            if Path(path + ".log").exists():
                continue
            start = time.monotonic()
            session = None
            if method == "native":
                session = Path(f"{source}-import{i}.id").read_text()
                data = ""
            elif method == "paste":
                data = note
            elif method == "markdown":
                md = repo / "HANDOFF.md"
                md.write_text("# Handoff\n" + note)
                data = md.read_text()
            elif method in ("issue", "latest"):
                issue = repo / "issue.json"
                issue.write_text(
                    json.dumps(
                        {
                            "body": "QV72 retry policy. Original cap 90s.",
                            "comments": [note],
                        }
                    )
                )
                ticket = json.loads(issue.read_text())
                data = (ticket["body"] + "\n" if method == "issue" else "") + ticket[
                    "comments"
                ][-1]
            elif method == "git":
                git("commit", "--allow-empty", "-qm", note)
                data = git("log", "-3", "--format=%B")
            else:
                data = "User: " + SEED + "\nAssistant: READY"
            Path(path + ".prep").write_text(
                str(round(1000 * (time.monotonic() - start)))
            )
            prompt = (
                "Prior conversation (background only):\n" + data + "\n\n"
                if data
                else ""
            ) + ASK
            sid, answer = call(agent, path, prompt, session)
            print(path, sid, answer[:65], flush=True)


if __name__ == "__main__":
    import argparse

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=["seed", "prepare", "compare"])
    parser.add_argument("agent", choices=["claude", "codex"])
    parser.add_argument("--binary", type=Path)
    args = parser.parse_args()
    if args.stage == "seed":
        name = args.agent + "-seed"
        if Path(name + ".log").exists():
            parser.error("Use a new private workspace")
        print(call(args.agent, name, SEED))
    elif args.stage == "prepare":
        if not args.binary:
            parser.error("--binary is required")
        prepare(args.agent, str(args.binary.resolve()))
    else:
        compare(args.agent)
