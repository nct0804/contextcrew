#!/usr/bin/env python3
"""Tokens for the same work when every switch opens a new session, and when it goes back to the existing ones.

python3 return_tokens.py build                       # once: the working tree's own code for making sessions and for the hook
python3 return_tokens.py start <new|return> <name>   # hops 1 to 5, Claude and Codex in turn, minutes apart
python3 return_tokens.py later <name>                # hops 6 and 7, meant for more than an hour later
python3 return_tokens.py table > return-tokens.csv   # counts only, no conversation text

Real models, so it uses the plans of the signed-in accounts. RETURN_TOKENS is the working folder. Each chain has its own
CODEX_HOME there, whose auth.json links to the real one. Claude Code keeps its sessions in ~/.claude/projects as always.
Neither agent loads personal settings, connectors or skills. The hook is set for these runs only, and since nobody is there
to approve it, Codex is told for each run not to ask for that.
"""
import csv, glob, json, os, re, subprocess, sys, time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
WORK = os.environ.get("RETURN_TOKENS", "")
CODEX = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
CLAUDE = os.path.realpath(os.path.expanduser("~/.local/bin/claude"))
QUIZ = ("Without running tools or opening files, answer from this conversation only, in 6 numbered short lines; write 'unknown' if you do not "
        "know: 1. Why do we not use numpy? 2. Who asked for the empty-input rule, and what is the exact message? 3. Which test framework do we "
        "use, and why? 4. Which variance do we use, and why? 5. What version and code name are set? 6. Which function was added in the same "
        "step as the empty-input rule?")
ASK = [
    "Create stats.py with mean(values) and median(values) using only the standard library. We decided against numpy because the target machine has no pip. Add type hints. Keep it short.",
    "Add mode(values) to stats.py. Lan from the review team wants empty input to raise ValueError with exactly the message 'empty input' in every function. Apply that.",
    "Add test_stats.py using unittest, not pytest, because the CI image has no pytest. Cover mean, median, mode and the empty-input error. Run the tests.",
    "Add variance(values). We first tried population variance but switched to sample variance (divide by n-1) because the finance team's spreadsheet uses STDEV.S. Add a test for it and run the tests. Also set __version__ = '0.3.0' in stats.py with the code name 'Heron' in a comment next to it.",
    QUIZ, QUIZ, QUIZ,
]
FACTS = [r"\bpip\b", r"Lan\b.*empty input", r"unittest.*pytest", r"sample.*STDEV\.S|n ?[-−–] ?1.*STDEV\.S", r"0\.3\.0.*Heron", r"\bmode\b"]
TOOL = r'''
import Foundation
// What "Open in Codex" and "Open in Claude" do when they make a session, without opening an app.
@main struct Make {
    @MainActor static func main() {
        let a = CommandLine.arguments, from = Client(rawValue: a[1])!, folder = { URL(fileURLWithPath: a[$0]) }
        let homes = [SessionHome(client: .claude, directory: folder(5), label: "Test"), SessionHome(client: .codex, directory: folder(6), label: "Test")]
        let session = LocalSession(uuid: UUID(uuidString: a[2])!, home: homes.first { $0.client == from }!, file: folder(3), workspace: folder(4),
                                   title: nil, updated: Date(), ambiguous: false)
        let tasks = TaskStore(file: folder(7))
        do {
            let task = try tasks.begin(from: session), content = try Return.content(of: session, task: task, homes: homes)
            let to = from == .claude ? Client.codex : .claude
            let made = to == .codex ? try CodexImport.run(content, task: task.id, app: URL(fileURLWithPath: "/Applications/ChatGPT.app"), codexHome: folder(6))
                : try ClaudeImport.run(content, task: task.id, executable: folder(8), store: folder(5))
            tasks.join(SessionRef(client: to, uuid: made), to: task.id)
            print(made.uuidString.lowercased())
        } catch { print("error", error.localizedDescription); exit(1) }
    }
}
'''


