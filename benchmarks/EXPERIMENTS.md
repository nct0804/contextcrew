# Experiment log

Every experiment behind [the benchmark data](README.md), in the order it ran. Dates are 2026, times UTC. IDs H1–H11 refer to [live-handoffs.csv](data/live-handoffs.csv) and A–Z to [codex-prompt-size-ab.csv](data/codex-prompt-size-ab.csv).

## E1. Baseline review of the original handoff (16 Dec)

**Question:** how much of a conversation does the original handoff prompt carry?
**Setup:** built the prompt for every eligible local session, read only. The prompt held the first request (1,200 characters) and the last 6 messages (850 each).
**Result:** 154 sessions found in 1.75 s; all 122 eligible ones produced a link. About 22–25% of the conversation text was kept. 84 of 140 Claude sessions lost part of the final answer, often the result summary. 10 lost the user's latest request. No git state, edited files or test results were carried.
**Decision:** improve the content step by step, testing each change with real handoffs.

## E2. Hidden Codex sessions (16 Dec)

**Question:** why does the Sessions tab show 22 of 84 main Codex sessions?
**Setup:** classified every rollout by `source`, `thread_source` and `originator`; listed threads through the Codex app server.
**Result:** Codex compresses rollouts older than about a week into `.jsonl.zst`, which the app did not read. Subagent and guardian runs (225) were already excluded correctly. The 60 compressed main files were 57 conversations; Codex itself lists 55. `thread/list` returned 80 threads in 0.15 s and read a compressed one in 0.40 s. See [session-corpus.csv](data/session-corpus.csv).
**Decision:** show the 55 through the app server, local sessions only.

## E3. First live handoffs and the opening line (16 Dec, H1–H4)

**Question:** does a real handoff carry the right context in both directions?
**Result:** Codex → Claude worked and linked both sessions (H1), but the first request appeared twice. Claude → Codex worked, but the fixed opening "Continue the coding task" made Codex ask which coding task, because both sessions were questions and answers (H2, H3). With the new opening, Codex answered in two sentences and stopped (H4: 26,252 input tokens, no tool call).
**Decision:** v2 opening; `[…]` marks every cut.

## E4. Length split by importance (16 Dec)

**Question:** can the prompt carry the latest answer whole without growing past Claude Desktop's limit?
**Setup:** latest message 5,500 characters, the other side's latest 2,000, initial request 2,000, older messages 800. Measured on 126 real sessions.
**Result:** 125 of 126 kept the whole last message. Median prompt 4,409 UTF-16 units, longest 10,804. Claude Desktop cuts prompt links at 14,336 units.
**Decision:** v3, with a 14,000-unit budget.

## E5. Long coding session handed off mid-task (16 Dec, H5)

**Question:** does a real unfinished coding task survive the handoff?
**Result:** Claude resumed at the right step and stopped for the user's choice. But 2 of the 6 "recent" messages came from the session start: the reader only looked at 512 KB at each end of a 17 MB transcript. 31 of 129 sessions over 1 MB were affected. 8 mid-session user requests were missing.
**Decision:** v4 reads the whole file (a 62 MB transcript takes about 1 s), drops progress updates and keeps earlier user requests at 350 characters each. On 127 sessions: 0 failures, median 5,167 units, longest 11,778.

## E6. Machine-written messages (16 Dec, H6–H7)

**Question:** why did a handoff of a long Claude session lose a key decision?
**Result:** the prompt passed off three messages from a pasted prompt, three compaction headers and a side-session notice as user requests. These took the room of the user's real instruction. 44 messages the user sent while Claude was working were stored in another record type and never read.
**Decision:** v5 keeps only messages the user wrote, using Claude's origin metadata. In the next handoff (H7, 8,013 characters) Codex recalled both mid-session instructions without opening a file.

## E7. Compaction summaries (16 Dec)

**Question:** can Claude's or Codex's own compaction shrink the handoff?
**Result:** 39 of 173 Claude transcripts carry a readable summary of 7,900–24,600 characters, typically about 15,300. 62 of 249 Codex rollouts were compacted, but the summary is encrypted. A summary alone is longer than the prompt budget, may be outdated, and is the model's own words.
**Decision:** use the latest Claude summary inside the budget, with the user's own requests verbatim.

## E8. Very long compacted session (16 Dec, H8)

**Question:** can the receiving agent answer questions about the middle of a long session?
**Result:** partial. Codex continued the last task and re-checked the issue tracker. It could not say which decision was made mid-session, which files changed, or which attempt failed. The prompt was 6,719 characters, under half the budget. 39 of its 60 carried requests were 30 characters or less, such as "Yes, both", with no question beside them. The compact summary held all three answers.
**Decision:** v6: carry the summary, pair short answers with the end of the reply they answer, carry end-of-turn questions and dialog answers, drop slash commands. The same session's prompt grew to 13,480 units. On 79 sessions: 0 failures, median 4,954, longest 13,848.

## E9. Removed worktrees (17 Dec)

**Result:** 51 sessions lived in 23 worktrees that had been deleted except for `node_modules`, so the agent would start with no code. All 51 have a git project folder above them, and 50 have a branch name in the transcript.
**Decision:** v6.1 hands off from the project folder with a note naming the earlier branch. 37 sessions whose folder is gone entirely stay unavailable.

## E10. Prompt-size and shared-file A/B (17 Dec, runs Z–D)

