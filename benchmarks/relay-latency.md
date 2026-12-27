# How long does a message wait for the plugin?

**About 20 ms, the same in both agents.** That is the time the plugin takes to hand over what is new when you send a message, including the start of a shell. The agent's answer comes on top and takes seconds.

| Case | Message typed in | Run 1 | Run 2 | Run 3 | Run 4 | Run 5 | Slowest 5%, run 5 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| One new message | Claude Code | 29 | 20 | 23 | 20 | 20 | 24 |
| One new message | Codex | 39 | 20 | 23 | 20 | 20 | 22 |
| Linked, nothing new | Claude Code | 29 | 20 | 22 | 18 | 19 | 23 |
| Linked, nothing new | Codex | 27 | 19 | 22 | 18 | 19 | 22 |
| Not linked | Claude Code | 25 | 16 | 19 | 15 | 15 | 18 |
| Not linked | Codex | 31 | 15 | 18 | 15 | 15 | 18 |
| One message of 45,000 characters | Claude Code | 33 | 23 | 25 | 23 | 23 | 27 |
| One new message, 20,000 other tasks saved | Claude Code | 220 | 172 | 180 | 168 | 171 | 183 |
| One new message, 20,000 other tasks saved | Codex | 224 | 173 | 184 | 170 | 171 | 176 |
| Not linked, 20,000 other tasks saved | Claude Code | 28 | 21 | 25 | 22 | 22 | 24 |
| Not linked, 20,000 other tasks saved | Codex | 28 | 21 | 24 | 22 | 22 | 24 |
| About 100 MB per conversation, usual file layout | Claude Code | 310 | 232 | 246 | 302 | 301 | 308 |
| About 100 MB per conversation, usual file layout | Codex | 164 | 125 | 133 | 127 | 127 | 131 |
| About 100 MB per conversation, other key order | Claude Code | 656 | 504 | 610 | 571 | 571 | 583 |
| About 100 MB per conversation, other key order | Codex | 162 | 128 | 144 | 127 | 127 | 131 |

Medians in milliseconds, 50 measurements per cell. "Slowest 5%" is the 95th percentile. Runs 1 to 3 used the preview of 26 December. Runs 4 and 5 used the program after the fixes in [E24](EXPERIMENTS.md).

## What the five runs show

- **Claude Code and Codex are equally fast.** Run 1 took place while the Mac was busy and showed 29 ms for Claude and 39 ms for Codex. An earlier version of this page gave that as the result. In all later runs, the two are within 1 ms of each other for a short message, so the difference was noise.
- **Absolute times depend on what else the Mac is doing.** The same program took up to twice as long in run 1 as in run 2. Other programs were running in run 3 too.
- **Long conversations cost more.** With 100 MB on both sides, it is 0.3 seconds in Claude Code. The fixes made this case slower: side by side on the same Mac, the preview took 0.23 seconds. The program now also checks that a record of Claude Code does not merely quote another one, and reads more of each line to do so. Ordinary messages did not get slower. Most real files are smaller: on this Mac, the median Claude file is 2.2 MB, and one in ten is over 36 MB.
- **The "other key order" rows are a worst case.** Contextcrew has a shortcut for the way Claude Code writes its files, and these rows bypass it. In the real files on this Mac, 99.96% of the bytes use the usual layout.

## Method

One Mac, 26 and 27 December 2026. Runs 1 to 3 used the same optimized program, byte for byte the one in the installed preview. Runs 4 and 5 used one later build. The [runner](scripts/relay_latency.py) uses made-up conversations in a private home folder and the plugin's own shell command. No model or desktop window is involved. Each case has three warm-up pairs and 50 measured pairs. A pair is one call with the plugin and one with only the shell, in alternating order. Repeated reads benefit from the file cache.

[All 3,750 pairs](data/relay-latency.csv) are published, with the time of the shell alone and the difference. Version 0.1.4 has no plugin, so you need the current source:

```sh
sh build-macos.sh
python3 -I benchmarks/scripts/relay_latency.py > /tmp/relay-samples.csv
```
