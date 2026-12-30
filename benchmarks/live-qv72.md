# Can the next agent finish a Python task?

29 December 2026 · One Mac · [Per-request measurements](data/live-qv72.csv)

**Native import and copying the complete short transcript both preserved all ten fields in four of four continuations.** The 36 CLI continuations all produced a function that passed eleven behavioral checks. The main difference was whether the receiver could identify the decision owner. A native import avoided a summary call but had zero cache reads on both Codex runs.

## Receiving a handoff

Means over two trials per cell, rounded. Time includes retrieval or import and the complete CLI invocation. Add summary generation separately when applicable. Cached and uncached are input tokens per receiving turn. Cache writes are included in uncached. Each score is the sum of two ten-field answers.

| Handoff | Claude s | Cached | Uncached | Fields | Codex s | Cached | Uncached | Fields |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Native Contextcrew | 5.00 | 2,357 | 1,124 | 20 | 8.69 | 0 | 18,485 | 20 |
| Whole short transcript | 3.99 | 2,778 | 423 | 20 | 7.38 | 9,344 | 10,340 | 20 |
| Pasted summary | 3.78 | 1,917 | 1,289 | 20 | 7.14 | 13,696 | 6,004 | 18 |
| Local Markdown | 3.69 | 2,357 | 834 | 20 | 6.42 | 9,344 | 10,360 | 18 |
| Git commit message | 3.44 | 2,357 | 828 | 20 | 7.09 | 9,344 | 10,357 | 18 |
| Issue body + comment, local | 4.55 | 2,357 | 846 | 20 | 8.40 | 9,344 | 10,367 | 18 |
| Latest comment, local | 4.12 | 2,357 | 828 | 20 | 6.51 | 9,344 | 10,356 | 18 |
| GitHub body + comment, live | 5.07 | 2,799 | 424 | 20 | 13.12 | 9,344 | 10,338 | 20 |
| GitHub latest, live | 4.77 | 3,182 | 2 | 20 | 9.84 | 9,344 | 10,327 | 20 |

The first seven rows pass material from the opposite agent. For the live GitHub control, both receivers got the same Codex summary from a private test issue, with a stale 90s cap in the body. The API reads took 1,135 and 961 ms for body plus comments and 606 and 926 ms for a known comment ID. Each fetch was shared by both receivers. The issue was created and closed in Firefox after API write access returned 403. The read API confirmed closure and one comment. Browser writing time is excluded. No repo files were published.

The Claude summaries said Mai rejected jitter without explicitly labeling her as owner. Codex returned null for owner in all ten corresponding runs. The Codex summary explicitly called her owner. Switching to that summary restored the field even for Codex. The source wording and method are confounded. This cannot establish a GitHub quality advantage.

## What it costs to write a note

Each sender was explicitly asked to write a handoff in under 85 words before seeing the questions. Its second summary used the same conversation and could see the first. Each summary was reused across formats. Charge one generation only when a new note is needed.

| Sender | Wall s | Cache reads | Cache writes | Other input | Output | List USD |
|---|---:|---:|---:|---:|---:|---:|
| Claude 1 | 2.642 | 3,047 | 55 | 4 | 206 | 0.0025927 |
| Claude 2 | 2.544 | 3,102 | 257 | 4 | 209 | 0.0034362 |
| Codex 1 | 6.436 | 19,585 | 0 | 45 | 109 | unavailable |
| Codex 2 | 5.902 | 19,627 | 0 | 149 | 94 | unavailable |

Claude reports cumulative list cost on resume. Subtract the previous total. Codex CLI resume usage also accumulated, so the auditor reads per-turn usage from the source transcript. No verified Codex dollar rate was available. List price does not establish a subscription charge.

Adding the mean sender time to receiver time gives **9.86 s for Markdown into Claude and 9.01 s into Codex**, versus 5.00 and 8.69 s for native import. These are sums of separate measurements. A ready-made note avoids the entire generation step. The small Codex difference is too noisy to rank.

## Protocol and limits