**Question:** can a shorter prompt, or a shared Markdown file, cut token use without losing context?
**Setup:** the E8 session in four sizes: 3,403, 5,854 and 13,742 characters, plus a full 31,919-character export as `notes.md`. Six questions with known answers. Ephemeral, read-only `codex exec` runs, one per variant.
**Result:** the 13,742-character prompt scored 6/6 for 3,698 tokens over the base. The 5,854-character prompt saved 2,046 more tokens and scored 3/6. A file pointer scored 6/6 only when the wording made the agent read the file, which added 31,000–34,000 tokens. With weaker wording it scored 1/6. A turn that only says "Reply with OK." already costs 24,968 tokens, or 20,614 without the user's connectors and skills. The eight runs used about 268,000 input tokens, 157,000 of them cached.
**Decision:** keep the 14,000 budget; no shared handoff file.

## E11. Resume and import costs (17 Dec)

**Question:** where do handoff tokens actually go, and what would a "full import" cost?
**Setup:** surveyed usage records in all local transcripts; read Paseo's installed source; ran Codex's official importer in an isolated home folder.
**Result:** Claude sessions resumed after more than 3 hours rewrite a median of about 207,000 tokens into the cache (p90 about 624,000). Paseo shows the imported history without cost, but the model reads it all on the next message; when switching providers it attaches up to 100,000 characters. Codex estimated 205,317 tokens for importing the E8 session whole and about 3,100 for a trimmed version. The importer ran in 0.1 s.
**Decision:** for Claude → Codex, import a trimmed conversation instead of pasting a prompt.

## E12. Prompt vs import on the real Codex app (21 Dec, H9–H10)

**Question:** with the same six questions, how do a pasted prompt and an imported conversation compare?
**Result:** both scored 6/6. The pasted prompt (H9) made Codex read its memories, run `git status` and open the issue tracker before the user asked anything: 198,307 input tokens in the first turn, 4 tool calls, 31 s. The imported conversation (H10) treated the excerpts as history and waited: 28,612 tokens, no tool call, 6 s. The first request alone was close: 31,491 against 28,612.
**Decision:** v7: Contextcrew's Open in Codex imports the conversation, with the prompt as fallback. The prompt's opening no longer asks the agent to verify results before the user asks for something.

## E13. Import from the Contextcrew button (21 Dec, H11)

**Result:** Contextcrew imported 18 turns of a long Claude session in 0.13 s, in the right folder, with the task link intact. The first request cost 29,345 tokens. Codex named the conversation after the import note rather than the Claude title.
**Decision:** v7.1 names the conversation "<Claude title> (from Claude)" with `thread/name/set` right after the import, checked against the real Codex folder. The 415,268 input tokens of that first turn came from the 8 tool calls the agent made for the user's open-ended message, each rereading about 50,000 tokens of mostly cached context, not from the import.

## E14. Repeated prompt-vs-import A/B (21 Dec, runs P1–P4)

**Question:** on one fixed model, which first turn costs less: the imported conversation or the pasted prompt?
**Setup:** run by Codex. The H8 session, gpt-6.3-astra at medium, six questions with a no-tools instruction, four pairs in alternating order. Import: an ephemeral `thread/fork` of an imported thread with `excludeTurns`. Prompt: an ephemeral `thread/start` with the v7 prompt. Reviewed against the raw result files.
**Result:** both scored 5/6 in every run; the missed question was about a detail the excerpts leave out. Total input was close (import 23,641–27,275, prompt 24,961–28,545), and the second run of each pair was about 3,600 tokens larger whichever method it used. The difference is caching: the prompt reused 11,520 cached tokens of Codex's own instructions every time, while an imported thread starts with the old turns, so that shared beginning no longer matches and nothing is cached. The same holds in Codex Desktop: the first turn of both imported threads (H10, H11) had 0 cached tokens, the pasted prompt (H9) 13,056. P4's import was almost fully cached only because it repeated P2's fork. Leaving P4 out and pricing at the rate card (cached input at 1/20), the first turn costs about 4.9–5.7 credits imported and 3.0–3.7 pasted. Later turns are cached either way.
**Decision:** the cost gap is one first turn per handoff, about 2 credits on Astra. It does not settle the default by itself; E15 was the open question.

## E15. Does the v7 prompt make the agent wait? (21 Dec, runs W1–W4)

**Question:** H9 cost 198,307 tokens because the prompt told the agent to verify results. Does the v7 wording ("if the user added no request, say where the work stands and wait") stop that?
**Setup:** the prompt alone, no user request, sent with `codex exec --ephemeral -s read-only --json`, gpt-6.3-astra at medium. W1, W2: the H8 session with the v7 wording. W3: this project's own Claude session. W4: the H8 session with the v6.1 wording as a control.
**Result:** with v7 wording all three runs ran no command, answered in two sentences of where the work stood and stopped: 29,865–30,542 input tokens, 11,136 cached, 6–7 s, about 4.0 credits. With the v6.1 wording the agent read its memories, ran git and the GitLab CLI, tried the browser and took 32 s: 246,830 input tokens, about 8.7 credits.
**Decision:** the wording, not the method, caused H9's cost. With v7 wording a pasted prompt is now the cheapest first turn (about 4.0 credits against about 5.7 imported). The import still shows the earlier turns in Codex's sidebar; whether that is worth about 1.7 credits per handoff is a product decision.

## E16. Switching back and forth (21–22 Dec, chains A–C)

