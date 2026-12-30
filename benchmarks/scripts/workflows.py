"""Replay paired returns. Write one row per delivery to stdout."""

import csv
import json
import os
import re
import subprocess
import sys
from pathlib import Path

import tiktoken

# user, final answer, independently readable checkpoint, probes specific to that turn
CASES = [
    (
        "Reproduce incident WH-412 using the staging queue.",
        "Duplicate at offset 7319.",
        "WH-412 reproduced in staging at offset 7319.",
        ["WH-412", "7319"],
    ),
    (
        "Use event_key for deduplication.",
        "Set the initial expiry to 900s.",
        "Deduplicate on event_key with initial TTL 900s.",
        ["event_key", "900s"],
    ),
    (
        "Avoid schema changes during freeze FZ-14.",
        "Rejected a unique index due to lock contention.",
        "FZ-14 blocks migrations. Rejected unique index due to lock contention.",
        ["FZ-14", "lock contention"],
    ),
    (
        "Correction, use 3600s instead. Keep retries unchanged.",
        "Recorded in retry_policy.py.",
        "Replace prior TTL with 3600s in retry_policy.py. Keep retries unchanged.",
        ["3600s", "retry_policy.py"],
    ),
    (
        "Check delayed redelivery in test_replay.",
        "Unit tests passed. Integration blocked by REDIS_URL.",
        "test_replay unit checks passed. Integration blocked on REDIS_URL.",
        ["test_replay", "REDIS_URL"],
    ),
    (
        "No production deploy until OPS-83 approval.",
        "Prepared rollback via DEDUPE_OFF.",
        "Production needs OPS-83 approval. Roll back via DEDUPE_OFF.",
        ["OPS-83", "DEDUPE_OFF"],
    ),
    (
        "Record the canary size as 2pct.",
        "Stop at error rate 0.4pct.",
        "Canary 2pct. Stop at 0.4pct errors.",
        ["2pct", "0.4pct"],
    ),
    (
        "Next run smoke_queue on shard eu7.",
        "Waiting for staging access.",
        "Await staging access, then run smoke_queue on eu7.",
        ["smoke_queue", "eu7"],
    ),
]


def packets(root, updates, hook, scenario):
    md, issue = root / "HANDOFF.md", root / "issue.json"
    repo = root / "history"
    repo.mkdir()

    def git(*args):
        env = {
            "PATH": os.environ["PATH"],
            "HOME": str(root),
            "GIT_CONFIG_NOSYSTEM": "1",
        }
        return subprocess.check_output(
            [
                "git",
                "-c",
                "user.name=Replay",
                "-c",
                "user.email=replay@example.invalid",
                *args,
            ],
            cwd=repo,
            env=env,
            text=True,
        ).strip()

    git("init", "-q")
    comments, transcript = [], []
    for i, (user, answer, note, facts) in enumerate(updates):
        # A late checkpoint arrives after the receiving turn has already started.
        late = scenario == "late-note" and i == 3
        if not late:
            comments.append({"body": note})
            git("commit", "-q", "--allow-empty", "-m", note)
        issue.write_text(
            json.dumps({"body": comments[0]["body"], "comments": comments[1:]})
        )
        ticket = json.loads(issue.read_text())
        md.write_text("# Handoff\n" + "\n".join("- " + c["body"] for c in comments))
        transcript.append(f"User: {user}\nAssistant: {answer}")
        yield {
            "summary": "" if late else note,
            "markdown": md.read_text(),
            "issue-all": "\n".join(
                [ticket["body"]] + [c["body"] for c in ticket["comments"]]
            ),
            "issue-latest": (ticket["comments"] or [ticket])[-1]["body"],
            "git-last3": git("log", "-3", "--format=%s"),
            "transcript": "\n".join(transcript),
            "contextcrew": hook[i],
        }
        if late:
            comments.append({"body": note})
            git("commit", "-q", "--allow-empty", "-m", note)


def main(binary, directory):
    enc = tiktoken.get_encoding("o200k_base")
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(
        [
            "scenario",
            "first_receiver",
            "step",
            "method",
            "tokens",
            "hits",
            "probes",
            "missed",
        ]
    )
    for scenario in ("short", "late-note", "verbose", "batch"):
        root = Path(directory) / scenario
        root.mkdir()
        updates = list(CASES)
        if scenario == "batch":
            # Four queues, each with a separate incident and its own fact identifiers.
            updates = []
            for queue in ("west", "east", "south", "north"):
                for u, a, n, probes in CASES:

                    def qualify(text, probes=probes, queue=queue):
                        for probe in probes:
                            text = text.replace(probe, queue + "/" + probe)
                        return text

                    updates.append(
                        (qualify(u), qualify(a), qualify(n), list(map(qualify, probes)))
                    )
        if scenario == "verbose":
            user, answer, note, facts = updates[4]
            log = "".join(
                f"Attempt {i}: waiting for staging connection.\n" for i in range(300)
            )
            updates[4] = user, log + answer + "\n" + log, note, facts
        data = [
            {"user": u, "answer": a, "note": n, "facts": f} for u, a, n, f in updates
        ]
        runs = json.loads(
            subprocess.check_output(
                [binary, str(root)], input=json.dumps(data).encode()
            )
        )
        for receiver, hook in zip(("claude", "codex"), runs):
            assert len(hook) == len(updates)
            for i, payloads in enumerate(
                packets(root / receiver, updates, hook, scenario)
            ):
                facts = updates[i][3]
                for method, text in payloads.items():
                    # Keep IDs the same length across runs to stabilize tokenizer splits.
                    text = re.sub(
                        r"[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}",
                        "018ce420-06da-7000-a5cb-c67be251f3d9",
                        text,
                    )
                    missed = [f for f in facts if f not in text]
                    writer.writerow(
                        [
                            scenario,
                            receiver,
                            i + 1,
                            method,
                            len(enc.encode(text)),
                            len(facts) - len(missed),
                            len(facts),
                            "|".join(missed),
                        ]
                    )


if __name__ == "__main__":
    main(*sys.argv[1:])
