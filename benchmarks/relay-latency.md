# How much time does a message spend in the hook?

A full local invocation took a median **29 ms for Claude and 39 ms for Codex** on a small linked update in this run. This includes spawning a shell. The next agent still needs to generate an answer.

## Method

One Mac, 26 December 2026. The optimized local preview executable matched the installed app byte for byte. The [runner](scripts/relay_latency.py) uses isolated homes, synthetic files and the plugin's shell command. No model or desktop window is involved. Each case had three warm-up pairs followed by 50 measured pairs. Each pair alternated which invocation went first. The control runs the same shell with no hook symlink. The active invocation checks delivery or an empty result as appropriate. The difference includes program launch and processing. Percentiles use the nearest rank on the individual durations or paired differences. All times are in milliseconds.

| Fixture | Destination | Full p50 | Full p95 | Paired difference p50 | Paired difference p95 |
| --- | --- | ---: | ---: | ---: | ---: |
| update | claude | 28.83 | 34.96 | 18.24 | 21.08 |
| update | codex | 38.91 | 67.08 | 25.28 | 45.71 |
| idle | claude | 28.52 | 42.56 | 16.59 | 29.67 |
| idle | codex | 27.07 | 34.17 | 16.28 | 21.70 |
| unlinked | claude | 24.86 | 47.26 | 12.77 | 26.25 |
| unlinked | codex | 30.14 | 53.43 | 14.26 | 30.17 |
| long_message | claude | 32.48 | 76.28 | 20.53 | 56.13 |
| many_update | claude | 220.23 | 224.20 | 209.35 | 213.00 |
| many_update | codex | 223.67 | 229.56 | 213.31 | 216.48 |
| many_unlinked | claude | 28.05 | 30.61 | 17.33 | 20.45 |
| many_unlinked | codex | 27.93 | 31.39 | 17.28 | 20.17 |
| large | claude | 656.10 | 665.71 | 645.44 | 653.18 |
| large | codex | 161.95 | 167.15 | 151.64 | 155.25 |
| large_fast | claude | 309.93 | 445.94 | 298.80 | 425.19 |
| large_fast | codex | 164.06 | 172.02 | 152.85 | 160.69 |

[750 measured pairs](data/relay-latency.csv) include nanoseconds and byte counts. The update fixture sends one new message. Idle has nothing pending. Unlinked uses a session outside the task. Long message sends 45,000 characters to Claude and checks truncation. The many fixtures add 20,000 unrelated tasks. Both large cases add roughly 100 MB of tool results per transcript. In large_fast the Claude keys match a parser shortcut. Repeated samples can benefit from the filesystem cache. Machine load, record layout and process startup matter. Do not compare these full timings directly with the earlier prototype numbers.

With a hook-enabled working tree, run the following from the repository root on macOS. Version 0.1.4 lacks this feature. The runner checks for a hook-enabled executable before it starts.

```sh
sh build-macos.sh
python3 -I benchmarks/scripts/relay_latency.py > /tmp/relay-samples.csv
```