- Claude Code 2.1.347 resolved sonnet to claude-sonnet-5-5. The Codex executable bundled in ChatGPT used gpt-6.3-astra medium. Compare methods within each model. These are real signed-in calls with a synthetic task, outside the ordinary personal plugin setup. No model was instructed to use tools.
- The [runner](scripts/live_compare.py) holds the seed, generation prompt and question. A local helper reads Markdown and Git and supplies the material. The transcript contains one request and READY. CLI time includes startup. Manual copy time, window switching and user deliberation were not measured.
- The installed executable matched the visible-history worktree build, SHA-256 b4f46afa326051cba00acbc507bb5d7bdabe15593e3a66420481d45b54c965b5. The [existing Swift helper](scripts/return_tokens.py) was compiled against that worktree to call Return.content and native importers. It used private task stores. The measurements cover first imports, not a series of linked returns through the menu.
- Reversed order on the second pass. A filename collision skipped paste in the original sequence. Both paste trials ran afterward. A second Codex import was already held by an active writer on two CLI attempts. The real Desktop thread answered separately in 33.232 s from task start to completion, with 24,791 uncached input, zero cached, 89 output and 10/10 fields. Its environment differs. The second successful CLI trial used a fresh import of the original READY exchange (run 3). Failed attempts and Desktop are excluded from the table. The timing is conditional on successful delivery.
- The [auditor](scripts/score_live.py) tolerates Markdown fences, checks ten fields including the delay vector and matches the entire function AST to reviewed implementations. It tests attempts 0–6, 12, 100, −1 and −9, including exact exception type and text. This does not test repository edits, scalability at extreme exponents or realistic long-running project success.
- For replication, use a fresh private directory and the two seed calls, followed by prepare with the compiled Make helper for each sender, then compare for each receiver. Run score_live.py from that directory. The private GitHub control and Desktop recovery were separate. Logs stay local. Model calls use account quota and create real sessions.

## The return path

The hook records a range reference even if the body is clipped. Return.news determines what is new. Return.text passes the text to HandoffPrompt.excerpts with a 9,000-unit budget, where the newest answer gets up to 5,500 UTF-16 units. The middle of a repetitive reply can therefore disappear permanently from subsequent deltas. Explicit full history still has the source.

The candidate collapses runs of at least six consecutive numbered lines with matching text around the counter, retaining both endpoints and an omission mark. It only considers assistant replies over 5,500 units and at most 512,000 UTF-8 bytes. User messages and stored transcripts stay intact. The [replay](workflows.md) now carries the missing blocker with 186 instead of 1,259 payload tokens on the affected switch. Irregular logs, prose and very large replies can still lose information.

In a separate [eight-call check](data/progress-live.csv), both real models answered UNKNOWN twice with the installed hook and REDIS_URL twice with the candidate. The [runner](scripts/live_progress.py) feeds synthetic transcripts to each executable via a private hook symlink, then submits the returned text and the same question as a user prompt. Order was AB then BA. It measures the usefulness of the returned text, not plugin activation. Claude input fell from 5,197 to 3,174. Codex input varied between 16,829 and 20,764 on the original and was 19,691 on the candidate. No consistent total input saving across clients was established.

[Installed](data/qv72-hook-before.csv) and [candidate](data/qv72-hook-after.csv) timings cover 12 pairs per case and destination with three warmups. Median update time including shell was 29.78/28.43 ms for Claude/Codex then 27.41/27.34 ms. At 20,000 tasks it was 219/228 then 221/225 ms. With 100 MB per transcript in the large fixture it was 740/166 then 749/167 ms. Separate runs and different packaging preclude a speedup claim. The optimization targets information loss.

## Engineering priorities

1. **Keep the native transcript, index missing spans locally.** [Context Mode](https://github.com/mksglu/context-mode) 2.2.25 uses a bounded state snapshot, pointers and two FTS5 indexes for words and substrings. Its [continuity test](https://github.com/mksglu/context-mode/tree/v2.2.25/bench/e-continuity) measures bytes. Contextcrew already excludes raw tool output. Start with offsets into the original messages and an explicit retrieval action for clipped text. Scope by task, profile, session and revision. Invalidate on rewind, replacement or deletion. Keep sensitive content out of global indexes and never depend on the plugin’s private database.
2. **Reduce synchronous work.** TaskStore.read decodes all tasks on a linked hit. Build a session-to-task lookup in the app on save, with atomic generation checks and a fallback to the authoritative file. Keep transcript offsets for incremental reads. Measure stale-index recovery and the large fixture before shipping. Avoid embedding inference or another process on every prompt.
3. **Filter narrowly.** [RTK](https://github.com/rtk-ai/rtk/blob/develop/docs/usage/FEATURES.md) illustrates log deduplication and fallback when a filter cannot help. Preserve raw content, explicitly mark gaps and test changed lines. [QMD](https://github.com/tobi/qmd) adds semantic retrieval and reranking. Consider that only if lexical retrieval misses paraphrases in a held-out corpus.
4. **Preserve provenance and approvals.** A compact checkpoint should distinguish a decision owner from a speaker, superseded values from active ones, and an approval requirement from actual approval. Use issue links for team auditability. Require an explicit action before exporting any private conversation. Run a longer matched repo task with real edits, a stale working tree, failed tests and an unavailable source before claiming replacement.