**Question:** when a user keeps switching between Claude and Codex, what does each switch cost in time and tokens, and does context survive?
**Setup:** a small Python project built over five hops, Claude → Codex → Claude → Codex → Claude. Each hop did real work and planted one fact (no numpy because there is no pip; Lan's exact 'empty input' message; unittest because CI has no pytest; sample variance because of STDEV.S; version 0.3.0 "Heron"). Hop 5 asked six questions without tools. Three chains ran in parallel: A opens a new session with the full prompt every hop; B opens a session the first time and later returns to it with only what happened elsewhere (a delta); C imports into Codex and prompts into Claude. `claude -p` with Sonnet and the user's settings; `codex exec` with gpt-6.3-astra at medium in a separate CODEX_HOME. Both CLIs report cumulative usage when a session is resumed, so each hop's own usage was computed from the difference.
**Result:** all three chains answered 6/6 and ended with passing tests. Building a prompt or delta took 5–40 ms, an import 0.4–3.2 s; agent time did not depend on the method. The prompt grew from 1,258 to 3,458 characters over four handoffs and stays under the 14,000 budget; deltas were 848–1,256. The handoff text is not what costs: a new session is. A new Claude session wrote 65,000–88,000 tokens to the cache (about $0.27–0.37; "Reply with OK." alone cost $0.35); a new Codex session left about 16,000 tokens uncached (about 4.9 credits per working hop, 6.2 when imported). Returning to the existing session with a delta cost $0.04–0.05 on Claude and 1.7 credits on Codex, 5–8 times less. Six minutes later both caches were still warm (Claude $0.016, Codex 0.31 credits for "Reply with OK."). After 65 minutes Claude wrote the whole 91,000-token context again, $0.37, as much as a new session; on a longer session it would cost more. A later run measured Codex: after more than an hour only its shared 9,472-token prefix was cached, and "Reply with OK." cost 5.5–5.6 credits against 3.2 in a new session. Claude after more than an hour cost $0.33. Probes timed from a warm-up: Claude after 30 minutes was partly cached ($0.17, about half a new session); Codex after 45 minutes was partly cached (4.24 credits, more than a new session); Codex after 20 minutes failed because the active account had no credits. The user was switching Codex accounts during these probes, and prompt caches are likely kept per account, so the Codex timings are uncertain.
**Decision:** a prompt in a new session is the one method every agent supports, and costs about the same however long the session is. Returning to the agent's earlier session with a delta is worth adding where an agent supports it, but only while its cache is verified warm: within 10 minutes of that session's last turn (6 minutes measured warm on both), on the same account. Otherwise a new session with the prompt is cheaper or equal.

## E17. Codex → Claude without a prompt (22 Dec)

**Question:** can the user open a Codex conversation in Claude and simply keep typing, with no handoff prompt?
**Survey:** `session-migrate`, `casr` and `resume-from` all convert a transcript into a new native session instead of a prompt; `resume-from` also trims it to a token budget. Claude Desktop accepts `claude://resume?session=<id>` and imports that CLI session. OpenCode has an official `opencode import <file>`. No official Antigravity importer was found; third-party tools write its database directly.
**Setup:** the Codex session of chain A, hop 4, written as Claude turns with the app's own excerpts. `claude -p --resume <file> --fork-session --session-id <id> "/rename <title>"` then makes Claude store the session itself. OpenCode was tried with a two-message file in a separate data folder.
**Result:** Claude stored a named session in 1.0 s with `--safe-mode --strict-mcp-config`, without a model call. The quiz scored 6/6 for $0.309, against $0.267 for the prompt; continuing the stored session by ID cost $0.274. Contextcrew can read the session and hand it on. OpenCode imported and listed its session. Claude reported all of its cache writes as one-hour entries.
**Follow-up (23 Dec):** Claude Desktop imported the stored session from the link (its log confirms it). The app's own code stored a real Codex conversation (137 MB, 159 messages) in 2.5 s as 44 turns. Asked for the goal, the latest result and the next step, Claude answered all three correctly without tools: $0.051 in safe mode, so not comparable with the costs above.
**Not tested:** how stable resuming from a file path is, which Claude's help does not document.
**Decision:** native turns replace the prompt in both directions; the prompt stays as the fallback (ADR 0012).

## E18. What Contextcrew costs while it runs (23 Dec)

**Question:** is the app light enough to stay in the menu bar all day?
**Setup:** the last published build (commit 0957771) and the new one, side by side on the same 271 local sessions, with one agent at work. The Sessions tab was open for 24 seconds of measured CPU time, then the window was closed for 32 seconds, which includes a refresh.
**Result:** the old build used 17.5% of a core with the list open and 19.1% with the window closed. A pulsing icon redrew the window without end, the closed window kept refreshing, and every refresh read every transcript. The build also ran without compiler optimization. The new build used 0.16% and 0.03%. A refresh takes 0.054 s of CPU instead of 2.34 s; the first one takes 1.7 s. Preparing a handoff from the two largest transcripts (198 and 154 MB) takes 2.0 and 1.2 s.
**Second run:** both builds were recorded every 2 s for 72 s from launch (`app-cpu-trace.csv`). The old build stayed near 18% with the window open and kept waking for refreshes after it closed; the new one returned to 0% after each scan.
**Memory, corrected:** a first single run suggested 283 → 101 MB of resident memory. Three launches per build did not confirm it: both builds peaked near 190 MB, because the first scan kept the start of every transcript until it ended. Freeing each one after reading brought the peak to 53 MB (median of 3).
**Stability check before 0.1.0:** 300 scans in a row and 40 at the same time kept memory flat (188 to 190 MB in the test tool, before the fix above). Of 203 real conversations, 164 could be handed over (median 0.04 s, slowest 1.8 s) and 39 were refused with a reason, such as a deleted folder. About 5,000 deliberately damaged transcripts caused no crash. Opening and closing the window 60 times left no leaks, and CPU time stood still afterwards. The check also found that a transcript that was unreadable for a moment stayed hidden until it changed; it is now read again.
**Claude usage, added after these measurements:** Claude Desktop’s own usage history was 20 hours old, 0% and 99% used where the account was at 50% and 17%. Contextcrew now runs Claude Code’s `/usage` when the window opens and on scheduled checks. One run took 2.1 s and 1.4 s of processor time in a separate process, with 0 tokens. The CPU figures above cover only Contextcrew itself.
**Decision:** no endless animation, no work while the window is closed, only changed transcripts are read again, each transcript is freed after reading, and release builds are optimized.

## E19. Same conversation, different Codex accounts (24 Dec)

**Question:** does a Codex conversation really continue after an account switch, or does it start over?
**Setup:** read only, on one Mac’s real Codex history. Transcripts do not name the account, but they record when the weekly limit resets, and that time differs per account. A second reset time that appears while the first window is still open means another account answered in the same conversation. Subagent runs, `codex exec` runs, forks and transcripts with more than one header were left out. Script: [account_switches.py](scripts/account_switches.py).
**Result:** yes. Several of the conversations that qualified had continued under another account, and some later returned to an earlier one. Exact counts are left out, because they [change from one run to the next](recheck.md). Separately, the app’s own check confirmed every saved sign-in without changing it.
**Limits:** the account is inferred from the reset time, and the transcripts do not say which tool made each switch. No answers were graded. Claude is not covered here, see [E33](#e33-a-second-real-claude-account-31-dec).
**Decision:** the README says "same conversation" for accounts.

## E20. One session per agent, without clicking again (25 Dec)

**Question:** can later handoffs continue in the session each agent already has, instead of making a new one every time, and with how little effort for the user?
**Setup:** a prototype, not part of the app. Real Codex (codex-cli 0.180.0-alpha.5.1) and Claude Code (2.1.358) with sample data, private home folders and mock models that record what each agent receives; no sign-in and no real model calls. Both programs stayed open throughout. A small plugin in each agent runs one shared helper when the user sends a message. The helper reads the task’s other transcripts, adds what was said there since, and leaves a reference in the text, so the transcript itself records what a session has received. 45 checks: nine switches, restarts, a killed process, archived and compacted sessions, going back, long messages, damaged files and plugins not yet approved. Four more checks used the hook line proposed in the linked-session design, also with the app and its data removed.
**Result:** nine switches left 2 sessions (10 under the earlier create-on-every-handoff policy) after one click for the first handoff. Every earlier message reached the other agent exactly once, with no extra model turns. A message in a session without a task waited 7 ms for the helper, one with something new 16 ms, and 110 ms with 96 MB transcripts on both sides. Appending to a session from outside is not reliable: Codex refuses while another process has the conversation open, and Claude Code silently loses the addition.
**In the real apps:** the user approved the plugin in Codex and typed three messages in the two desktop apps, with real models. A fact given only to Codex was answered correctly in Claude, and a fact given only to Claude was answered correctly in Codex, with one session on each side. On the return to Codex about a minute later, 26,502 of 26,696 input tokens came from its cache.
**Limits:** one short conversation on one Mac, with one account per agent. Returning to a Claude Desktop session that is already running was tested only with the same program outside the app. Answer quality on longer work is not measured. The user must approve the plugin once in Codex. The added text is not shown as chat messages, only announced in a short notice. After going back in a Claude conversation, the progress is added again one message late. Transcripts that Codex has compressed are not read yet. E16’s cost result still applies: returning is cheaper only while the cache is warm.
**Decision:** worth building. Without the approval, a handoff works as it does today.

## E21. The same in the app itself (26 Dec)

**Question:** does the version built into Contextcrew hold in every case we could think of, without harming the agents’ settings or slowing down messages?
**Setup:** the app’s release program as the hook, the same two agents (Codex 0.180.0-alpha.5.1, Claude Code 2.1.358), private home folders, sample data and mock models. Three suites: what is passed on (117 checks, among them edited messages, forks, both agents at once, quoted references, unreadable files), adding and removing the plugin (133 checks, and 584 of the hook line with broken shells, homes and links), and five complete journeys through the app’s own views (39 checks), where only the opening of another app’s window was replaced by a note.
**Result:** all passed. Delay per message, median of 9: 8 ms in a session without a task, 17 ms in a linked one, 333 ms (Codex) and 249 ms (Claude) with 100 MB transcripts on both sides. A hook that hangs ends after 3 seconds and the message goes through. Turning the feature on and off left Codex’s settings byte for byte as they were; Claude Code rewrites its own file in its layout the first time. With the feature off, 800 sample sessions gave the same list and the same handoffs as 0.1.4, and the handoff of a very long conversation took 0.6 s instead of 1.0 s.
**Found on the way:** in 0.1.4, editing an earlier message in Codex makes the list and the handoff use the conversation as it was before the edit. Some messages sent while Claude was working were left out. Writing to a Codex server that had already ended closed Contextcrew. All three are fixed.
**In the real apps:** the user set it up, trusted the hook in Codex and typed in both desktop apps. Each side received what was new in the other, in the same two conversations, and Codex showed its notice. Two things failed. The approval prompt we described did not appear, so the user had to find it in the settings. And handoffs made several conversations of the same name: the list can be up to 30 seconds old, so pressing the button again made another one, and two buttons in the list of linked sessions invited it. Our journeys had always reopened the list first. Both are fixed, with seven more checks, and passed again.
**After the fix, in the real apps:** the user ran a nine-step script by hand in both desktop apps and recorded the screen; Codex reviewed the recording and the transcripts. All nine steps continued with the right context, and the task still has one Claude and one Codex conversation.
**Limits:** the recording does not show the button pressed several times within a second while the first conversation is being made. Only our own journey test presses it again right after. Rules set by an organization were only checked against sample files. One Mac, macOS 15.7.
**Decision:** keep the feature opt-in. The desktop trial below covers the linked path after approval.

## E22. Desktop relay after the fixes (26 Dec)

**Setup.** A tester used the desktop interfaces with real models and a synthetic café brief. The nine steps include a first import, direct window switches in both directions and repeated menu opens. A local recording was cross-checked against the task membership, Codex index and two native transcripts. The recording and transcripts are private.

**Result.** [Nine of nine exchanges and 13 of 13 final facts](desktop-relay.md) matched the brief. The task contained two session IDs. During the rapid-switch segment the foreground changed eight times in about 19 seconds. A final “2 new” meant the question and answer in Codex were pending for Claude, not two extra conversations. A click burst during the initial import, a mid-task account switch and a cold-cache run were not established by this recording.

## E23. Timing and historical recheck (26 Dec)

**Question:** how long does a message wait for the plugin, did the app get slower, and do the earlier numbers still hold?
**Setup:** three runs of the [hook timings](relay-latency.md), 14 paired runs of 0.1.4 and the preview on 800 made-up conversations, processor use with the window closed, the surveys of local history again, and the arithmetic of 35 saved runs. [Details](recheck.md).
**Result:** a message waits about 20 ms in both agents. The list refreshes in 40 ms instead of 33, and the slowest handoff is ready in 588 ms instead of 977. The saved runs agree with the published tables.
**What did not hold up:** the first timing run showed Claude ten milliseconds faster than Codex. The Mac was busy, and two repeats showed no difference. The installed app uses 0.31% of a core with the window closed, not the 0.03% of a fresh copy (E18), because it redraws the list about every 30 seconds. The survey of account switches gives different counts within hours.
**Limits:** one Mac. The cause of the redrawing was not known then. E24 finds and fixes a fault behind it, and the slower refresh too.

## E24. Finding and fixing what was still wrong (27 Dec)

**Question:** which faults are left in the new feature, and what is behind the processor use and the slower refresh in E23?
**Setup:** Codex and Antigravity each read the code and listed what they thought was wrong, 24 findings in all. We checked each finding against the code and the real files, and reproduced it where we could. For most fixes, a copy of the app without that one fix has to fail the tests. Afterwards we ran everything again: the unit tests, 117 checks of what is passed on, 129 of adding and removing the plugin with 584 of its command line, and 51 in whole journeys through the app.
**The two open points from E23:** macOS keeps the contents of a closed window, so a timer redrew the list of conversations every 30 seconds. In 64 seconds that was 2 redraws and 98 ms of processor time. Version 0.1.4 does the same (2 redraws, 83 ms). It is now none and 7 ms. The slower refresh came from reading the names of the Codex files. It is back to 31 ms, the same as 0.1.4 ([details](recheck.md)).
**Also fixed:** a message that repeated the time of an earlier one could hide what came before it. An answer you had taken back in Claude’s question dialog was passed on along with the new one. A fork of a fork in Codex received again what it already had. Turning the plugin off could leave a part behind without saying so, and the setup card stayed on screen. A pasted handoff was passed on as if you had written it. A damaged number in a file could close the program.
**Not faults:** some findings did not hold up. One needed two messages in the same millisecond. Among 8,154 real Claude messages, only the two halves of a typed command share a time.
**What it cost:** with 100 MB on both sides, a message in Claude Code waits 0.30 seconds instead of 0.23 ([timings](relay-latency.md)). Ordinary messages still wait about 20 ms.
**Limits:** one Mac, sample data and mock models. The installed app has not been measured again.

## E25. Does going back use fewer tokens? (27 Dec)

**Question:** on the same work, does returning to the existing conversations use fewer tokens than opening a new one at every switch?
**Setup:** the small Python project of E16, Claude → Codex → Claude → Codex → Claude, then two more messages after a pause of 65 minutes. Three chains go back with the app’s own hook. Three open a new conversation each time with the app’s own import. All six ran at the same time, with Claude Sonnet and gpt-6.3-astra at medium, and without personal settings, connectors or skills. The last three messages ask six questions about what was said. [Script](scripts/return_tokens.py), [data](data/return-tokens.csv).
**Result:** every chain answered 6 of 6 each time. The table shows tokens that did not come from the cache, all three runs each.

| Message | Pause | Going back | New conversation | Median |
| --- | --- | ---: | ---: | ---: |
| 3, Claude, writes code | 20 s | 1,842 · 2,060 · 1,933 | 5,960 · 5,770 · 5,970 | 68% fewer |
| 4, Codex, writes code | 8 s | 1,740 · 1,811 · 1,755 | 17,938 · 13,776 · 13,929 | 87% fewer |
| 5, Claude, questions | 18 s | 1,493 · 1,480 · 1,513 | 5,102 · 5,094 · 5,119 | 71% fewer |
| 6, Codex, questions | 65 min | 15,065 · 20,830 · 680 | 17,193 · 17,167 · 17,196 | 12% fewer |
| 7, Claude, questions | 65 min | 19,656 · 19,842 · 19,944 | 7,241 · 7,188 · 7,228 | 2.7 times as many |

**What it means:** the saving comes from the cache. Counting cached tokens too, going back used less in message 3 but more in messages 4 and 5, because the conversation is longer. After 65 minutes, Claude Code had to store the whole conversation again. In Codex, two of three runs had lost their cache as well.
**Limits:** one small task on one Mac. New conversations are cheap here: nothing personal was loaded, and 9,588 tokens of Claude’s own start still came from the cache after the pause. With personal settings, E16 measured 65,000–88,000 tokens written for each new Claude conversation. Between a few seconds and 65 minutes, only E16 has data: both caches were still warm after 6 minutes. Tokens are not prices.
**Decision:** going back stays what **Open in** does once the feature is on. After a long break, **Start a new session** uses fewer tokens in Claude Code, and the guide now says so.

## E26. What the relay needs, and what it does not (30 Dec)

**Question:** a long series of fixes had added about 1,600 lines. Which of them help someone who switches windows and types?
**Setup:** 16 [scenarios](scripts/return_flows.py) against three builds: main, the build with all fixes, and a reduced one. [Hook timings](scripts/relay_latency.py) with 100 MB transcripts. Real models: [16 single questions](scripts/return_lookup.py) on made-up conversations (Claude Sonnet 5.6 and gpt-6.3-astra), and [a catch-up after eight real turns](scripts/return_catchup.py) between two linked Claude Code sessions, through the real hook. We also counted what 3,580 real replies and 191 messages between Codex conversations look like. [Data](data/return-check.csv).

| | main | all fixes | reduced |
| --- | ---: | ---: | ---: |
| Scenarios passed | 7 of 16 | 12 of 16 | 16 of 16 |
| Single questions about text that did not fit | not run | 1 of 8 | 8 of 8 |
| Values known after eight turns away, two runs | not run | 3 and 7 of 8 | 8 and 8 of 8 |

**Kept:** going back in the other conversation, compaction, whole conversations with images, and the end of an import. Main fails the first two scenarios.
**Removed:** hooking messages that Codex conversations send each other, batching them, reading another plugin’s records, an index of file positions, labelled lines and typed search commands. All 191 messages between conversations came from our own tests. The first `UNKNOWN` that started this work came from sending test messages that way, because our test tool could not type in Codex.
**Added:** a command the agent runs to read what did not fit. After eight turns, 92% (Claude) and 97% (Codex) of real updates are longer than the limit, so this matters more than anything removed.
**What did not hold up:** a claimed 22% lower latency (4 pairs, p = 0.09) and 31% fewer uncached tokens (only without some rounds; p = 0.92 with all). The faster reading of 100 MB files applied to an order of fields that none of 34,426 real records has.
**Limits:** scenarios passed by “reduced” include those where the text is only one command away. In a first catch-up run the question also said not to search other files. Both runs then refused to use the command and said so (3 and 2 of 8). The Codex workspace ran out of credits before the catch-up, so Claude → Codex over several real turns has not been run. Two runs per case, one Mac, command-line versions of both agents. The questions about text that did not fit ran with all commands allowed. In normal use, Claude Code asks the user before it runs the lookup.

## E27. Contextcrew against the common handoffs (30 Dec)

**Question:** does the other agent know as much as after a notes file, a GitHub issue or a written summary, and what does each cost?
**Setup:** one agent works for five turns. Seven facts are said, five are only in the output of commands that can run once, and the agent answers those with “done”. The other agent has to write down all 12, works for a turn, and the first agent then has to know four new facts. Claude → Claude, Claude → Codex and Codex → Claude, five runs each, with Claude Sonnet and gpt-6.3-astra at medium. The issue is a local stand-in. “Before” passes on only what was said, “now” also lets the agent look up what was run. [Script](scripts/handoff_compare.py), [data](data/handoff-compare.csv).

| Median of 15 runs | Facts right, all runs | Complete runs | Tokens not from the cache | From the cache | Written by the model | Seconds |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| **Contextcrew now** | **240 of 240** | **15** | 9,207 | 138,050 | 1,313 | 29 |
| Contextcrew before | 137 | 0 | 10,195 | 154,769 | 1,422 | 28 |
| Notes file | 232 | 9 | 11,957 | 271,093 | 3,631 | 58 |
| Issue | 224 | 8 | 14,594 | 402,101 | 4,517 | 64 |
| Summary, pasted | 221 | 6 | 8,532 | 146,833 | 2,678 | 42 |

**What it means:** more facts than notes (p = 0.019), an issue (p = 0.002) and a summary (p = 0.0007, permutation tests within each direction). It took less time and less model output than each of them in all three directions (p < 0.05).
**Where it is not better:** a summary needs fewer tokens that are not in the cache, because of Claude → Codex: 17,528 against 8,081. In the other two directions it needed fewer or about as many. Codex puts the turns of an imported conversation before its own instructions and tools. So the first request shares no beginning with any other and finds nothing in the cache, while the fresh ones shared 9,344 tokens with the many others the test opened. Contextcrew cannot change that order. In 27 real new Codex Desktop conversations, 21 found nothing either.
**Six rounds** between Claude and Codex, three runs each, 46 facts, some replaced later: all three ways (Contextcrew, notes, summary) got everything right. Median 119, 197 and 159 seconds; 541,981, 1,055,782 and 625,506 tokens from the cache; 49,349, 47,944 and 40,924 not from it. Three runs are too few for a test. “Before” got 36 of 46 in its one run. [Script](scripts/handoff_rounds.py), [data](data/handoff-rounds.csv).
**Faults this found, all fixed:** Codex often stores a command only as a call, and sometimes prints the important part later from its own store. Claude stores commands that run side by side next to the conversation’s line. The lookup missed all three. It now agrees with a separately written parser on 300 real transcripts (9,398 commands). The first lookup used to bring only a list, which took 5 to 7 calls and 238,000 cached tokens (Claude → Claude), and now takes 2 or 3.
**Limits:** agents that report results in their replies make every way look better than here. The lookup was allowed in advance. Claude Code otherwise asks the user, and without it the agent knows as much as “before”. The Contextcrew runs were repeated each time the code changed, and the table has the last ones. All 45 short runs of these three builds were complete. The first long run was not and showed one of the faults above. The 6 after it were. The other ways ran once, earlier the same day. The scoring was corrected twice, for all ways alike: for output an agent had sent to a file, and for `test_shop.py::test_x` as the name of a test. One Mac, command-line versions, small tasks.

## E28. The user stops one agent and goes on in the other (30 Dec)

**Question:** does the other agent learn what was done when nothing was said about it?
**Why:** a review by Codex found that the lookup ended at the last message. Whatever an agent ran after that, before the user stopped it, was out of reach.
**Setup:** the second agent runs a command that works only once, then one that waits, and is stopped there without having said anything. The first agent is asked what came out. Four runs in each direction, with the build before the review and the one after. [Script](scripts/handoff_stopped.py), [data](data/handoff-stopped.csv).

| | Before | After |
| --- | ---: | ---: |
| Runs with both facts right | 5 of 8 | **8 of 8** |
| Tokens not from the cache, median | 2,894 | 1,714 |
| Tokens from the cache, median | 103,845 | 46,333 |
| Seconds, median | 27.6 | 11.8 |

**What it means:** now one lookup is enough. Before, the agent got an empty range and had to guess a longer one, which worked in 5 runs. Eight runs are too few to prove the difference in facts (p = 0.2).
**Also fixed after the review:** the lookup after going back to an earlier message covered the wrong part. A command that was stopped or refused counted as successful. A line such as ERROR4 could be left out as similar to OK3. One final message of more than 160,000 characters shrank to about 5,500. Steps before the last 100 can now be listed. Three rounds of review gave 24 findings. 20 were fixed, one of them only in part: a long Claude transcript is still read twice for a lookup. Four stayed: calls that overlap in Codex (0 of 4,874 real ones do), a result that arrives after the range (it is still true), a replaced Claude conversation whose file is missing for a moment, and one task asking for a session of another (it would need an ID that cannot be guessed, and the agent can read those files anyway).

## E29. One handoff in the two desktop apps (30 Dec)

**Question:** does it also hold in Claude Desktop and Codex Desktop, with a longer task and with both agents stopped halfway?
**Setup:** a copy of this app with three planted bugs, and commands that work only once and print a random receipt. One handoff from Claude to Codex, then seven window changes. Both agents fix bugs, decisions change on the way (two new code names, a new deadline), and each agent is stopped once in a command that takes ten minutes. After each change the agent there is asked for facts from the other side. [Data](data/desktop-rounds.csv).

| Step | Facts right |
| --- | ---: |
| 1. Handoff to Codex, which fixes the second bug | 8 of 8 |
| 2. Back in Claude | 4 of 4 |
| 3. Codex | **1 of 2** |
| *The fault is fixed and the new build installed* | |
| 4. Claude, fixes the third bug and leaves the tests running | 1 of 1 |
| 5. Codex, after a background task started Claude’s last turn | 3 of 3 |
| 6. Claude, while Codex is still working | 4 of 4 |
| 7. Codex, after both were stopped | 3 of 3 |
| 8. Claude, everything since the start | 12 of 12 |

**The fault:** Codex named the old code name. Claude had given the new one in a reply, and the message after it was not typed by the user. Contextcrew then took that reply for a progress update and left it out. The same happens when a background task finishes and Claude goes on by itself. In 242 real Claude Code sessions on this Mac, 461 of 1,586 final replies were lost that way. Now it is one, written while the count ran. Claude Code marks the reply that ends a turn, and Contextcrew now goes by that mark. Codex marks its progress updates itself and was not affected.
**Stopped commands:** both agents knew which command had run and that it was stopped, and said that they did not know its receipt. That is right: neither app had stored what the command printed before it was stopped.
**Not faster or slower:** a message waits as long as before in a very long conversation (731 and 157 ms, before 730 and 157).
**Limits:** one run. The handoff was started through the app’s own function instead of a click, because the test could not control Contextcrew’s window. Claude’s messages came from another Claude session, not from the keyboard, so Contextcrew does not pass them on, only the replies. In step 2 the test had first told Claude not to look at other sessions, so two of the four facts came only after that was taken back. The lookup ran without a question because Claude was in auto mode. One account per agent.

## Open questions

- Find where Codex and Claude caches expire between 10 and 45 minutes, on one fixed account; check whether a Codex account switch drops the cache.

- Repeat E15 on a session that ends mid-task, where "wait" competes with unfinished work.
- Codex's own limit for prompt links near 14,000 characters has not been tested.
- The first-request cost of a handoff to Claude (about 128,000–135,000 tokens in two handoffs) has not been broken down into connectors, skills and prompt.
- Measure how much turning off unused connectors saves on each client.

## E30. Long answers, and the newest build in the background (30 Dec)

**Question:** what happens to a fact in the middle of a long answer full of progress lines, and what does the newest build use while its window is closed?
**Setup:** one answer had 600 numbered lines (“Attempt 17: waiting…”) around the name of a missing setting. Contextcrew now shortens six or more such lines in a row to the first, “[…]” and the last, but only in answers of an agent that are too long to pass on whole. The original conversation stays as it is, and “[…]” still comes with the command that prints everything. The [eight model calls](data/progress-live.csv) are from 29 December.
**Result:** asked for the setting, Claude and Codex answered “unknown” in 4 of 4 calls without the change and named it in 4 of 4 with it. The added text shrank from 5,197 to 3,174 input tokens in Claude. This was one made-up answer, asked twice per agent.
**In the background:** the installed build used 0.08 s of processor time in 64 s with the window closed, about 0.1% of a core, and 28 MB of memory. One measurement, a few seconds after the start.
**Checks:** all tests pass. Before this change, on the build with the subagent view, all 16 scenarios passed and 300 of 300 local transcripts gave the same result as an independent reader.

## E31. The same handoffs with 0.1.6 (30 Dec)

**Question:** do the results of E27, measured with 0.1.5, still hold for 0.1.6?
**Setup:** the code of both versions read the same 31 recorded test sessions (21 Codex, 10 Claude Code): the handoff, the text for the next message and the lookup. Then all 15 Contextcrew runs of E27 again with 0.1.6. [Data](data/handoff-compare-016.csv).

| Contextcrew, median of 15 runs | 0.1.5 | 0.1.6 |
| --- | ---: | ---: |
| Facts right, all runs | 240 of 240 | 240 of 240 |
| Seconds | 29 | 24 |
| Written by the model | 1,313 | 1,043 |
| Tokens from the cache | 138,050 | 114,046 |
| Tokens not from the cache | 9,207 | 11,322 |

**Result:** the text was the same, character for character, in all 31. So the numbers differ because models and servers do, not because the handoff got better or worse. The charts in the README show the runs with 0.1.6.
**Limits:** the Contextcrew runs were made hours after those of the other ways, which ran once. The first try of the ten runs with Codex stopped because its workspace was out of credits, and the second because a temporary folder had been cleared. Neither got as far as a handoff.

## E32. What the app uses while agents work (30 Dec)

**Question:** a 15-minute recording of 0.1.6 showed 6% of a processor core on average, with bursts of up to 44%. Where does that come from?
**Setup:** the Sessions tab in a test window, on a copy of 692 real sessions, with made-up agents writing next to it for 20 seconds. Both versions ran at the same time. The numbers are averages over those 20 seconds. The recording of 0.1.6 did not say whether the window was open, so the [new script](scripts/background.swift) does.

| Sessions tab open, percent of one core | 0.1.6 | 0.1.7 |
| --- | ---: | ---: |
| Nothing happens | about 0 | about 0 |
| A new session every 3 seconds | 9 | 4 |
| Four Codex subagents write to 20 MB transcripts | 242 | 8 |
| Reading along with one Codex subagent, 14 MB | 77 | 2 |
| Reading along with one Claude Code subagent, 8 MB | 78 | 11 |

With the four subagents, 0.1.7 needs 69% in the first two seconds, to read the transcripts once, and then 1%.

**Why:** for every new line, 0.1.6 looked for the start of the turn again, through up to 16 MB, and scanned all sessions whenever one was added. 0.1.7 reads only what was added, scans at most every 5 seconds, and waits longer between reads of a conversation that takes longer to read. In 0.1.5 the tab did not follow subagents and used almost nothing.
**Also fixed by this:** in a very long turn, Contextcrew lost sight of the start and no longer knew that the agent was working. Replaying 150 real Codex transcripts in steps, the two versions disagreed in 5, each time because 0.1.7 still saw the running turn.
**In the background:** the installed 0.1.7 with its window closed used 0.17 s of processor time in 7 minutes while an agent was at work, which is 0.04% of one core, and at most 32 MB of memory ([recording](data/background.csv)). An older recording over 80 minutes came to 0.4% and 41 MB, without noting whether the window was open.
**Limits:** one Mac, one run each, and the load is made up. An open window during the first recording is the likely cause of its bursts, not a proven one. The 0.1% and 28 MB in E30 are from one quiet minute.

## E33. A second real Claude account (31 Dec)

**Question:** does a newly added Claude account show the existing Claude Code projects and sessions, is that Contextcrew’s doing, and does anything get lost?
**Setup:** one Mac with a real Claude account in use. A second, newly signed-in account was added through Contextcrew. A read-only script recorded the size and a checksum of every transcript before and after. The session lists of Claude Desktop were then compared by session ID, without reading any messages.

| Claude Desktop’s session lists | Sessions listed | Also in the first account’s list |
| --- | ---: | ---: |
| The first account, signed in by hand | 143 | |
| Any other account signed in by hand, without Contextcrew | fewer | 0 |
| The second account, added through Contextcrew | 136 | 134 of 143 |

**Result:** the new account listed sessions from 29 project folders as soon as it was added. All 347 Claude Code conversations, 42 subagent transcripts and 881 Codex transcripts still had their earlier content. A conversation that was open during the switch went on under the new account, and so did a second one.
**Why:** Claude Desktop keeps one session list per account and organization, while the transcripts are in one shared folder. Contextcrew links the new account to that folder and adds the missing list entries. 129 of the 136 entries hold only the fields that Contextcrew writes. The empty list without it is [known](https://github.com/anthropics/claude-code/issues/74662) and has been [reported before](https://github.com/anthropics/claude-code/issues/60544).
**The fault:** 9 sessions were missing because Claude had not saved a model for them. 0.1.8 adds these too, at the next switch. That is covered by an automated test and has not been seen in the real app yet.
**Limits:** one Mac and one recorded switch, from the first account to the second. The way back to the first one was not recorded. This covers Claude Code sessions stored on the Mac. Claude Chat, cloud projects and cloud sessions stay with their own account.

## E34. Going on in another Claude account (31 Dec)

**Question:** after a switch to another Claude account, Claude Code says “Claude can't use thinking from another organization”. Does Contextcrew cause this, is anything lost, and what does it cost?
**Setup:** the logs of 349 local Claude sessions, read only. Then eight small runs with Claude Code 2.1.358 and Opus 5.6. Six of them continued a shortened copy of a conversation: its thinking came from one account, and Claude Code was signed in to the other.

| Continued conversation | Warning |
| --- | --- |
| Thinking from the same account | no |
| Thinking from the other account | yes, 3 of 3 runs |
| The same, continued once more | not repeated |
| The other account’s text without its thinking | no |
| Its thinking, without the record of the account | no |

All runs got an answer, and the thinking stayed in the file.

**Result:** the cause is the account, not what Contextcrew adds. Two real conversations got the warning, once each. One of them never had an update from Contextcrew. Contextcrew makes the switch possible, because its Claude accounts share one projects folder. Anthropic [ties the thinking of some models to an account](https://platform.claude.com/docs/en/build-with-claude/preserved-thinking#account-bound-thinking), Opus 5.6 among them, and leaves it out elsewhere. Messages, tool calls and results stay. A handoff from Codex has no thinking to lose.
**Cost:** in one conversation, 11 minutes after the last reply, the first request in the new account wrote 128,590 tokens to the cache and read 67,431. The request before the switch wrote 711 and read 188,394. From the second request on, it wrote 208 to 6,336.
**Limits:** one real switch with a warm cache. The other came three hours later, when the cache had probably expired anyway. Whether answers get worse without the earlier thinking was not measured. Going back to the first account was not tried; Anthropic says that its thinking counts again there. Anthropic also says that a conversation from another organization can fail with error 403, which did not happen here.
