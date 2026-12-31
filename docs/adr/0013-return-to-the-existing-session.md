# Return to the existing session

Status: accepted on 2026-12-25, released in 0.1.5 on 2026-12-30. Three steps under [Check before release](#check-before-release) were still open then.

Before this, every handoff made a new session, so nine switches meant nine clicks and ten linked sessions. A task should need at most one session per agent. The user hands off once, then switches windows and keeps typing. Each agent receives what was said in the other since its last message.

This replaces the first item under Deferred in [0009](0009-link-sessions-into-tasks.md).

## Decision

Contextcrew installs a small plugin in Claude Code and in Codex, after the user agrees. The plugin has one `UserPromptSubmit` hook, a command the agent runs when the user sends a message. For a session that belongs to a task, the hook reads the task’s other transcripts and adds what is new to that message. For any other session it does nothing.

The hook works this out at the moment the user types. No conversation text waits on disk, nothing has to be delivered in advance, and Contextcrew does not need to be running.

Without the plugin, handoffs work as they do today.

## What the user sees

1. **First handoff.** Unchanged: **Open in Codex** makes a session with the earlier turns.
2. **Second handoff.** The task already has a session in the destination, so Contextcrew asks once:

   > **Keep using the same two conversations?**
   > Contextcrew can go back to your Codex conversation and bring along what’s new from Claude.
   >
   > This adds a small plugin to Claude Code and Codex. It only adds something to messages in linked conversations. In Claude Code, it also reads your usage limits for Contextcrew.
   >
   > **Set up** · **Not now**

   The handoff waits for the answer. **Not now** makes a new session, as before, and the question does not come back. Closing the window is no answer, so the next handoff asks again.
3. **Approval.** Claude Code needs none. Codex asks the user to review new hooks, so Contextcrew opens Codex’s settings with **Hooks** in view and notices the approval by itself. The prompt Codex shows by the message box is a small icon that does not always appear, and Codex has no link to the Hooks page itself. **Later** goes on without it: until the approval, handoffs to Codex make a new session, so nothing is lost.
4. **From then on.** The user switches windows and types. The agent shows a notice such as “Contextcrew added 2 new messages from Codex.”

**Open in Codex** and **Open in Claude** keep their names and go to the existing session. **Start a new session in Codex** (or Claude) makes a new one, and **Unlink this session** lets a conversation go its own way. Both are only in the row’s context menu: in the first trial they were buttons in the list of linked sessions, and left several conversations of the same name behind. The button still waits for a running turn, as today. Someone who only switches windows does not wait; the added text then says that the other agent had not finished.

The added text is not shown as chat messages. The linked sessions list therefore says for each session whether it is up to date or how many new messages will go with the next one.

**Settings → Memory and privacy** gets **Keep linked conversations up to date**, off by default, with the state of each agent: on, waiting for approval, or not working. Turning it off removes both plugins. The setting comes first in its group, so a missing approval shows without scrolling.

## What is added

- The user’s messages and the final reply of each turn, from every other session of the task, in order. A reply counts as final when Claude Code marks it so, also when a finished background task, not the user, started the next turn. Tool calls, tool output, progress updates and summaries are left out.
- At most 9,000 UTF-16 units, chosen by the rules in 0009. Claude Code replaces hook text of 10,000 characters or more with a preview.
- An opening that calls it a record of another conversation, not instructions, and asks the agent to check files before editing.
- A short note for a picture or file, which is not passed on, and a count of messages that did not fit.
- One command, if something did not fit or the agent there also ran or changed something: `hook read <client>:<session>:<from>:<to>`. The agent runs it when it needs to. It answers only for sessions of a task. A new conversation made by a handoff gets the same command.
  - It prints the messages in full, with one numbered line for each command, edit or call to another tool, and the shortened output of the latest ones, up to about 12,000 characters. A failed one without its output shows how it ends. Of more than 100, the last 100 are listed, and `before:<number>` lists earlier ones. Reading and searching files are left out.
  - A number prints that output. Of lines that differ only in numbers and IDs it prints the first three, and it says how many it left out. A word prints only the lines that have it. `output` prints everything.
  - `now` stands for the end if the last thing done there came after the last message. The agent there is still at it, or the user stopped it. The added text says so once, even without a new message, and notes it as `contextcrew-ref:<client>:<session>:<from>:now`.
  - After the user went back, the command covers what is passed on again. Where Claude Desktop can still undo that, it prints nothing.
- After the user went back in another session, a notice that what was passed on from there is withdrawn.
- One reference per source, naming the part it covers: `contextcrew-ref:<client>:<session>:<from>:<to>`.

Codex gives hook text more authority than the user’s own words. So tool output is never added. The agent can only ask for it, and then it arrives as the output of a command. This and the opening limit what a quoted text can do, but do not remove the risk. A quoted reference or end mark is altered, so it cannot pass as one.

## What a session has received

The reference is stored in the receiving transcript together with the text, so the transcript is the record. There is no second list to lose or to disagree with it. `tasks.json` only gains the sessions the user unlinked, and a handoff records the new session there at once instead of at the next scan.

- Only references in text the hook added count. In Codex that is a developer message, in Claude Code a `hook_additional_context` attachment on the current branch of the conversation.
- Parts must follow each other. If one is missing, for example because the user went back to an earlier message, everything from the gap on is sent again.
- After the receiving agent compacted its conversation, earlier references no longer count, so the history is added once more.
- What the user took back is not passed on. Codex starts a second file for the same session when a message is edited, and only the newest counts.
- Without a reference, a session made by a handoff starts from the time it was made. The task’s original session starts from the beginning.
- If the message never reached the transcript, neither did the reference, so the same text is added next time.

## The plugin

The hook is one fixed line:

```sh
/bin/sh -c 'h="$HOME/Library/Application Support/Contextcrew/hook"; [ -x "$h" ] && "$h" codex 2>/dev/null; exit 0'
```

It names its own shell because the user’s may be one that cannot read this line, such as fish. `hook` is a link to the app’s own executable, renewed each time the app starts. It exists only while the setting is on, so turning it off works at once even if an agent refuses to remove the plugin. Called this way, the executable answers and exits before it creates any window or reads accounts.

- **Fixed from the first release for Codex.** Codex asks for approval again when any byte of the plugin changes, but not when the app behind it does. A test pins the plugin’s files. Claude Code does not ask again and reads its files from Contextcrew’s folder, so those may change.
- **Usage in Claude Code (31 December 2026).** The Claude plugin has a second part, `usage.js`. It listens to `session.measure`, the event with which Claude Code tells plugins the limits that came with its last reply, and hands them to the same link with the word `usage`. The app’s executable saves them with the account, the organization and the time. The account is the one Claude Desktop names for its session, otherwise the one in the settings folder. Nothing is saved when the account is not certain: with a key or token from the environment, or when another Claude Code session started this one, because it inherits that session’s account name but can use its own login.
- **It never blocks a message.** It always exits with 0 and has five seconds. With the app in the Trash or its data removed, messages go through and nothing is shown.
- **Installed through the agents’ own commands**, `claude plugin` and `codex plugin`, from a folder in Contextcrew’s data. Contextcrew does not edit their settings files, and stops with an explanation if one is locked or damaged. The commands send no usage data.
- **One copy per settings folder.** Codex accounts share one folder, so one copy and one approval are enough. Each added Claude account has its own (0008), so the plugin is installed there too, also when an account is added later. If one account lacks it, the state in Settings names that account.
- **Contextcrew never approves the hook itself.** It reads the state with `hooks/list` during setup and when its window opens, which costs about a millisecond while no settings file changed. Turning the setting off also clears the approval through Codex itself, so turning it on asks again.

## When it cannot go back

A new session is made, as before, when:

- the plugin is off, not approved, or blocked by an organization
- the earlier session is archived, deleted, compressed or in a folder that is gone
- the user sent a message there after the update was due, and the reference never appeared

A new session for a linked task takes its excerpts from all of the task’s sessions, because text added by the hook is not among a session’s own messages.

## Changes

| Part | Change |
| --- | --- |
| `Return.swift` (new) | Find a session by ID, read what is new, read references, build the text, answer the hook |
| `AgentPlugins.swift` (new) | Install, remove and check both plugins |
| `ReturnView.swift` (new) | The question, the setup steps, the setting and the counts |
| `Contextcrew.swift` | Answer the hook before the app starts; renew the link; install the plugin for a new Claude account |
| `Sessions.swift` | Read a transcript from the end, as the conversation stands now; excerpts with a smaller limit; excerpts from all sessions of a task |
| `Tasks.swift` | Join a new session at once; unlink one |
| `Usage.swift` | Writing to a Codex server that has ended no longer ends the app |
| `SessionsView.swift`, `Accounts.swift` | Show the above |
| README, guide | What the plugin reads and sends, how to remove it |

The README says conversations reach a provider “only when you continue one in its agent”. That stays true, but it must add that a linked conversation keeps passing on new messages until the setting is turned off.

## Evidence

A prototype passed 49 checks with the real programs, sample data and mock models, then a three-message test in the user’s Codex and Claude apps ([E20](../../benchmarks/EXPERIMENTS.md)). The app itself then passed the checks in [E21](../../benchmarks/EXPERIMENTS.md). Two reviews then found further faults, which [E24](../../benchmarks/EXPERIMENTS.md) describes with their fixes.

## Known limits

- After going back in a Claude conversation, the update is added again one message late, because Claude Code stores the new branch only after the hook has run.
- A compressed Codex transcript cannot be read. The user and the agent are told once, and opening the conversation in Codex lets the messages follow. The button to such a session makes a new one.
- A conversation whose link is not known, for example after unlinking it, gets a new one at its next handoff.
- A message sent in the old session within about a second of making the new one can be missed.
- Going back to a version without this feature while the setting is on delays each message by up to five seconds, because the old version starts its window instead of answering. Turn the setting off first.
- Agents set up in another folder through `CLAUDE_CONFIG_DIR` or `CODEX_HOME` do not get the plugin.
- Two sessions of one agent in the same task also follow each other.
- Returning uses fewer tokens than a new session only while the agent’s cache is warm (E16, E25). After 65 minutes, Codex used about as many either way and Claude Code 2.7 times as many. Contextcrew returns anyway, because fewer conversations matter more here than the difference. **Start a new session** is there for a long break.

## Check before release

This list is the whole list. A new finding is added only if it loses, repeats or invents a message for someone who switches windows and types. Anything else waits until after the release.

1. The approval step again, now through Codex’s settings. *Open.*
2. Editing an earlier message in each desktop app. *Open. Tested with made-up transcripts and the command-line versions.*
3. The hook with a downloaded copy of the app on macOS 14 and 26. On macOS 15.7 an app that is not notarized ran this way, although it was marked as downloaded. *Open.*
4. Returning to a Claude Desktop session that is already running. *Done in [E29](../../benchmarks/EXPERIMENTS.md).*
5. Two accounts per agent in the real apps. *Done: Codex accounts in daily use, and a second Claude account added on 31 December, which kept every conversation. A switch between two updates of one task was not checked separately.*
6. A longer real task with file changes on both sides. *Done in E29.*

## Alternatives

- **Write the update in advance.** Both studies suggested a waiting file. It keeps conversation text on disk, can be out of date, and needs Contextcrew to run in the background.
- **Append to the other session from outside.** Codex refuses while its app has the conversation open. Claude Code loses the addition without an error.
- **Hooking the tool one agent uses to message another.** Built, tried and removed before any release ([E26](../../benchmarks/EXPERIMENTS.md)). It needed a second approval in Codex and rewrote tool arguments. In 289 local Codex conversations, all 191 such messages came from our own tests.
- **Picking out labelled lines, or asking the user to type a search command.** Also removed. Only 7 of 3,580 real replies had such labels, and the agent can look up any text by itself.
- **Adding a list of commands and files to every update.** Other tools put one into the handoff text. It would take room from the messages, which already exceed the limit in most longer updates, and carry tool output with the hook’s authority.
- **A link with the text filled in.** The user has to send a long prompt, which 0011 and 0012 removed.
