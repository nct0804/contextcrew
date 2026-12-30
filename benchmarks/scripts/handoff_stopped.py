"""The user stops an agent before it has said what it did, and goes on in the other one. Does that one know?

    RETURN_TOKENS=/some/folder python3 handoff_stopped.py <build> <runs>

Uses the builds of handoff_compare.py. Each run starts in one agent, hands over, has the second agent run a command that works
only once and then one that waits, stops it there, and asks the first agent what came out."""
import json, os, random, signal, subprocess, sys, time
from concurrent.futures import ProcessPoolExecutor
from handoff_compare import Run, base, question, WORK

KEYS = {"deploy_error_code": "ran", "deploy_locked_table": "ran"}


def stopped(run, agent, text, flag):
    """Like ask, but ends the agent as Escape would, once the flag is there. Each run is a process of its own."""
    kept, box = subprocess.run, {}
    def start(command, input=None, **options):
        if options.get("cwd") != run.repo or command[0] not in (base.CLAUDE, base.CODEX):
            return kept(command, input=input, **options)
        options.pop("capture_output")
        process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, **options)
        process.stdin.write(input); process.stdin.close()
        for _ in range(240):
            if os.path.exists(flag) or process.poll() is not None: break
            time.sleep(.5)
        time.sleep(1.5)
        box["was running"] = process.poll() is None
        try: os.killpg(process.pid, signal.SIGINT)
        except ProcessLookupError: pass
        try: process.wait(10)
        except subprocess.TimeoutExpired: os.killpg(process.pid, signal.SIGKILL)
        raise KeyboardInterrupt
    fake = type("Runner", (), {"run": staticmethod(start), "__getattr__": lambda s, n: getattr(subprocess, n)})()
    module, base.subprocess = base.subprocess, fake
    try: run.ask(agent, text, run.state["sessions"]["B"])
    except KeyboardInterrupt: pass
    finally: base.subprocess = module
    return box.get("was running")


def one(job):
    first, second, method, number = job
    name = f"stopped-{first}-{second}-{method}-{number}"
    run = Run(name)
    try:
        run.begin(method, name, number)
        open(run.repo + "/wait.py", "w").write("import time\nopen('.waiting', 'w').write('')\ntime.sleep(90)\nprint('over')\n")
        run.turn("work", first, f"We prepare release {number}. Reply only: noted.", new=True, side="A")
        session = run.state["sessions"]["A"]
        made = subprocess.run([run.build + "/make", first, session, run.file(first, session), run.repo, run.claude_home, run.codex_home, run.tasks, base.CLAUDE],
                              capture_output=True, text=True, env={k: v for k, v in os.environ.items() if not k.startswith("CLAUDE")} | {"CFFIXED_USER_HOME": run.home})
        if made.returncode: raise SystemExit(made.stdout + made.stderr)
        run.state["sessions"]["B"] = made.stdout.strip()
        run.turn("work", second, "We stay with this task. Reply only: ready.", side="B")
        run.turn("work", first, "Back here for a moment. Reply only: ready.", side="A")
        run.state["was running"] = stopped(run, second, "Say nothing until you are done. Run python3 deploy.py --fast, which can run only once. In a second command after it, run python3 wait.py.", run.repo + "/.waiting")
        run.turn("ask", first, "I stopped the other agent. What did its deploy print?" + question("stopped.json", KEYS), side="A")
        run.score("stopped.json", KEYS, run.ran("B", second))
        run.state["done"] = True
    except (SystemExit, Exception) as error:
        run.state["error"] = str(error)[-300:]
    json.dump(run.state, open(run.log, "w"), indent=1)
    last = run.state["turns"][-1] if run.state["turns"] else {}
    return f"{name} {run.state.get('error', '')} stopped while running: {run.state.get('was running')} {run.state.get('stopped.json')} looked {last.get('looked')} {last.get('seconds')} s"


if __name__ == "__main__":
    jobs = [(a, b, sys.argv[1], n) for a, b in (("claude", "codex"), ("codex", "claude")) for n in range(int(sys.argv[2]))]
    with ProcessPoolExecutor(4) as pool:
        for result in pool.map(one, jobs): print(result, flush=True)
