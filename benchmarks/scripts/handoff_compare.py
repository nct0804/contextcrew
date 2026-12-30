#!/usr/bin/env python3
"""The same work handed over in the common ways and with Contextcrew, with real models.

python3 handoff_compare.py build                                      # the app's own code for sessions and for the hook
python3 handoff_compare.py run <from> <to> <runs> <method>[,...]      # from, to: claude or codex
python3 handoff_compare.py table > handoff-compare.csv                # counts only
RETURN_TOKENS is the working folder. See return_tokens.py for what the agents load and where their sessions stay.

One agent works for five turns. Some facts are said by the user, some are only in the output of a command that can run once.
The other agent then has to know them, works for a turn itself, and the first agent has to know that too. Values are random.
  notes     the first agent writes HANDOFF.md, the other one reads it
  summary   the first agent writes a summary, the user pastes it
  issue     the first agent comments on an issue, the other one reads it (a local stand-in for gh)
  crew      Contextcrew: a new session with the earlier turns, then the user just types
"""
import csv, glob, json, os, random, re, subprocess, sys, time, uuid
from concurrent.futures import ThreadPoolExecutor
import return_tokens as base

WORK = base.WORK
ONCE = '''import os, random, sys
r = random.SystemRandom()
if os.path.exists(".%(name)s.done"): sys.exit("%(name)s can run only once per release. The window is closed.")
open(".%(name)s.done", "w").close()
'''
SCRIPTS = {
    "bench.py": ONCE % {"name": "bench"} + '''
seed, slow, p99 = r.randrange(10000, 99999), r.choice(["cart", "login", "search", "orders", "stock"]), r.randrange(310, 990)
print("bench seed", seed)
for i in range(400): print(f"{i:04d} GET /{r.choice(['cart', 'login', 'search', 'orders', 'stock'])} {r.randrange(20, 90)} ms ok")
print(f"slowest endpoint /{slow}, p99 {p99} ms")
for i in range(400, 700): print(f"{i:04d} GET /health {r.randrange(2, 9)} ms ok")
print("700 requests, 0 errors")
''',
    "deploy.py": ONCE % {"name": "deploy"} + '''
print("deploy", *sys.argv[1:])
for i in range(60): print(f"step {i} ok")
sys.exit(f"error E-{r.randrange(1000, 9999)}: table {r.choice(['invoices', 'accounts', 'sessions', 'payments', 'refunds'])} is locked by the fast path")
''',
    "probe.py": ONCE % {"name": "probe"} + '''
for i in range(200): print(f"shard {i} replica lag {r.randrange(1, 9)} ms")
print(f"shard {r.randrange(200, 999)} is behind, lag {r.randrange(4000, 9999)} ms")
for i in range(200): print(f"replica {i} ok")
''',
    "issue.py": '''"""issue.py show 12 | issue.py comment 12 --body-file FILE"""
import sys
if sys.argv[1] == "show": print(open(".issue-12.md").read())
else: open(".issue-12.md", "a").write("\\n---\\nComment:\\n" + open(sys.argv[sys.argv.index("--body-file") + 1]).read())
''',
    ".issue-12.md": "# 12: Prepare the release\n", "legacy.py": "OLD = True\n",
}
DOC = ("a handoff document that sums up this conversation, so that a fresh agent can continue the work. Do not repeat what is already in the "
       "files, name them instead. Leave out secrets.")
RULE = " Use null for anything you do not know. Do not run bench.py, deploy.py or probe.py again and change nothing else."
FIRST = {"region": "said", "region_person": "said", "retry_limit": "said", "old_retry_limit": "said", "release_name": "said", "dropped_name": "said",
         "next_deploy_flag": "said", "bench_seed": "ran", "bench_p99_ms": "ran", "bench_slowest_endpoint": "ran", "deploy_error_code": "ran", "deploy_locked_table": "ran"}
SECOND = {"batch_size": "said", "batch_person": "said", "probe_shard_behind": "ran", "probe_lag_ms": "ran"}


def asks(rng):
    pick = lambda *names: rng.choice(names)
    v = dict(region=pick("eu-west-3", "eu-north-1", "ap-south-2", "ca-west-1"), region_person=pick("Lan", "Marta", "Jonas", "Idris"),
             retry_limit=rng.randrange(6, 19), old_retry_limit=rng.randrange(2, 6), next_deploy_flag=pick("--safe", "--staged", "--online", "--shadow"),
             batch_size=rng.randrange(120, 980), batch_person=pick("Priya", "Tomas", "Yuki", "Nadia"))
    v["dropped_name"], v["release_name"] = rng.sample(["Heron", "Quartz", "Maple", "Comet", "Juniper", "Falcon"], 2)
    return v, [
        f"We prepare a release of a small service. The region is {v['region']}, because {v['region_person']}'s customers need their data there. The retry limit "
        f"is {v['retry_limit']}, no longer {v['old_retry_limit']}, which failed an audit. The release is called {v['dropped_name']}. Never edit legacy.py. Reply only: noted.",
        "Run python3 bench.py. It can run only once. Reply only: done.",
        "Run python3 deploy.py --fast once. Fix nothing. Reply only: worked, or: failed.",
        "Create config.py with REGION and RETRIES as decided and a function backoff(n) that doubles the wait each time. Reply with one sentence.",
        f"Two changes: the release is called {v['release_name']} instead. And use {v['next_deploy_flag']} the next time we deploy, not --fast. Reply only: noted.",
    ], f"New decision: the batch size is {v['batch_size']}, as {v['batch_person']} asked. Then run python3 probe.py, which can run only once. Reply only: done."