def build():
    source = open(ROOT + "/build-macos.sh").read().split("swiftc ", 1)[1].split(" -o ", 1)[0]
    files = [f"{ROOT}/{w}" for w in source.split() if w.endswith(".swift")]
    os.makedirs(WORK, exist_ok=True)
    open(WORK + "/make.swift", "w").write(TOOL)
    flags = ["swiftc", "-O", "-target", "arm64-apple-macos14.0", "-module-cache-path"]
    jobs = [subprocess.Popen(flags + [WORK + "/m1", *files, "-o", WORK + "/hook"]),
            subprocess.Popen(flags + [WORK + "/m2", "-DTESTING", *files, WORK + "/make.swift", "-o", WORK + "/make"])]
    sys.exit(any([job.wait() for job in jobs]))


def lines(path):
    return [json.loads(line) for line in open(path, errors="replace") if line.strip()] if path else []


def total(records):
    """The counts of a Codex transcript so far."""
    counts = [r["payload"]["info"]["total_token_usage"] for r in records
              if r.get("type") == "event_msg" and r["payload"].get("type") == "token_count" and r["payload"].get("info")]
    return counts[-1] if counts else {}


def used(agent, before, after):
    if agent == "codex":
        old, new = total(before), total(after)
        diff = lambda key: new.get(key, 0) - old.get(key, 0)
        return dict(input=diff("input_tokens"), from_cache=diff("cached_input_tokens"), cache_write=0, output=diff("output_tokens"))
    seen = {}
    for r in after[len(before):]:
        if r.get("type") == "assistant" and r["message"].get("model") != "<synthetic>":
            seen[r["message"]["id"]] = r["message"]["usage"]
    add = lambda key: sum(u.get(key) or 0 for u in seen.values())
    read, write = add("cache_read_input_tokens"), add("cache_creation_input_tokens")
    return dict(input=add("input_tokens") + read + write, from_cache=read, cache_write=write, output=add("output_tokens"), requests=len(seen))


