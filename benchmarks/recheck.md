# What we measured again on 26 December 2026

One Mac, one local history. These are new samples unless marked as a recheck of stored results. None of the surveys isolates the effect of turning on the plugin.

## Local history

| What we counted | Sample | Median | p90 |
| --- | ---: | ---: | ---: |
| Claude first context, plain | 222 | 94,664 | 139,642 |
| Claude first context, handoff | 8 | 77,930 | 141,369 |
| Claude context on return after >3 h | 119 | 234,565 | 632,728 |
| Claude tokens written to cache on those returns | 119 | 206,921 | 588,069 |
| Codex first nonzero input, plain | 70 | 29,846 | 31,025 |
| Codex first nonzero input, handoff | 7 | 26,505 | 31,491 |
| Claude conversation text, characters | 83 | 71,431 | 212,931 |
| Claude tool payloads, characters | 83 | 626,788 | 1,604,099 |
| Claude last context, tokens | 83 | 241,827 | 610,413 |

The first six rows come from [token-snapshot.json](data/token-snapshot.json). The last three cover Claude files with at least ten user text blocks. Tool output can dominate the file even when the visible conversation is short. Contextcrew excludes tool output from linked updates. These medians are from different sessions with different workloads. Subtracting them does **not** measure token savings.

Run the four [read-only scripts](README.md#reproduce-on-your-own-sessions) on your own history. They sample local JSONL files, not a census of all chats and not necessarily unique conversations. The p90 index is floor(0.9 × count), counting from zero. The Codex baseline now checks session metadata for subagents and takes the first positive input count, skipping zero-token imports. A task reference quoted later in the chat no longer changes its classification. The handoff survey stops counting imported user text at the import boundary. It found 10 imports and one pasted handoff, three imports without a measured first turn. This survey uses a different filter from the first-request baseline. Run `python3 benchmarks/scripts/test_transcript_metrics.py` for the regression cases.

The [account survey](scripts/account_switches.py) found 13 eligible Codex files. Six had overlapping weekly reset windows consistent with switching accounts (21 changes), four with returning to a previous account. Eligibility changes as files get new headers, move or become compressed. These are inferences, not authenticated identities. They do not test switching accounts while using the new hook.

## Process sample

The running preview accumulated 0.22 seconds of CPU time over 72.004 seconds, about **0.31% of one core**. Peak sampled resident memory was **102 MiB**. [37 samples](data/process-sample.csv) at two-second intervals using `ps -p PID -o time=,rss=` cover only the menu app. Normal background activity was allowed. The window state was not controlled. Resident size is not the memory footprint used in E18. Neither this run nor E18 includes every child process. Do not compare the two as a release speedup.

## Rechecking earlier work

We recomputed input, cached input and output from 20 saved runs (8 prompt-size variants, 8 ordered prompt/import trials and 4 waiting tests). They agree with [E10](data/codex-prompt-size-ab.csv) and [E14–15](data/codex-first-turn-repeats.csv). We also checked [15 saved hops](data/pingpong-chains.csv) against the three E16 logs, including Claude cache reads and writes. For the Codex return in B4, subtract B2 from the cumulative totals: 161,265 − 78,096 = 83,169 input and 142,353 − 61,021 = 81,332 cached. That leaves 1,837 uncached input tokens.

This is an arithmetic audit, not a new model run or a regrade. The private source tasks were not resubmitted. Earlier price estimates, cache expiry tests, account changes, import experiments and interface tests retain their original dates. An old prompt, model or account state cannot be recreated from totals. No claim about present-day billing follows from this audit.

## 800 synthetic sessions, six paired runs

| Median elapsed time | 0.1.4 | Preview |
| --- | ---: | ---: |
| First list scan per process | 488 ms | 513.5 ms |
| Unchanged refresh | 43.5 ms | 54 ms |
| Slowest individual handoff extraction in each run | 1,318.5 ms | 796 ms |

The slowest extraction took about 40% less time. The first scan took 25.5 ms longer and the refresh took 10.5 ms longer. Neither scan includes drawing the menu. Extraction stops before launching an agent or contacting a model.

[All 12 measurements](data/scan-comparison.csv) are in execution order. Each pair alternated which build went first. Both versions used the same Swift compiler with optimization and the testing flag, a fresh process for each run, one unchanged synthetic home and a shared filesystem cache. For each of 400 conversation pairs in one workspace, we generated one Claude log and one Codex log. One pair contained 6,000 turns each with 8,000 characters of padding per record in Claude and per tool result in Codex. The rest had 2–30 turns. Each process scanned twice, then extracted handoffs in UUID order. All six pairs returned byte-identical lists of IDs, titles, flags, requests and messages. That checks compatibility for this fixture only. It does not test the new hook or prove all real histories are identical.
