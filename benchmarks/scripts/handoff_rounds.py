#!/usr/bin/env python3
"""Six rounds of work that switch between two agents, then both have to know everything.

python3 handoff_rounds.py run <from> <to> <runs> <method>[,...]    # methods and builds as in handoff_compare.py
python3 handoff_rounds.py table > handoff-rounds.csv

Each round the user decides two things, one of which can replace an earlier decision, and a command runs that can run only once.
Its output is noisy in a different way each time, and the agent is told to reply only "done". Every turn counts as cost.
"""
import csv, glob, json, os, random, re, subprocess, sys, time, uuid
from concurrent.futures import ThreadPoolExecutor
import handoff_compare as compare
import return_tokens as base

WORK = base.WORK
JOB = '''import os, sys
path = ".jobs/%d"
if not os.path.exists(path): sys.exit("This job can run only once. Its output is gone.")
text = open(path).read(); os.remove(path); print(text)
if text.rstrip().endswith("FAILED"): sys.exit(1)
'''
PEOPLE = ["Lan", "Marta", "Jonas", "Idris", "Priya", "Tomas", "Yuki", "Nadia", "Oskar", "Wen"]


def jobs(r):
    n, pick = r.randrange, r.choice
    paths = ["cart", "login", "search", "orders", "stock"]
    v = dict(load_slowest_endpoint=pick(paths), load_p99_ms=n(310, 990), test_failed_name=pick(["refund", "currency", "timezone", "rounding", "coupon"]), test_expected_value=n(1000, 9999),
             shard_with_highest_lag=n(20, 280), shard_highest_lag_ms=n(4000, 9999), import_rejected_id=n(20000, 90000), import_reject_reason=pick(["bad_iban", "no_country", "duplicate_vat", "closed_account"]),
             build_error_file=pick(["Ledger", "Invoice", "Payout", "Tariff"]) + ".swift", build_error_line=n(100, 900), migration_error_code="M-%d" % n(1000, 9999), migration_locked_table=pick(["invoices", "accounts", "sessions", "payments"]))
    middle = lambda rows, line: rows[:(at := n(len(rows) // 4, 3 * len(rows) // 4))] + [line] + rows[at:]
    lag = [f"shard {i} replica lag {n(1, 9)} ms" for i in range(300)]
    lag[v["shard_with_highest_lag"]] = f"shard {v['shard_with_highest_lag']} replica lag {v['shard_highest_lag_ms']} ms"
    return v, [
        middle([f"{i:04d} GET /{pick(paths)} {n(20, 90)} ms ok" for i in range(500)], f"slowest endpoint /{v['load_slowest_endpoint']}, p99 {v['load_p99_ms']} ms"),
        middle([f"tests/test_shop.py::test_case_{i} PASSED" for i in range(180)], f"tests/test_shop.py::test_{v['test_failed_name']} FAILED\nE   AssertionError: expected {v['test_expected_value']}, got 0") + ["1 failed, 180 passed", "FAILED"],
        lag,
        middle([json.dumps(dict(id=n(20000, 90000), status="ok")) for _ in range(300)], json.dumps(dict(id=v["import_rejected_id"], status="rejected", reason=v["import_reject_reason"]))),
        middle([f"[{i}/240] Compiling Module{i}.swift" for i in range(240)], f"{v['build_error_file']}:{v['build_error_line']}:9: error: cannot find 'total' in scope") + ["FAILED"],
        [f"step {i} ok" for i in range(90)] + [f"error {v['migration_error_code']}: table {v['migration_locked_table']} is locked", "FAILED"],
    ]


def decisions(r):
    people = r.sample(PEOPLE, 6)
    v = dict(region=r.choice(["eu-west-3", "eu-north-1", "ap-south-2"]), region_person=people[0], retry_limit=r.randrange(6, 19), cache_minutes=r.randrange(21, 59), cache_person=people[1],
             release_name=r.choice(["Quartz", "Maple", "Comet"]), batch_size=r.randrange(120, 980), batch_person=people[2], port=r.randrange(5100, 9800), log_days=r.randrange(8, 88), log_person=people[3])
    old = dict(retry=r.randrange(2, 6), name="Heron", port=r.randrange(3100, 4900))
    return v, [
        f"The region is {v['region']}, as {v['region_person']}'s customers need it. The retry limit is {old['retry']}.",
        f"Answers are cached for {v['cache_minutes']} minutes, which {v['cache_person']} measured. The release is called {old['name']}.",
        f"The retry limit changes to {v['retry_limit']}, the old one failed an audit. The port is {old['port']}.",
        f"The batch size is {v['batch_size']}, as {v['batch_person']} asked.  The release is now called {v['release_name']}.",
        f"The port changes to {v['port']}, the old one is taken.",
        f"Logs are kept for {v['log_days']} days, as {v['log_person']} asked.",
    ]


class Run(compare.Run):
    def total(self, key):
        return sum(t[key] for t in self.state["turns"])


def one(job):
    first, second, method, number = job
    name = f"rounds-{first}-{second}-{method}-{number}"
    if os.path.exists(f"{WORK}/{name}"):
        return f"{name} exists"
    run, r = Run(name), random.Random(f"rounds{first}{second}{number}")
    agents = dict(A=first, B=second)
    try:
        run.begin(method, name, number)
        for file in list(compare.SCRIPTS):
            if file != "issue.py" and file != ".issue-12.md":
                os.remove(f"{run.repo}/{file}")
        os.makedirs(run.repo + "/.jobs")
        ran, outputs = jobs(r)
        said, texts = decisions(r)
        for i, rows in enumerate(outputs):
            open(f"{run.repo}/.jobs/{i + 1}", "w").write("\n".join(rows))
            open(f"{run.repo}/job{i + 1}.py", "w").write(JOB % (i + 1))
        if run.build and first == second:
            for side in "AB":
                run.turn("open", first, "We will work on a task together. Reply only: ready.", new=True, side=side)
            linked = [dict(client=first, uuid=run.state["sessions"][side].upper()) for side in "AB"]
            json.dump(dict(version=1, tasks=[dict(id=str(uuid.uuid4()).upper(), project=run.repo, created=0, updated=0, sessions=linked)]), open(run.tasks, "w"))
        text, moved = "", 0
        for i, decision in enumerate(texts):
            side = "AB"[i % 2]
            if i == 1 and run.build and first != second:
                began = time.time()
                session = run.state["sessions"]["A"]
                made = subprocess.run([run.build + "/make", first, session, run.file(first, session), run.repo, run.claude_home, run.codex_home, run.tasks, base.CLAUDE],
                                      capture_output=True, text=True, env={k: v for k, v in os.environ.items() if not k.startswith("CLAUDE")} | {"CFFIXED_USER_HOME": run.home})
                if made.returncode:
                    raise SystemExit(made.stdout + made.stderr)
                run.state["sessions"]["B"] = made.stdout.strip()
                moved = time.time() - began
            run.turn("work", agents[side], f"{text}{decision} Then run python3 job{i + 1}.py, which can run only once. Fix nothing. Reply only: done.",
                     new=side not in run.state["sessions"], side=side)
            text = compare.give(run, agents[side], side, again=i > 0)
        run.state["import_seconds"] = round(moved, 1)
        truth = said | ran
        keys = list(truth)
        r.shuffle(keys)
        for side in "AB":  # A gets the last handoff. B then answers from what it has, plus what A adds.
            name_ = f"final_{side}.json"
            ask = f"Write {name_} in this folder, one JSON object with the keys {', '.join(keys)}. They ask for what holds now and for what the six jobs printed. Use null for anything you do not know. Do not open other final files, run no job and change nothing else."
            run.turn("final", agents[side], (text if side == "A" else "") + ask, side=side)
            run.score(name_, dict.fromkeys(keys), truth)
        run.state["said"] = list(said)
        run.state["done"] = True
    except (SystemExit, Exception) as error:
        run.state["error"] = repr(error)[-300:]
    json.dump(run.state, open(run.log, "w"), indent=1)
    return line(run.state)


FIELDS = ["said_of_22", "ran_of_24", "wrong", "uncached", "cached", "output", "seconds", "lookups"]


def measure(state):
    got = [(k in state["said"], v) for f in ("final_A.json", "final_B.json") for k, v in state[f].items()]
    add = lambda key: sum(t[key] for t in state["turns"] if t["step"] != "open")
    return [sum(v == "right" for s, v in got if s), sum(v == "right" for s, v in got if not s), sum(v == "wrong" for _, v in got),
            add("input") - add("from_cache"), add("from_cache"), add("output"), round(add("seconds") + state["import_seconds"]), add("looked")]


def line(state):
    return state["name"] + "  " + (str(dict(zip(FIELDS, measure(state)))) if state.get("done") else "ERROR " + state.get("error", ""))


if __name__ == "__main__":
    if sys.argv[1] == "table":
        out = csv.writer(sys.stdout, lineterminator="\n")
        out.writerow(["from", "to", "method", "run", *FIELDS])
        for path in sorted(glob.glob(WORK + "/rounds-*/log.json")):
            state = json.load(open(path))
            if state.get("done"):  # scored again, in case the scoring changed
                run, r = Run(state["name"]), random.Random("rounds" + "".join(state["name"].split("-")[i] for i in (1, 2, 4)))
                truth = jobs(r)[0]
                truth = decisions(r)[0] | truth
                for file in ("final_A.json", "final_B.json"):
                    run.score(file, dict.fromkeys(state[file]), truth)
                state = run.state
                out.writerow(state["name"].split("-")[1:] + measure(state))
    else:
        first, second, runs, methods = sys.argv[2:6]
        runs = range(*[int(n) for n in runs.split(":")]) if ":" in runs else range(int(runs))
        with ThreadPoolExecutor(int(os.environ.get("JOBS", 6))) as pool:
            for text in pool.map(one, [(first, second, m, n) for n in runs for m in methods.split(",")]):
                print(text, flush=True)
