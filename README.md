<h1 align="center"><img src="docs/brand/github-banner.webp" width="960" alt="Contextcrew. Four color-coded groups of identical robot icons orbit Working Sessions. Repeated icons show multiple accounts for the same agent. White corners mark the active account."></h1>
<p align="center"><strong>Different agents, same task.<br>Different accounts, same conversation.</strong></p>
<p align="center">
  Move your work between Claude Code and Codex, or switch between accounts of either one.<br>
  Pick up where you left off and keep typing. A native menu bar app for macOS.
</p>

<p align="center">
  <a href="#install"><img src="https://img.shields.io/badge/macOS-14%2B-1c7a54?style=flat-square" alt="macOS 14 or later"></a>
  <a href="#install"><img src="https://img.shields.io/badge/Apple_silicon_%26_Intel-1c7a54?style=flat-square" alt="Apple silicon and Intel"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-1c7a54?style=flat-square" alt="MIT License"></a>
</p>

<p align="center">
  <a href="https://github.com/nct0804/contextcrew/releases/latest/download/Contextcrew.zip"><img src="https://img.shields.io/badge/Download_for_macOS-1c7a54?style=for-the-badge&logo=apple&logoColor=white" alt="Download for macOS"></a>
</p>
<p align="center">
  <a href="https://buymeacoffee.com/nct0804">
    <img alt="Buy Me a Coffee" src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" width="150" height="42">
  </a>
  &nbsp;&nbsp;
  <a href="https://www.paypal.com/donate/?hosted_button_id=3R8Y32MHP66EW">
    <img alt="PayPal me" src="https://cdn.brandfetch.io/id-Wd4a4TS/theme/dark/id31tBizMM.svg?c=1dxbfHSJFAPEGdCLU4o5B" width="150" height="42">
  </a>
</p>

<p align="center">
  <a href="https://github.com/sponsors/nct0804"><img src="https://img.shields.io/badge/Become_a_sponsor-%E2%9D%A4-db61a2?style=for-the-badge&logo=githubsponsors&logoColor=white" alt="Become a sponsor"></a>
</p>

<h3 align="center">Coming next</h3>
<table align="center">
  <tr>
    <td align="center" width="130"><a href="#roadmap"><img src="docs/brand/next/windows.svg" width="56" height="56" alt=""></a><br><strong>Windows</strong></td>
    <td align="center" width="130"><a href="#roadmap"><img src="docs/brand/next/antigravity.png" width="56" height="56" alt=""></a><br><strong>Antigravity</strong></td>
    <td align="center" width="130"><a href="#roadmap"><img src="docs/brand/next/opencode.png" width="56" height="56" alt=""></a><br><strong>OpenCode</strong></td>
    <td align="center" width="130"><a href="#roadmap"><img src="docs/brand/next/hermes.png" width="56" height="56" alt=""></a><br><strong>Hermes</strong></td>
  </tr>
</table>
<p align="center"><sub>Missing yours? <a href="https://github.com/nct0804/contextcrew/issues">Name it</a>.</sub></p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#switch-agents">Switch agents</a> ·
  <a href="#switch-accounts">Switch accounts</a> ·
  <a href="#benchmarks">Benchmarks</a> ·
  <a href="#faq">FAQ</a> ·
  <a href="docs/guide.md">Guide</a> ·
  <a href="#how-you-can-contribute">Contribute</a>
</p>

**Contextcrew started with a simple problem: one person, several accounts.** Many people who code with agents have more than one:

- **Plans that fit the work.** Two smaller plans, such as Codex Go and Plus, instead of one large Pro plan, because their use changes from month to month.
- **Work and personal.** One account from an employer or client, and one of their own.
- **Separate budgets.** Side projects, studies and client work, each on its own bill.

The same goes for Claude and other agents. Every change of account means signing out and in, checking what is left, and finding your place again. Moving to a different agent is worse: you explain the whole job from the start.

