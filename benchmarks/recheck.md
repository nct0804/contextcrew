# What we measured again on 26 and 27 December 2026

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

The [account survey](scripts/account_switches.py) is **not stable enough to quote**. Two runs a few hours apart gave 13 conversations with 21 changes of account, 4 of them with a return, then 15 conversations with 18 changes and 3 with a return. It infers the account from the reset time of the weekly limit, and files come and go as Codex rewrites or compresses them. It shows that conversations continue under another account. It does not count reliably how often.

## Processor use with the window closed

| What was measured | Time | One core |
| --- | ---: | ---: |
| Installed preview, in daily use | 12.5 hours | 0.31% |
| Installed preview, sampled every 2 s | 72 s | 0.31% |
| Fresh copy of 0.1.4, 800 made-up conversations | 64 s | 0.01–0.03% |
| Fresh copy of the preview, same conversations | 64 s | 0.01–0.03% |

In those fresh copies, the new feature adds nothing measurable. But **the installed preview used about ten times more**. It worked in short bursts about every 30 seconds, and a recording of them showed it redrawing the list of conversations although the window was closed.

**We found the fault and fixed it (27 December).** macOS keeps the contents of the closed window. If the list of conversations was the last thing you looked at, a timer went on redrawing it every 30 seconds. The fresh copies above did not show it. These three do. Each was closed on the list of the same 800 conversations and then left alone, once per version. The last two differ only in the fixes:

| 64 seconds with the window closed | Redraws of the list | Processor time | One core |
| --- | ---: | ---: | ---: |
| 0.1.4 | 2 | 83 ms | 0.13% |
| Preview, before the fixes | 2 | 98 ms | 0.15% |
| Preview, after the fixes | 0 | 7 ms | 0.01% |

The installed app has not been measured again with the fix.

The 72-second sample is in [process-sample.csv](data/process-sample.csv). It covers the menu app only, and `ps` showed up to 102 MB of resident memory, which is a different measure from the one in E18. The figure for 12.5 hours is the total processor time divided by the running time, so it includes the times the window was open. The fresh copies were measured with a private test program.

## Rechecking earlier work

We recomputed input, cached input and output from 20 saved runs (8 prompt-size variants, 8 ordered prompt/import trials and 4 waiting tests). They agree with [E10](data/codex-prompt-size-ab.csv) and [E14–15](data/codex-first-turn-repeats.csv). We also checked [15 saved hops](data/pingpong-chains.csv) against the three E16 logs, including Claude cache reads and writes. For the Codex return in B4, subtract B2 from the cumulative totals: 161,265 − 78,096 = 83,169 input and 142,353 − 61,021 = 81,332 cached. That leaves 1,837 uncached input tokens.

This is an arithmetic audit, not a new model run or a regrade. The private source tasks were not resubmitted. Earlier price estimates, cache expiry tests, account changes, import experiments and interface tests retain their original dates. An old prompt, model or account state cannot be recreated from totals. No claim about present-day billing follows from this audit.

## 800 made-up conversations, 14 paired runs

| Median | 0.1.4 | Current code | Change within pairs |
| --- | ---: | ---: | --- |
| First scan of the list | 360 ms | 377 ms | 16 ms slower, in 14 of 14 |
| Refresh with nothing new | 31 ms | 31 ms | the same (0.5 ms faster) |
| Preparing the slowest handoff | 958 ms | 634 ms | 325 ms faster, in 14 of 14 |

Both versions gave exactly the same titles, requests and messages in every run. Drawing the window is not included.

On 26 December, the refresh took 40 ms instead of 33. Reading the names of the Codex files was slow, and that is fixed. The slowest handoff took 588 ms then. It is a little slower now because the program checks more of what it reads. [These 28 measurements](data/scan-comparison.csv) replace the earlier ones. To repeat them:

```sh
python3 -I benchmarks/scripts/scan_compare.py v0.1.4 14 > /tmp/scan.csv
```

There are 400 conversations per agent with 2 to 30 turns, except one of each with 6,000 turns and 8,000 characters of padding per message or tool result. This checks these conversations only. It does not prove that all real histories come out the same.
