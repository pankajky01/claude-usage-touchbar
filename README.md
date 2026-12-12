# UsageBar — Claude usage limits on your MacBook Touch Bar

See how much of your Claude limits you've used without opening anything: your **5-hour** and **weekly (7-day)** usage, with a countdown to each reset, right on the Touch Bar.

<p align="center"><img src="docs/preview.svg" alt="UsageBar on the Touch Bar: 5h 6% used, resets in 4h 44m; 7d 40% used, resets in 2d 16h" width="760"></p>

- **% used**, the same numbers Claude shows you
- **Colour shows what's left:** 🟢 more than 60% left · 🟡 30–60% · 🟠 10–30% · 🔴 under 10% · ⚪ grey with `~` = couldn't update, showing the last known numbers
- **Reset countdown** for each limit (`4h 44m`, `2d 16h`)
- **Updates every 2 minutes**, and when your Mac wakes up
- **Opens at login**, and renews your Claude Code login by itself, so it keeps working day after day
- **Tap the bar** to get your normal Touch Bar (Esc, volume, brightness) back for 5 seconds

## What you need

- A **MacBook Pro with a Touch Bar**
- **[Claude Code](https://docs.anthropic.com/en/docs/claude-code)**, logged in with your Claude account (Pro or Max). Run `claude` once to log in. UsageBar reads the login Claude Code saves on your Mac.
- **Xcode Command Line Tools**, to build it. The installer offers to install them if they're missing.

## Install

Open Terminal and run:

```bash
git clone https://github.com/pankajky01/claude-usage-touchbar.git
cd claude-usage-touchbar
./install.sh
```

That builds the app into `~/Applications/UsageBar.app`, sets it to open at login, and starts it. Your Touch Bar should change within a few seconds.

If macOS asks to let `security` read **"Claude Code-credentials"**, click **Always Allow**. That's UsageBar reading your Claude Code login from the Keychain.

## Using it

| You want to… | Do this |
|---|---|
| Use Esc, volume or brightness | Tap the usage bar. The normal Touch Bar shows for 5 seconds, then the usage bar comes back. |
| Update the numbers now | Click **✳︎** in the menu bar, then **Refresh Now** |
| Stop it for now | Click **✳︎** in the menu bar, then **Quit UsageBar** |
| Start it again | `open ~/Applications/UsageBar.app` |
| Remove it completely | `./uninstall.sh` |

## Troubleshooting

- **"login expired · run claude"**: run `claude` once in Terminal, then choose **Refresh Now**.
- **"not logged in"**: install Claude Code and run `claude` to log in with your Claude account. Logging in with an API key doesn't have plan limits, so there's nothing to show.
- **Grey numbers with `~`**: the last update failed, usually because you're offline. They turn colourful again on the next successful update.
- **Still stuck?** Look at `~/Library/Logs/UsageBar.log`. It records each update and any error from the server (never your login), and is handy to paste into an issue.

## How it works

UsageBar is one small Swift file ([main.swift](main.swift)) with no dependencies.

- It reads the Claude Code login saved on your Mac (Keychain item `Claude Code-credentials`, or `~/.claude/.credentials.json`) and asks Anthropic for your usage. That's the same data Claude Code's `/usage` command shows.
- When the login is about to run out, it renews it the same way Claude Code does and saves it back, so Claude Code and UsageBar keep sharing one login.
- It shows a full-width bar using the private Touch Bar API that apps like MTMR and Pock use.
- If the Claude desktop app is installed, its icon is used on the bar. Otherwise UsageBar draws its own.

Your login only ever goes to Anthropic's own servers (`api.anthropic.com` and `platform.claude.com`). Nothing else leaves your Mac.

## Good to know

- **Unofficial.** This is a personal project, not made by or affiliated with Anthropic.
- It relies on **undocumented** Anthropic endpoints and a **private** Apple API. A Claude Code or macOS update could break it.
- Tested on a 13" M1 MacBook Pro running macOS 27.

## License

[MIT](LICENSE)