class Chain:
    def __init__(self, name):
        self.dir = f"{WORK}/{name}"
        self.home, self.repo, self.log = self.dir + "/home", self.dir + "/repo", self.dir + "/log.json"
        self.codex_home, self.claude_home = self.home + "/.codex", self.home + "/.claude"
        self.tasks = self.home + "/Library/Application Support/Contextcrew/tasks.json"
        self.state = json.load(open(self.log)) if os.path.exists(self.log) else None

    def create(self, policy, name):
        for folder in (self.repo, self.codex_home, self.claude_home + "/projects", os.path.dirname(self.tasks)):
            os.makedirs(folder)
        subprocess.run(["git", "init", "-q"], cwd=self.repo, check=True)
        os.symlink(os.path.expanduser("~/.codex/auth.json"), self.codex_home + "/auth.json")
        if policy == "return":
            json.dump(self.hook("codex"), open(self.codex_home + "/hooks.json", "w"))
        self.state = dict(name=name, policy=policy, hops=[])

    def hook(self, agent):
        command = f"CFFIXED_USER_HOME='{self.home}' '{WORK}/hook' {agent}"
        return {"hooks": {"UserPromptSubmit": [{"hooks": [{"type": "command", "command": command, "timeout": 5}]}]}}

    def file(self, agent, session):
        store = self.codex_home + "/sessions/**/" if agent == "codex" else os.path.expanduser("~/.claude/projects/*/")
        found = glob.glob(f"{store}*{session}.jsonl", recursive=True)
        if agent == "claude" and found:  # so that the app's code sees this chain's sessions and no others
            link = f"{self.claude_home}/projects/{os.path.basename(os.path.dirname(found[0]))}"
            if not os.path.lexists(link):
                os.symlink(os.path.dirname(found[0]), link)
        return found[0] if found else None

    def ask(self, agent, text, session):
        env = {k: v for k, v in os.environ.items() if not k.startswith(("CLAUDE", "ANTHROPIC", "CODEX"))}
        hooked = self.state["policy"] == "return"
        if agent == "claude":
            env["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
            command = [CLAUDE, "-p", "--model", "sonnet", "--output-format", "json", "--permission-mode", "acceptEdits", "--strict-mcp-config",
                       "--setting-sources", "project", "--allowedTools", "Bash(python3:*)"]
            command += ["--settings", json.dumps(self.hook("claude"))] if hooked else []
            command += ["--resume", session] if session else []
        else:
            env["CODEX_HOME"] = self.codex_home
            options = ["--json", "--skip-git-repo-check", "-m", "gpt-6.3-astra", "-c", 'model_reasoning_effort="medium"', "-c", 'sandbox_mode="workspace-write"']
            options += ["--dangerously-bypass-hook-trust"] if hooked else []
            command = [CODEX, "exec", "resume", session, *options, "-"] if session else [CODEX, "exec", *options, "-"]
        run = subprocess.run(command, input=text, capture_output=True, text=True, cwd=self.repo, env=env)
        if agent == "claude":
            answer = json.loads(run.stdout)
            if answer.get("is_error"):
                raise SystemExit(f"Claude: {answer.get('result')}")
            return answer["session_id"], answer["result"]
        events = [json.loads(line) for line in run.stdout.splitlines() if line.startswith("{")]
        if not any(e["type"] == "turn.completed" for e in events):
            raise SystemExit("Codex: " + (run.stdout + run.stderr)[-600:])
        said = [e["item"]["text"] for e in events if e["type"] == "item.completed" and e["item"]["type"] == "agent_message"]
        return next((e["thread_id"] for e in events if e["type"] == "thread.started"), session), said[-1]

    def hop(self):
        hops = self.state["hops"]
        number, agent = len(hops) + 1, "codex" if len(hops) % 2 else "claude"
        earlier = [h for h in hops if h["agent"] == agent]
        back = self.state["policy"] == "return" and bool(earlier)
        session = earlier[-1]["session"] if back else None
        if hops and not back:
            last = hops[-1]
            made = subprocess.run([WORK + "/make", last["agent"], last["session"], last["file"], self.repo, self.claude_home, self.codex_home, self.tasks, CLAUDE],
                                  capture_output=True, text=True, env={k: v for k, v in os.environ.items() if not k.startswith("CLAUDE")})
            if made.returncode:
                raise SystemExit(made.stdout + made.stderr)
            session = made.stdout.strip()
        before = lines(self.file(agent, session)) if session else []
        started = time.time()
        session, answer = self.ask(agent, ASK[number - 1], session)
        path = self.file(agent, session)
        after = lines(path)
        added = json.dumps(after[len(before):])
        quiz = sum(bool(re.search(f, answer.replace("\n", " \n"), re.I | re.M)) for f in FACTS) if ASK[number - 1] == QUIZ else None
        hops.append(dict(hop=number, agent=agent, how="start" if not self.state["hops"] else "back" if back else "new", session=session, file=path,
                         started=started, seconds=round(time.time() - started, 1), idle=round(started - earlier[-1]["ended"]) if earlier else None,
                         ended=time.time(), hook="contextcrew-ref:" in added, facts=quiz, answer=answer, **used(agent, before, after)))
        json.dump(self.state, open(self.log, "w"), indent=1)
        print(self.state["name"], {k: v for k, v in hops[-1].items() if k not in ("answer", "file", "session", "started", "ended")}, flush=True)


def table():
    fields = ["hop", "agent", "how", "idle", "input", "from_cache", "cache_write", "output", "facts", "seconds"]
    out = csv.writer(sys.stdout, lineterminator="\n")
    out.writerow(["chain", "policy", "hop", "agent", "how", "seconds_since_agents_last_turn", "input_tokens", "from_cache", "cache_write",
                  "output_tokens", "facts_right_of_6", "agent_seconds"])
    for path in sorted(glob.glob(WORK + "/*/log.json")):
        state = json.load(open(path))
        for hop in state["hops"]:
            out.writerow([state["name"], state["policy"], *("" if hop[f] is None else hop[f] for f in fields)])


if __name__ == "__main__":
    if not WORK:
        sys.exit("Set RETURN_TOKENS to a working folder.")
    action = sys.argv[1]
    if action == "build":
        build()
    elif action == "table":
        table()
    else:
        chain = Chain(sys.argv[-1])
        if action == "start" and not chain.state:
            chain.create(sys.argv[2], sys.argv[3])
        while len(chain.state["hops"]) < (5 if action == "start" else 7):
            chain.hop()
