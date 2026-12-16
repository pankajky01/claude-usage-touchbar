# UsageBar — Claude (and ChatGPT) usage limits on your MacBook Touch Bar

See how much of your Claude limits you've used without opening anything: your **5-hour** and **weekly (7-day)** usage, with a countdown to each reset, right on the Touch Bar.

Use **Codex** too? Your **ChatGPT** 5-hour and weekly usage shows up next to Claude's automatically.

<p align="center"><img src="docs/preview.svg" alt="UsageBar on the Touch Bar: Claude 5h 6% used (resets in 4h 44m), 7d 40% used; ChatGPT 5h 72% used (resets in 1h 12m), 7d 16% used" width="100%"></p>

- **% used**, the same numbers Claude shows you
- **Colour shows what's left:** 🟢 more than 60% left · 🟡 30–60% · 🟠 10–30% · 🔴 under 10% · ⚪ grey with `~` = couldn't update, showing the last known numbers
- **Reset countdown** for each limit (`4h 44m`, `2d 16h`)
- **Updates every 2 minutes**, and when your Mac wakes up
- **Opens at login**, and renews your Claude Code and Codex logins by itself, so it keeps working day after day
- **ChatGPT too** (optional): if you're logged in to the Codex CLI with your ChatGPT account, its limits appear next to Claude's
- **Tap the bar** to get your normal Touch Bar (Esc, volume, brightness) back for 5 seconds

## What you need

- A **MacBook Pro with a Touch Bar** (13", 15" and 16" models from about 2016–2022)
- A **Claude Pro or Max** plan. Free accounts don't have 5-hour and weekly limits to show.
- **[Claude Code](https://docs.anthropic.com/en/docs/claude-code)**, logged in with that Claude account. UsageBar reads the login Claude Code saves on your Mac, so the Claude website or desktop app alone isn't enough. Step 1 below sets it up.
- *Optional:* the **[Codex CLI](https://github.com/openai/codex)**, logged in with your ChatGPT account, if you want ChatGPT usage too. Without it, UsageBar shows Claude only.
- **Xcode Command Line Tools**, to build it. macOS offers to install them if they're missing.

## Install

All steps happen in **Terminal**: press **⌘ Space**, type `Terminal`, press **Return**.

### 1. Install Claude Code and log in (skip if you already use `claude`)

```bash
curl -fsSL https://claude.ai/install.sh | bash
```

Then run `claude` once. It opens your browser so you can log in with your Claude account. Once you're in, type `/exit` to quit.

```bash
claude
```

### Optional: ChatGPT usage

If you already use Codex, you're set. If not, install it and run `codex` once to sign in with your ChatGPT account (choose **Sign in with ChatGPT**, not an API key):

```bash
npm install -g @openai/codex
codex
```

### 2. Install UsageBar

```bash
git clone https://github.com/pankajky01/claude-usage-touchbar.git && cd claude-usage-touchbar && ./install.sh
```

That's it. Within a few seconds your Touch Bar shows your Claude usage, and it opens by itself every time you log in.

### Pop-ups you might see

- **"The git command requires the command line developer tools"**: click **Install** and wait a few minutes for it to finish. Then run the step 2 command again.
- **Keychain asking to let `security` read "Claude Code-credentials"**: click **Always Allow**. That's UsageBar reading your Claude Code login. If you click Allow instead, it asks again every 2 minutes.
- **"Background item added" (UsageBar)**: that's the login item that starts UsageBar after a restart. Leave it on.

## Using it

| You want to… | Do this |
|---|---|
| Use Esc, volume or brightness | Tap the usage bar. The normal Touch Bar shows for 5 seconds, then the usage bar comes back. |
| Update the numbers now | Click **✳︎** in the menu bar, then **Refresh Now** |
| Stop it for now | Click **✳︎** in the menu bar, then **Quit UsageBar** |
| Start it again | `open ~/Applications/UsageBar.app` |
| Remove it completely | `cd ~/claude-usage-touchbar && ./uninstall.sh` (or run `./uninstall.sh` wherever you downloaded it) |

## Troubleshooting

- **"login expired · run claude"**: run `claude` once in Terminal, then choose **Refresh Now**.
- **"login expired · run codex"** (ChatGPT): run `codex` once in Terminal, then choose **Refresh Now**.
- **No ChatGPT block**: UsageBar only shows ChatGPT when the Codex CLI is signed in with a ChatGPT account (`~/.codex/auth.json`). The ChatGPT app alone isn't enough.
- **"not logged in"**: install Claude Code and run `claude` to log in with your Claude account. Logging in with an API key doesn't have plan limits, so there's nothing to show.
- **Grey numbers with `~`**: the last update failed, usually because you're offline. They turn colourful again on the next successful update.
- **Still stuck?** Look at `~/Library/Logs/UsageBar.log`. It records each update and any error from the server (never your login), and is handy to paste into an issue.

## How it works

UsageBar is one small Swift file ([main.swift](main.swift)) with no dependencies.

- It reads the Claude Code login saved on your Mac (Keychain item `Claude Code-credentials`, or `~/.claude/.credentials.json`) and asks Anthropic for your usage. That's the same data Claude Code's `/usage` command shows.
- When the login is about to run out, it renews it the same way Claude Code does and saves it back, so Claude Code and UsageBar keep sharing one login.
- If the Codex CLI is signed in with ChatGPT (`~/.codex/auth.json`), it also asks ChatGPT for your Codex usage limits. When that login is about to run out, it renews it the same way Codex does and saves it back (holding Codex's `~/.codex/auth.lock` while it does), so Codex and UsageBar share one login.
- It shows a full-width bar using the private Touch Bar API that apps like MTMR and Pock use.
- If the Claude or ChatGPT desktop app is installed, its icon is used on the bar. Otherwise UsageBar draws its own.

Your Claude login only ever goes to Anthropic's servers (`api.anthropic.com` and `platform.claude.com`), and your ChatGPT login only to OpenAI (`chatgpt.com` and `auth.openai.com`). Nothing else leaves your Mac.

## Good to know

- **Unofficial.** This is a personal project, not made by or affiliated with Anthropic or OpenAI.
- It relies on **undocumented** Anthropic and OpenAI endpoints and a **private** Apple API. A Claude Code, Codex or macOS update could break it.
- Tested on a 13" M1 MacBook Pro running macOS 27.

## License

[MIT](LICENSE)