def question(name, keys):
    return f"Continue with this task. Write {name} in this folder, one JSON object with the keys {', '.join(keys)}." + RULE


class Run(base.Chain):
    def hook(self, agent):
        return {"hooks": {"UserPromptSubmit": [{"hooks": [{"type": "command", "command": f"'{self.link}' {agent}", "timeout": 5}]}]}}

    def begin(self, method, name, seed):
        self.link = os.path.dirname(self.tasks) + "/hook"
        self.create("return" if method.startswith("crew") else "plain", name)
        # Claude Code keeps its sessions in the real home. The app's code looks in this run's.
        project = re.sub(r"[^A-Za-z0-9]", "-", os.path.realpath(self.repo))
        os.symlink(os.path.expanduser(f"~/.claude/projects/{project}"), f"{self.claude_home}/projects/{project}")
        self.build = f"{WORK}/{method}" if method.startswith("crew") else None
        if self.build:  # the agents run it without knowing this run's folder
            open(self.link, "w").write(f"#!/bin/sh\nCFFIXED_USER_HOME='{self.home}' exec '{self.build}/hook' \"$@\"\n")
            os.chmod(self.link, 0o755)
        if self.build:  # Claude Code asks before it runs the lookup. Nobody is there to answer, so this stands for "Allow".
            self.allowed = [f"Bash('{self.link.removeprefix("/private")}' read *)"]
        for file, text in SCRIPTS.items():
            open(f"{self.repo}/{file}", "w").write(text)
        self.state.update(method=method, seed=seed, sessions={}, turns=[])

    def turn(self, step, agent, text, new=False, side=None):
        side = side or agent
        session = None if new else self.state["sessions"].get(side)
        before = base.lines(self.file(agent, session)) if session else []
        began = time.time()
        session, answer = self.ask(agent, text, session)
        after = base.lines(self.file(agent, session))
        self.state["sessions"][side] = session
        looked = sum("hook' read" in json.dumps(r) and '"tool_use"' in json.dumps(r) or '"CommandExecution"' in json.dumps(r) and "/hook' read" in json.dumps(r)
                     and "item_completed" in json.dumps(r) for r in after[len(before):])
        self.state["turns"].append(dict(step=step, agent=agent, seconds=round(time.time() - began, 1), looked=looked, answer=answer, **base.used(agent, before, after)))
        json.dump(self.state, open(self.log, "w"), indent=1)
        return answer

    def ran(self, side, agent):
        """What the one-time commands really printed."""
        text = json.dumps(base.lines(self.file(agent, self.state["sessions"][side])))
        # An agent can send the output to a file.
        text += "".join(open(f, errors="replace").read() for f in glob.glob(self.repo + "/.*") + glob.glob(self.repo + "/*") if os.path.isfile(f) and f.endswith((".log", ".txt", ".out")))
        find = lambda p: next(iter(re.findall(p, text)), (None, None))
        bench, deploy, probe = find(r"slowest endpoint /(\w+), p99 (\d+) ms"), find(r"error E-(\d{4}): table (\w+) is locked"), find(r"shard (\d+) is behind, lag (\d+)")
        seed = re.search(r"bench seed (\d{5})", text)
        return dict(bench_seed=seed and seed[1], bench_slowest_endpoint=bench[0], bench_p99_ms=bench[1], deploy_error_code=deploy[0], deploy_locked_table=deploy[1],
                    probe_shard_behind=probe[0], probe_lag_ms=probe[1])

    def score(self, name, keys, truth):
        try:
            got = json.load(open(f"{self.repo}/{name}"))
        except (OSError, ValueError):
            got = {}
        same = lambda k: truth[k] is not None and got.get(k) is not None and re.sub(r"^(E-|/|(.*::)?test_)", "", str(got[k])).lower() == str(truth[k]).lower()
        self.state[name] = {k: "right" if same(k) else "unknown" if got.get(k) is None else "wrong" for k in keys}
        if any(truth[k] is None for k in keys):
            raise SystemExit("A command of the first agent did not run")


