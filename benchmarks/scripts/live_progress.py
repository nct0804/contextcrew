"""Pass a candidate binary and run in a private directory. Makes eight paid model calls."""

import json
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import relay_latency as r
from live_compare import call

with tempfile.TemporaryDirectory() as tmp:
    env = r.environment(Path(tmp) / "home")
    home = Path(env["HOME"])
    r.fixtures(home, "update")
    for client in ("claude", "codex"):
        source = "codex" if client == "claude" else "claude"
        (f,) = home.rglob("*" + r.IDS[source] + ".jsonl")
        log = "".join(
            f"Attempt {i}: waiting for staging connection.\n" for i in range(300)
        )
        text = log + "Unit tests passed. Integration blocked by REDIS_URL.\n" + log
        line = json.loads(f.read_text().splitlines()[-1])
        line["timestamp"] = "2026-01-01T12:00:06.000Z"
        if source == "codex":
            line["payload"] = {"type": "agent_message", "message": text}
        else:
            line.update(
                type="assistant",
                uuid=str(r.UUID(int=5003)),
                parentUuid=line["uuid"],
                message={
                    "role": "assistant",
                    "content": [{"type": "text", "text": text}],
                },
            )
        with f.open("a") as fp:
            fp.write(r.line(line))
        event = json.dumps(
            {"session_id": r.IDS[client], "hook_event_name": "UserPromptSubmit"}
        )
        for i, variants in enumerate([["before", "after"], ["after", "before"]], 1):
            for variant in variants:
                binary = (
                    "/Applications/Contextcrew.app/Contents/MacOS/Contextcrew"
                    if variant == "before"
                    else sys.argv[1]
                )
                hook = home / "hook"
                hook.unlink(missing_ok=True)
                hook.symlink_to(Path(binary).resolve())
                start = time.monotonic()
                reply = json.loads(
                    subprocess.check_output(
                        [str(hook), client], input=event, text=True, env=env, timeout=6
                    )
                )
                data = reply["hookSpecificOutput"]["additionalContext"]
                assert ("REDIS_URL" in data) == (variant == "after")
                name = f"{client}-{variant}{i}"
                Path(name + ".prep").write_text(
                    str(round(1000 * (time.monotonic() - start)))
                )
                prompt = (
                    data
                    + "\n\nNo tools. Which environment variable blocked integration? Reply only with its name, or UNKNOWN if absent."
                )
                print(name, call(client, name, prompt)[1], flush=True)
