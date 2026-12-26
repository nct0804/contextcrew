# NOVA-9 desktop relay

Two desktop sessions exchanged one initial import and eight updates. **All 16 intermediate recall checks and all 13 final table fields matched the user’s statements.** The ten live requests processed **828,341 tokens**, including 659,784 input tokens read from cache. These counts cover the full requests, including each agent’s existing context.

## What changed on return

Claude started the conversation. Codex received a copy of that exchange before its first live request. The user then alternated between the same sessions four more times each. Each return received just the previous user message and final answer, plus a short wrapper and reference.

| Scope | Requests | Input | Cache reads | Cache writes | Other input | Input minus reads | Output | Total |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Claude | 5 | 693,721 | 554,081 | 139,630 | 10 | 139,640 | 487 | 694,208 |
| Codex | 5 | 133,756 | 105,703 | 0 | 28,053 | 28,053 | 377 | 134,133 |
| Both | 10 | 827,477 | 659,784 | 139,630 | 28,063 | 167,693 | 864 | 828,341 |
| Claude returns only | 4 | 557,103 | 554,081 | 3,014 | 8 | 3,022 | 483 | 557,586 |
| Codex returns only | 4 | 107,602 | 105,703 | 0 | 1,899 | 1,899 | 342 | 107,944 |
| All returns | 8 | 664,705 | 659,784 | 3,014 | 1,907 | 4,921 | 825 | 665,530 |

The last three rows are subsets. Of 827,477 input tokens, 799,414 were cache reads or writes. The two opening requests had zero cache reads and accounted for 162,772 of the 167,693 input tokens outside reads. Across returns, reads covered **99.26%** of input, calculated as total reads divided by total input.

| Agent | Return input minus reads, in order | Mean | Median | Share read from cache |
|---|---|---:|---:|---:|
| Claude | 1,874 · 382 · 386 · 380 | 755.50 | 384 | 99.46% |
| Codex | 275 · 504 · 508 · 612 | 474.75 | 506 | 98.24% |

Claude averaged 280.75 more tokens outside reads per return, yet its median was 122 lower. Its first return wrote 1,872 tokens to cache. The next three wrote 380, 384 and 378. Each also had two ordinary input tokens. Codex reported zero writes throughout. Its first return had the fewest tokens outside reads and its final table request had the most. The counts alone cannot isolate the hook’s contribution.

## Response timing

`response_ms` runs from the logged user message to the logged final text. Claude uses the user record and the assistant text block, skipping the earlier thinking block. Codex uses the user message event and final answer event. These intervals exclude pauses between prompts. Neither transcript establishes when the desktop drew the answer.

| Agent | Opening (ms) | Four returns in order (ms) | All five mean / median (ms) | Returns mean / median (ms) |
|---|---:|---|---:|---:|
| Claude | 1,583 | 2,455 · 1,330 · 1,388 · 1,464 | 1,644 / 1,464 | 1,659.25 / 1,426 |
| Codex | 2,192 | 2,591 · 2,568 · 2,553 · 5,876 | 3,156 / 2,568 | 3,397 / 2,579.5 |

The ten intervals sum to 24.000 seconds. The final Codex answer used 217 output tokens for the table. Its three earlier returns used 40–44 each and averaged 2,570.7 ms.

Separate clocks are available for each agent. Claude’s `sent_to_text_ms` starts at the recorded send time and has a median of 1,481 ms. Codex reports a median task duration of 2,682 ms and median time to first token of 1,937 ms. Blank cells mean unavailable. These clocks have different start or end events and should be compared only within an agent.

## Counting requests and checking duplicates

- **Claude** (`claude-sonnet-5-6`). Six assistant blocks represented five requests. At step 3 the thinking and text blocks shared request and message IDs and identical usage. Counting both would add 138,677 tokens. The audit checks both blocks against the same API request and counts usage once. Input is ordinary input plus cache creation and cache reads. The 105 thinking tokens are already in output.
- **Codex** (`gpt-6.3-astra`). Each live task had one usage record. Its request usage matched the turn usage and the last-usage snapshot. The audit sums only request usage and checks every running sum against thread usage. The imported exchange had zero input and output and no model usage record. It added 134 to the event counter alone, so the final event counter was 134,267 while live requests summed to 134,133. Cached input is already included in Codex input.
- **CSV arithmetic.** Input equals reads plus writes plus other input. Input minus reads includes writes. Total equals input plus output. Sum `total_tokens` across rows. Read the last `agent_running_total_tokens` for each agent to verify its sum. Adding running totals would repeatedly count earlier turns.
- **Delivery.** The import carried one task reference, mirrored in the Codex event and response item. The audit counts return references only in Claude prompt-hook attachments and Codex developer messages. Each of Claude’s four references also appeared in a rendered copy and an API request blob. Codex stored four references once each. That gives 16 literal occurrences, eight distinct deliveries and zero duplicate deliveries.
- **Continuity.** Each reference identified the opposite session, covered the preceding prompt and ended at its answer timestamp. Within each direction, each subsequent range began at the previous endpoint. The audit checks the full user and answer pair, allowing removal of one trailing prompt newline. It found ten distinct live prompts, no missing or repeated pairs and no model tool calls. The eight hook texts averaged 661 characters arriving at Claude and 715 at Codex, including the wrapper and reference.

## Correctness and reproduction

The seed requested a single acknowledgement, scored separately as 1/1. The next eight answers recalled 9/9 fields in Claude and 7/7 in Codex. The audit derives expected values from the original Vietnamese user messages, checks labels and values in order, and ignores acknowledgements of newly supplied facts. The final Codex table correctly distinguished the old and current prices and retained both the original project code and the sales target supplied on the last Claude turn. All 13 rows matched, with no unknowns. These checks overlap earlier facts.

Use Python 3.9 or later and the standard library. Set the four shell variables below to the auditor, the two original local transcripts and the published CSV. Run locally with the Claude input first.

```sh
python3 -I -B "$AUDITOR" "$CLAUDE_LOG" "$CODEX_LOG" | diff -u "$PUBLISHED_CSV" -
```

An empty diff reproduces the ten rows. The auditor opens both inputs for reading and writes per-request measurements and running totals to standard output. It rejects unexpected structure or inconsistent accounting. Answer mismatches lower the score. The public CSV supports recalculating the summaries. Independent text verification requires the private inputs.

This was one short, warm-cache sequence with different models, contexts and questions. There was no matched fresh-session control. The token sum measures recorded work across two tokenizers. It cannot establish billing, savings, long-term retention or a speed ranking.