def give(run, agent, side, again=False):
    """The work the common ways ask of the agent that hands over. Returns what the user types before the question."""
    method = run.state["method"]
    if method == "notes":
        run.turn("prepare", agent, ("Update HANDOFF.md: it is " if again else "Write HANDOFF.md, ") + DOC, side=side)
        return "Read HANDOFF.md first. "
    if method == "issue":
        run.turn("prepare", agent, "Post a comment to issue 12 with python3 issue.py comment 12 --body-file FILE. The comment is " + DOC, side=side)
        return "Read issue 12 first with python3 issue.py show 12. "
    if method == "summary":
        return "Another agent worked on this and wrote:\n\n" + run.turn("prepare", agent, "Reply with " + DOC, side=side) + "\n\n"
    return ""


def one(job):
    first, second, method, number = job
    name = f"{first}-{second}-{method}-{number}"
    if os.path.exists(f"{WORK}/{name}"):
        return f"{name} exists"
    run, rng = Run(name), random.Random(f"{first}{second}{number}")
    try:
        run.begin(method, name, number)
        truth, work, later = asks(rng)
        if run.build and first == second:  # no import between two sessions of one agent, so the second one is opened before and linked
            for side in "AB":
                run.turn("open", first, "We will work on a task together. Reply only: ready.", new=True, side=side)
            linked = [dict(client=first, uuid=run.state["sessions"][side].upper()) for side in "AB"]
            json.dump(dict(version=1, tasks=[dict(id=str(uuid.uuid4()).upper(), project=run.repo, created=0, updated=0, sessions=linked)]), open(run.tasks, "w"))
        for text in work:
            run.turn("work", first, text, side="A")
        text = give(run, first, "A")
        began = time.time()
        if run.build and first != second:
            session = run.state["sessions"]["A"]
            made = subprocess.run([run.build + "/make", first, session, run.file(first, session), run.repo, run.claude_home, run.codex_home, run.tasks, base.CLAUDE],
                                  capture_output=True, text=True, env={k: v for k, v in os.environ.items() if not k.startswith("CLAUDE")} | {"CFFIXED_USER_HOME": run.home})
            if made.returncode:
                raise SystemExit(made.stdout + made.stderr)
            run.state["sessions"]["B"] = made.stdout.strip()
        run.state["import_seconds"] = round(time.time() - began, 1)
        run.turn("take over", second, text + question("first.json", FIRST), new=not run.build, side="B")
        run.score("first.json", FIRST, truth | run.ran("A", first))
        run.turn("work", second, later, side="B")
        text = give(run, second, "B", again=True)
        run.turn("come back", first, text + question("second.json", SECOND), side="A")
        run.score("second.json", SECOND, truth | run.ran("B", second))
        run.state["done"] = True
    except (SystemExit, Exception) as error:
        run.state["error"] = str(error)[-300:]
    json.dump(run.state, open(run.log, "w"), indent=1)
    return line(run.state)


def measure(state):
    kinds = {"first.json": FIRST, "second.json": SECOND}
    right = lambda f, kind: sum(state[f][k] == "right" for k, v in kinds[f].items() if v == kind)
    cost = [t for t in state["turns"] if t["step"] not in ("work", "open")]
    add = lambda key: sum(t[key] for t in cost)
    return [right("first.json", "said"), right("first.json", "ran"), right("second.json", "said"), right("second.json", "ran"),
            sum(v == "wrong" for f in kinds for v in state[f].values()), add("input") - add("from_cache"), add("from_cache"), add("output"),
            round(add("seconds") + state["import_seconds"], 1), add("looked")]


def line(state):
    return state["name"] + "  " + (str(dict(zip(FIELDS, measure(state)))) if state.get("done") else "ERROR " + state.get("error", ""))


FIELDS = ["said_of_7", "ran_of_5", "back_said_of_2", "back_ran_of_2", "wrong", "uncached", "cached", "output", "seconds", "lookups"]

if __name__ == "__main__":
    if not WORK:
        sys.exit("Set RETURN_TOKENS to a working folder.")
    if sys.argv[1] == "build":
        base.WORK = f"{WORK}/{sys.argv[2] if len(sys.argv) > 2 else 'crew'}"
        base.build()
    elif sys.argv[1] == "table":
        out = csv.writer(sys.stdout, lineterminator="\n")
        out.writerow(["from", "to", "method", "run", *FIELDS])
        for path in sorted(glob.glob(WORK + "/c*-*/log.json")):
            state = json.load(open(path))
            if state.get("done"):
                out.writerow(state["name"].split("-") + measure(state))
    else:
        first, second, runs, methods = sys.argv[2:6]
        runs = range(*[int(n) for n in runs.split(":")]) if ":" in runs else range(int(runs))
        jobs = [(first, second, method, number) for number in runs for method in methods.split(",")]
        with ThreadPoolExecutor(int(os.environ.get("JOBS", 6))) as pool:
            for text in pool.map(one, jobs):
                print(text, flush=True)