Contextcrew handles both from the menu bar, and you keep working in each agent’s own app:

| | Switch agents | Switch accounts |
| --- | --- | --- |
| **From → to** | Claude Code ↔ Codex | One Codex account to another, or one Claude account to another |
| **You click** | **Open in Claude** or **Open in Codex** | The account you want |
| **What carries over** | Your requests and the agent’s replies, in a new linked conversation | The same local conversations, complete |
| **The app** | Your current agent keeps running | Codex or Claude restarts with the other account, after asking you |

Thinking about a second plan? Read [what providers allow](#am-i-allowed) first. OpenAI limits how many paid accounts work on one device.

## Switch agents

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/charts/sessions-dark.png">
  <img src="docs/charts/sessions-light.png" width="100%" alt="The Sessions tab with sample data. A Claude Code conversation and a Codex subagent are marked as running, and each project names the agents at work in it. Each conversation has a Continue button and a button that opens it in the other agent. The subagent has an Open button. Two conversations about the same task show that they are linked.">
</picture>

1. **You click.** Contextcrew reads the conversation from your Mac. The original is never changed.
2. **It collects the readable turns.** Claude imports include previews of up to four recent images generated by Codex. Tool output stays behind, but the other agent can look it up when it needs it.
3. **The other agent opens it** as earlier turns, in the same project folder. If that is not possible, Contextcrew prepares a message for you to send instead.
4. **You keep typing.** The next agent is told to wait for your request, not to start running commands. The picked messages go to its provider with that request, like any other chat.

Conversations you hand over stay linked, numbered from the original to the latest. Subagents are in the list too: click **Open** to read along without interrupting them.

**Switching back and forth?** Contextcrew offers to keep using the same two conversations the second time you hand over. It adds a small plugin to Claude Code and Codex, which you approve once in Codex. From then on you just switch windows and type: what’s new in the other conversation goes with your next message.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/charts/return-dark.svg">
  <img src="docs/charts/return-light.svg" width="100%" alt="Ten messages alternate between one Claude Code and one Codex conversation, nine handoffs in total. Every fact asked for was right: 3 of 3, 2 of 2, 1 of 1, 3 of 3, 2 of 2, 2 of 2, 1 of 1, 2 of 2, and 13 of 13 at the end.">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/charts/flow-dark.svg">
  <img src="docs/charts/flow-light.svg" width="100%" alt="A sketch: your requests and the replies of a Codex conversation move to Claude as earlier turns. Tool output stays behind. You type your next request.">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/charts/results-dark.svg">
  <img src="docs/charts/results-light.svg" width="100%" alt="Against keeping a HANDOFF.md, median of 15 runs: 24 seconds there and back instead of 58, 1,043 tokens written instead of 3,631, 114,046 tokens read from the cache instead of 271,093, 11,322 read anew instead of 11,957.">
</picture>

## Switch accounts

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/charts/switch-dark.svg">
  <img src="docs/charts/switch-light.svg" width="100%" alt="Two Codex windows with sample data, one signed in as alex@example.com and one as studio@example.com. Clicking the account restarts Codex, and both windows list the same three conversations.">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/charts/accounts-dark.png">
  <img src="docs/charts/accounts-light.png" width="100%" alt="The Accounts tab with sample data. Codex and Claude each show the average used of the 5-hour and weekly limits. Two saved Codex accounts show their plan, what is used, when it resets, how long the plan is valid and how many resets are left.">
</picture>

1. **Add each account once.** You sign in on the provider’s own page. Contextcrew never sees your password.
2. **Click the account you want.** Contextcrew asks before it restarts Codex or Claude. For Codex, it also checks the new sign-in and restores the previous one if the check fails.
3. **Open the same conversation.** Your accounts share the local Codex and Claude Code conversations on your Mac, so nothing is copied or summarized.

**A new Claude account starts with your projects and sessions.** On its own, Claude Desktop keeps a separate session list for each account, so [your Claude Code sessions disappear from the sidebar](https://github.com/anthropics/claude-code/issues/74662) when you sign in with another one. Contextcrew adds the missing entries each time you add or switch a Claude account. The conversations themselves stay where they are on your Mac.

Each account shows how much of its 5-hour and weekly limits is used and when they reset. At 100%, the limit is reached. Bars turn orange and then red as you get close, and Contextcrew can remind you. Codex also reports how long a plan is valid and how many limit resets you have left. Claude does not.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/charts/relay-dark.svg">
  <img src="docs/charts/relay-light.svg" width="100%" alt="One real Codex conversation over 28 hours. The account changed seven times between accounts A, B and C, in the order A, B, C, A, B, C, B, C, while the conversation stayed the same.">
</picture>

**What has been tested**

- **Codex:** used daily with several real accounts. In a check of one Mac’s history, 7 conversations had continued under another account, and 4 of them later returned to an earlier one ([E19](benchmarks/EXPERIMENTS.md#e19-same-conversation-different-codex-accounts-24-dec)).
- **Claude Code:** tested with two real Claude Pro accounts. The newly added one listed existing sessions from 29 projects right away, all 347 saved conversations were intact, and work continued in the same conversations ([E33](benchmarks/EXPERIMENTS.md#e33-a-second-real-claude-account-31-dec)).

**Good to know**

- Switching Codex accounts also changes the login of the Codex command line. The login of the Claude Code command line stays as it is.
- On the Claude side, this covers **Claude Code** only, because it stores conversations on your Mac. Claude Chat, chats on the web and cloud projects stay with their own account.
- Usage can be cached or estimated. The Claude account your Claude Code is signed in to updates by itself. An added Claude account shows its email and plan by itself. Its usage updates after each reply in Claude Code while **Keep linked conversations up to date** is on. Without that, choose **Open and sync** and allow Accessibility access when asked.

## Private by design

There is no Contextcrew account and no Contextcrew server. Contextcrew reads your conversations on your Mac, and they reach a provider only when you continue one in its agent. If you let it keep linked conversations up to date, each message you send in one also carries what’s new in the others, until you turn that off. The code is open for you to check.

## Benchmarks

Handing work over is easy to claim and hard to check. So we asked the next agent questions about the conversation it received, and read the tokens from its own records.

### Compared with the usual ways

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/charts/compared-dark.svg">
  <img src="docs/charts/compared-light.svg" width="100%" alt="Each of 15 runs per way as a dot. Contextcrew: 15 of 15 complete, 240 of 240 facts known. HANDOFF.md: 9 complete, 232 facts. GitHub issue: 8 complete, 224 facts. Pasted summary: 6 complete, 221 facts.">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/charts/effort-dark.svg">
  <img src="docs/charts/effort-light.svg" width="100%" alt="Medians for Contextcrew, HANDOFF.md, GitHub issue and pasted summary. Seconds for a handoff and back: 24, 58, 64, 42. Tokens the agents wrote: 1,043, 3,631, 4,517, 2,678. Tokens read from the cache: 114,046, 271,093, 402,101, 146,833. Tokens read anew: 11,322, 11,957, 14,594, 8,532.">
</picture>

Each run moved a small task between Claude Code and Codex, or between two Claude Code conversations, and back. Half of the facts were only in the output of commands, which the next agent looks up. The tests allowed that lookup in advance. Claude Code otherwise asks you first, and if you decline, the agent knows only what was said. The issue was a local stand-in. [How it was measured](benchmarks/EXPERIMENTS.md#e27-contextcrew-against-the-common-handoffs-30-dec). The Contextcrew runs are [from version 0.1.6](benchmarks/EXPERIMENTS.md#e31-the-same-handoffs-with-016-30-dec), made later the same day. The handoff has not changed since.

A longer task in the two desktop apps, with one handoff, seven window changes and both agents stopped once, ended with [every fact right](benchmarks/EXPERIMENTS.md#e29-one-handoff-in-the-two-desktop-apps-30-dec).

### In the background

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/charts/quiet-dark.svg">
  <img src="docs/charts/quiet-light.svg" width="100%" alt="One processor core drawn as 1,000 squares, one of them filled. With its window closed, Contextcrew used 0.04% of one core and at most 32 MB of memory over 7 minutes.">
</picture>

With **Sessions** open, it does more while agents write: 2 to 11% of one core in [our tests with made-up load](benchmarks/EXPERIMENTS.md#e32-what-the-app-uses-while-agents-work-30-dec).

**What these numbers don’t show.** The tests ran on one Mac, with small tasks, so read them as direction rather than statistics. For a short task with a good summary at hand, pasting that summary is still the most compact way.

The [benchmark report](benchmarks/README.md) has all 32 experiments, including the ones that failed, with the measurements and the scripts behind them.

## Install

You need macOS 14 (Sonoma) or later, on Apple silicon or Intel, and [Codex](https://openai.com/codex/) or [Claude Desktop](https://claude.com/download). Install both to move conversations between them.

### Install with one line

Open **Terminal**, paste this line and press Return:

```sh
curl -fsSL https://raw.githubusercontent.com/nct0804/contextcrew/main/install.sh | sh
```

It downloads the latest release, checks it, puts Contextcrew in **Applications** and opens it. When a new version is out, **Update** appears at the top of the window. Click it, or turn on **Settings → General → Update automatically**.

This early version is not notarized by Apple, and macOS does not warn you about that when an app is installed this way. You can read [the script](install.sh) first.

Your agent can do this too. Send it this:

> Install Contextcrew on my Mac by running the one-line install from https://github.com/nct0804/contextcrew.

The app is then ready to use. Three things stay off until you turn them on yourself, because they change your other apps or your Mac: the plugin that [keeps linked conversations up to date](docs/guide.md#keep-using-the-same-two-conversations), **Open at login** and Accessibility access.

### Install by hand

1. [Download Contextcrew](https://github.com/nct0804/contextcrew/releases/latest/download/Contextcrew.zip), open the file, and drag **Contextcrew** to **Applications**.
2. Open Contextcrew. macOS blocks it the first time because it is not notarized.
3. Go to **System Settings → Privacy & Security**, scroll down, and choose **Open Anyway**.

### Build it yourself

You need Git and Apple’s Command Line Tools. If `swiftc --version` fails, run `xcode-select --install` and finish the installer first.

```sh
git clone https://github.com/nct0804/contextcrew.git
cd contextcrew
sh build-macos.sh
sh install-macos.sh
open /Applications/Contextcrew.app
```

After installation, find Contextcrew in **Finder → Applications** and **Launchpad** (macOS 14–15) or **Spotlight → Apps** (macOS 26). If your account cannot write to Applications from Terminal, copy `.build/Contextcrew.app` there in Finder.

### First steps

1. Click the **Contextcrew** icon in the menu bar, or press **Control–Shift–Command–A**.
2. To switch agents, open **Sessions**, choose a project, and click **Open in Claude** or **Open in Codex** beside a conversation.
3. To switch accounts, open **Accounts**, add your other account, and click it whenever you need it.
4. Type your next request in the window that opens.

The [user guide](docs/guide.md) covers accounts, storage, permissions, troubleshooting, and [updating and uninstalling](docs/guide.md#update-and-uninstall).

## FAQ

### Switching

<details>
<summary><strong>Why not use one app that runs all my agents?</strong></summary>

It comes down to preference. Some people like a single window for every agent, and those apps do that well. Contextcrew is for people who prefer each agent’s own app: Claude Code in Claude Desktop, and Codex in its own app, with the interface and features their makers built for them.

Contextcrew does not replace those apps or run agents itself. It stays in the menu bar and moves your work between them, so you keep the setup you already know.

</details>

<details>
<summary><strong>Does the other agent get the whole conversation?</strong></summary>

Nearly always. A new conversation gets the readable messages and replies of all linked sessions, up to about 200,000 characters. From longer ones, the latest messages stay whole and earlier ones become excerpts. Right-click a linked session for **View shared history** or **Open in … with full history**. Tool output, intermediate updates and user attachments are omitted. The fallback prompt uses excerpts of up to about 14,000 characters. [How handoffs work](docs/guide.md#review-a-linked-conversation)

Switching accounts is different: you open the same conversation, complete.

</details>

<details>
<summary><strong>Does switching use tokens?</strong></summary>

Preparing the handoff calls no model. The carried messages count as input when you send your next request, on top of what the agent always loads. How many depends on the conversation. The longest handoff, about 200,000 characters, is roughly 50,000 tokens. After an account switch, the agent may need to read the conversation again without its cache, so the first message in a long one can use more.

</details>

<details>
<summary><strong>Will it interrupt work that is running?</strong></summary>

Moving to the other agent does not. If the agent is in the middle of a turn, Contextcrew waits for that turn to end. Switching accounts restarts Codex or Claude, so finish or stop running work first. Contextcrew asks before it restarts the app.

</details>

<details>
<summary><strong>Does it change or delete my conversations?</strong></summary>

No. A handoff creates a new conversation and leaves the original as it was. If you let Contextcrew keep linked conversations up to date, it adds what’s new to the message you send there. Accounts of the same agent share one set of local conversations, so if you edit or delete one yourself, that applies to all of them.

</details>

<details>
<summary><strong>Does it work with the command line?</strong></summary>

Conversations you started in the Codex or Claude Code command line also appear in **Sessions**. They open in the desktop app when possible, and in Terminal otherwise. Adding and switching accounts needs the desktop app of that agent.

</details>

### Accounts and privacy

<a name="am-i-allowed"></a>
<details>
<summary><strong>Am I allowed to use several accounts?</strong></summary>

Having more than one is allowed, with limits. Checked on 24 December 2026:

- **OpenAI:** you [can have several accounts](https://help.openai.com/en/articles/20001068-using-multiple-chatgpt-accounts-on-web-and-mobile), each with its own plan. OpenAI also [limits how many paid accounts work on one device](https://help.openai.com/en/articles/20001559-understanding-card-and-device-limits-in-chatgpt). Go, Plus and Pro count toward that limit. Free, Business, Enterprise and Edu do not.
- **Anthropic:** up to [three Claude accounts](https://support.claude.com/en/articles/8287232-verify-your-phone-number) can be verified with the same phone number.
- **Both** forbid sharing an account with other people ([OpenAI](https://openai.com/policies/row-terms-of-use/), [Anthropic](https://www.anthropic.com/legal/consumer-terms)).

The OpenAI terms also forbid circumventing rate limits. Asked about moving to a second paid account after reaching a limit, OpenAI support [could not give a definite answer](https://community.openai.com/t/can-i-use-two-plus-accounts/1412016). Contextcrew does not raise or remove any limit, does not switch accounts by itself, and cannot lift a device limit. If you mainly need more usage, a larger plan or extra credits is the safer choice. For work accounts, your employer’s rules apply too.

</details>

<details>
<summary><strong>Does it work with Claude Chat or ChatGPT chats?</strong></summary>

No. Contextcrew works with conversations stored on your Mac, which means Claude Code and local Codex conversations. Claude Chat and ChatGPT keep theirs online under each account.

</details>

<details>
<summary><strong>Can my personal account see work conversations?</strong></summary>

On this Mac, yes. Accounts of the same agent share the local conversations, and continuing one sends it to the provider under the account you are using. If work and personal conversations must stay apart, use separate macOS users.

</details>

<details>
<summary><strong>Where are my sign-ins stored?</strong></summary>

On your Mac. Contextcrew keeps the sign-in file of each saved Codex account in `~/Library/Application Support/Contextcrew/Profiles`, readable only by your macOS user. Each added Claude account has its own Claude Desktop folder there. Treat this folder like a password and do not share it.

</details>

<details>
<summary><strong>Does Contextcrew send my data anywhere?</strong></summary>

Contextcrew has no server and no analytics. It asks the Codex and Claude software on your Mac for usage and account details, and those contact their own providers. The app asks GitHub whether a new version is out and downloads it from there, as does the [install script](install.sh). It sends nothing about you or your conversations.

</details>

<details>
<summary><strong>Why does it ask for Accessibility access?</strong></summary>

Only to read the email and usage shown in Claude Desktop when you choose **Open and sync**, or right after you add an account. You can leave it off: moving conversations and switching accounts work without it. An account’s email appears after its first message in Claude Code, and its usage too while **Keep linked conversations up to date** is on.

</details>

### The app

<details>
<summary><strong>Why does macOS block the app I downloaded?</strong></summary>

This early version is not notarized by Apple. Use the [one-line install](#install-with-one-line), choose **Open Anyway** as described in [Install by hand](#install-by-hand), or [build it yourself](#build-it-yourself).

</details>

<details>
<summary><strong>Does it work on Windows or Linux, or with other agents?</strong></summary>

Not yet. Today Contextcrew supports Claude Code and Codex on macOS 14 or later. Windows and more agents, starting with Antigravity, OpenCode and Hermes, come next. They have no date yet. See the [roadmap](#roadmap).

</details>

<details>
<summary><strong>How do I uninstall it?</strong></summary>

If you turned on **Keep linked conversations up to date** in **Settings**, turn it off first, which removes the plugin from both agents. Then quit Contextcrew from **Settings** and move it to the Trash. The guide explains how to [remove saved accounts and data](docs/guide.md#update-and-uninstall) too.

</details>

Something else? [Open an issue](https://github.com/nct0804/contextcrew/issues).

## Roadmap

- [x] Hand conversations over between Claude Code and Codex
- [x] Switch between accounts of the same agent, with usage and reset times
- [ ] Remind you to hand over before usage runs out
- [ ] Automatic checkpoints and shared project memory
- [ ] Next: Windows
- [ ] Next: more agents, starting with Antigravity, OpenCode and Hermes

## How you can contribute

Contextcrew is made by one person, and you can help without writing code. These would help most right now:

- **Report a handoff that missed something.** Say which direction it went, roughly how long the conversation was, and what the next agent did not know.
- **Measure it on your Mac.** The [benchmark scripts](benchmarks/README.md#reproduce-on-your-own-sessions) only read your sessions and print totals, never message text. Our numbers come from one Mac, so a second one tells us a lot.
- **[Add a translation](CONTRIBUTING.md#add-a-translation)** of the README or the guide.
- **[Contribute code](CONTRIBUTING.md#contribute-code)**, or fix something in the guide. Not every pull request will be accepted, so for anything larger, first open a draft that only describes your idea. You will hear whether it fits before you do the work.

Issues are public. Please leave out sign-in files, account emails and private conversations.

## Support and license

Contextcrew is free and open source under the [MIT License](LICENSE). If it saves you time, you can support its development.

Contextcrew is an independent project. It is not affiliated with or endorsed by OpenAI, Anthropic or any other company named here. Product names and logos are trademarks of their owners.
<p align="center">
  <a href="https://buymeacoffee.com/nct0804">
    <img alt="Buy Me a Coffee" src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" width="150" height="42">
  </a>
  &nbsp;&nbsp;
  <a href="https://www.paypal.com/donate/?hosted_button_id=3R8Y32MHP66EW">
    <img alt="PayPal me" src="https://cdn.brandfetch.io/id-Wd4a4TS/theme/dark/id31tBizMM.svg?c=1dxbfHSJFAPEGdCLU4o5B" width="150" height="42">
  </a>
</p>
<p align="center">Developed by <a href="https://github.com/nct0804">nct0804</a></p>
