# What does switching agents cost compared with a handoff note?

**Contextcrew lets you switch without writing a checkpoint for every turn.** In a replay of 32 switches between two linked sessions, the return hook delivered all 64 target strings using 4,456 tokens. Rereading a growing handoff file used 9,656. Sending just the latest carefully written note took only 552.

For frequent switches, use the hook to carry the conversation. Keep durable decisions and release approvals in the repo or issue tracker. For a short task with a good summary already available, that summary is the most compact option tested.

## What users actually do

These public discussions informed the workflows. They are examples from self-selected commenters, including tool authors. They cannot establish market share.

- [Switching accounts in Claude Code](https://www.reddit.com/r/ClaudeCode/comments/1wuavht/what_handoff_prompt_do_you_use_when_switching/) includes shared Markdown, issue plans with verification comments, and passing transcripts.
- [Handing off unfinished work](https://www.reddit.com/r/ClaudeAI/comments/1yubrew/how_do_you_hand_a_halffinished_agent_session_to_a/) highlights short notes with decisions, untested work and the next step. Check the current files before relying on any handoff.
- [Keeping handoffs small](https://www.reddit.com/r/ClaudeCode/comments/1x7j9zb/does_anyone_have_a_process_for_auto_handoff_to/) describes pruning notes and recovering detail from Git. [Using Claude and Codex together](https://www.reddit.com/r/OpenaiCodex/comments/1x2d2uu/how_to_use_codex_and_claude_together_efficiently/) also discusses shared instructions and copy/paste.

## Text delivered across all switches

Each column sums one run. Swapping the first receiver gave identical totals. All methods delivered 16/16 target strings in the short replay and 64/64 in the batch.

| What the receiver reads | 8 switches | 32 switches | What must stay current |
|---|---:|---:|---|
| Pasted summary of the latest exchange | 114 | 552 | One new note per switch |
| GitHub Issue, latest update only | 114 | 552 | Same note, retrieved selectively |
| Git, last three commit subjects | 303 | 1,605 | A descriptive commit each time |
| GitHub Issue, body and all comments | 507 | 9,056 | One entry per switch |
| Shared HANDOFF.md, all entries | 573 | 9,656 | One bullet per switch |
| Entire running transcript | 810 | 13,340 | A fresh export |
| **Contextcrew return hook** | **1,090** | **4,456** | Linked sessions and an enabled hook |

The hook includes instructions about how to treat prior messages, a source reference and the new exchange. That overhead dominates short exchanges. As the file grows, rereading every entry repeats earlier work. In the 32-switch fixture, cumulative hook tokens first fell below Markdown at switch 15 and the whole issue at 16. Pruning the file or fetching a single comment changes the comparison. The 53.9% reduction against full Markdown applies only to this 32-switch payload.

## Two ways to lose a detail

- **Late note.** On switch four the user changes expiry from 900s to 3600s. Delay the checkpoint by one turn and the note, file, Git and issue workflows miss both 3600s and retry_policy.py at the deadline (14/16). The transcript and hook carry both immediately (16/16). This deliberately tests a missed update. It says nothing about how often people forget. A disabled hook also cannot deliver an update.
- **Long answer.** Put 600 repetitive lines around the integration blocker in the fifth final answer. The [original hook](data/workflows-before.csv) passed 15/16 strings using 2,211 tokens. It clipped REDIS_URL. Collapsing consecutive numbered progress lines now retains 16/16 using 1,138 tokens. The transcript passes 16/16 using 22,410 tokens. All curated notes retain the blocker. This case uses text in the answer, not raw tool events.

## What the numbers mean

The [fixture](scripts/workflows.py) follows a webhook incident through reproduction, a revised timeout, a blocked test and a deployment hold. The batch repeats that pattern for four queues with distinct identifiers. Each switch has two new literal probes. A hit means the string is present in that delivery. The test does not check whether a model understands the correction, remembers older decisions or completes the task.

The [Swift replay](scripts/WorkflowReplay.swift) uses the app's Return.reply through its offline test fixtures at revision 0d1b061 plus the local progress filter. Both sessions already exist. The script writes local Markdown, uses a disposable Git repository with empty checkpoint commits and models issue bodies and comments in local JSON. No GitHub API calls, UI interactions or model requests occur. Every curated method gets the same hand-written notes with the probes deliberately preserved. Those notes could also be automated.

Counts use tiktoken 0.14.0 with o200k_base and a fixed replacement UUID. They exclude initial linking, writing summaries, file or API calls, system prompts, existing context, cache behavior, output tokens and human time. They measure delivered text only. **No billing or speed conclusion follows.**

For separate evidence from real model requests, the [desktop relay](desktop-relay.md) recorded 16/16 intermediate checks and 13/13 final fields in one sequence. An [earlier Codex comparison](data/codex-prompt-size-ab.csv) scored both the 14k prompt and a full notes file 6/6 under the original grading rubric. The file answer omitted one of two blockers. Neither experiment ranks the workflows above on task success.

## Reproduce

On macOS with Swift and Python 3.10+ in an environment with tiktoken==0.14.0, run from the repo root. The tokenizer may download its vocabulary on first use.

```sh
mkdir -p .build
sh benchmarks/scripts/workflows.sh > .build/replay.csv
diff -u benchmarks/data/workflows.csv .build/replay.csv
```

[Per-switch CSV](data/workflows.csv) includes both directions and the missed strings. Filter by scenario and first_receiver before summing by method.
