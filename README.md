# Claude Usage Bar

A small macOS menu bar app that shows how much of your Claude plan limits you've used: the
**5-hour session** limit and the **weekly** limit. It uses the same numbers as
claude.ai → Settings → Usage, without opening a browser.

<p align="center"><img src="docs/screenshot.png" width="520" alt="Menu bar ring showing 42%, with the popover open: session 42%, weekly 18%, a 7-day trend and tokens by model"></p>

<sub>Sample numbers. The image is drawn by the app itself (<code>--render-preview</code>), so it always matches the real UI.</sub>

> Unofficial tool, not affiliated with Anthropic. Personal project, tested on one Mac (Apple
> Silicon, Claude Pro).

- **Menu bar:** a ring gauge and your current session %. It turns green, then orange at 75%,
  then red at 90%. In **Settings** you can show the weekly %, both, or whichever is higher.
- **Popover:** your current session % with a reset countdown, the weekly %, a 7-day trend
  (how much of your weekly limit each day used, coloured red on days a session hit its
  limit), and token use by model from Claude Code on this Mac.
- **Alerts:** a notification at 80% and 95% of either limit, and one when a 5-hour window you
  used at least 50% of resets. Each can be turned off.
- **Login help:** if your Claude Code login is missing or expired, **Refresh** opens Terminal
  to log in, then updates by itself once you're done.
- **Agents (optional):** with the Agent Inbox Claude Code plugin installed, a `● 2` badge
  next to the ring says how many Claude Code sessions are waiting on you, and an **Agents**
  tab lists them. See [Agent Inbox](#agent-inbox-optional).

It's a native SwiftUI app with no third-party dependencies, and the app is under 1 MB.

---

## Requirements

| Requirement | Details |
|---|---|
| macOS | 14 Sonoma or newer. Tested on Apple Silicon; Intel should work but is untested |
| Build tools | Xcode **or** just the Command Line Tools (`xcode-select --install`) |
| Claude Code | Installed and logged in with a Claude subscription such as **Pro** or **Max** ([install](https://claude.com/claude-code), or `brew install --cask claude-code`) |

The app reads its login from **Claude Code**. Logging in to the Claude desktop app or
claude.ai is not enough.

## Install (about 2 minutes)

```bash
git clone https://github.com/jemi-ng/claude-usage-bar.git
cd claude-usage-bar
./build.sh --install
```

This builds the app, copies it to `/Applications/Claude Usage Bar.app` and opens it. The
first build takes about 20–60 seconds. When it's done you'll see `Installed and opened
/Applications/Claude Usage Bar.app`, and a ring with a percentage such as `◔ 12%` appears in
the menu bar. Click it to open the popover.

The first time it runs:

1. **Notifications:** macOS asks whether the app may send notifications. Click **Allow** if
   you want the 80% and 95% alerts.
2. **Open at login:** the app adds itself to your login items. You can switch this off in the
   popover under **Settings → Open at login**, or in System Settings → General → Login Items.
3. **Not logged in?** Click the ring, then **Log in**. Terminal opens and runs `claude`.
   Follow its steps, type `/exit` when Claude Code is ready, and the numbers appear.

Other commands:

```bash
./build.sh               # build only, into ./build
./build.sh --uninstall   # quit and remove the app, its data and settings
./build.sh --help        # show these options
```

## Agent Inbox (optional)

<p align="center"><img src="docs/needs-you.png" width="520" alt="Menu bar showing 42% and a red dot with 2, with the Agents tab open: two waiting sessions with their questions and wait times, then three working"></p>

If you use the [**Agent Inbox**](https://github.com/jemi-ng/parallel-agent-overview) Claude Code
plugin, the app also shows which Claude Code sessions are waiting on you, so you don't have to
open a chat to check. Install it with
`claude plugin install agent-inbox --marketplace jemi-ng/parallel-agent-overview`.

- **Badge:** while something waits, the menu bar shows `● 2` after the %. The dot is amber, and
  red once a session has waited 30 minutes or more. With nothing waiting, the label is unchanged.
- **Agents tab:** each waiting session with its question or permission prompt, its project,
  where it runs and how long it has waited, then what's still working. The popover opens on this
  tab while something waits.
- **Click a session:** a Claude desktop chat opens in Claude. Other sessions have no link, so the
  app copies `claude --resume <id>` for you to paste in Terminal.
- **Claude closed:** the inbox only updates while a Claude Code session runs. When its file is
  over a minute old, the tab shows the last list greyed out, marked "as of 10:42 · Claude isn't
  running", and the badge goes away.

The plugin writes `~/.claude/agent-inbox/status.json`, and this app only reads it. Without the
plugin there's no file, so there's no tab and no badge. The app sends no notifications for
waiting sessions, because the plugin already does.

## How it works

### Where the numbers come from

| What | Source |
|---|---|
| Session % / weekly % / reset times | `GET https://api.anthropic.com/api/oauth/usage` (header `anthropic-beta: oauth-2025-04-20`), authenticated with your Claude Code login. |
| Plan name | `subscriptionType` from the Claude Code login |
| Tokens by model | Claude Code's local session logs: `~/.claude/projects/**/*.jsonl` |
| 7-day trend | The app's own saved readings (one per refresh) |

- **Refresh timing:** every 5 minutes, 8 seconds after the Mac wakes, and whenever you click
  **Refresh**.
- **Token counting:** tokens = input + cache writes + output. Cached re-reads are left out
  so the totals reflect new work instead of being swamped by re-sent context. Each reply is counted
  once, using its message ID, even if it appears in several log files.
- **Scope:** the model breakdown covers **Claude Code on this Mac only**. Usage on claude.ai,
  the desktop app or other machines isn't in the logs, but it *is* included in the session
  and weekly percentages.

### Login and security

- The OAuth token is read from the macOS Keychain item `Claude Code-credentials`, through
  `/usr/bin/security`, each time the app refreshes. It falls back to
  `~/.claude/.credentials.json`.
- The token is only ever sent to `api.anthropic.com`. It is never written to disk, logged or
  displayed.
- The app never refreshes or changes your login itself. When the token has expired, it runs
  `claude` in Terminal so Claude Code renews it.

### What it saves

Everything is in `~/Library/Application Support/ClaudeUsageBar/`. Old data is pruned
automatically after **14 days** (`retentionDays` in `Support.swift`).

| File | Contents |
|---|---|
| `last-usage.json` | Last API response, shown instantly at launch and when offline |
| `readings.json` | Timestamped session/weekly % and reset times, for the trend chart |
| `model-stats.json` | Daily tokens per model, read positions in each log, and counted message IDs |

Settings (alert toggles) live in `defaults read local.claude-usage-bar`.

The app also reads, but never writes, `~/.claude/agent-inbox/status.json` from the Agent Inbox
plugin (see above).

## Code layout

```
Package.swift            Swift package, macOS 14+, single executable target
Info.plist               Bundle info; LSUIElement = menu bar only, no Dock icon
build.sh                 Builds the .app bundle by hand, ad-hoc signs it, installs/uninstalls
Sources/ClaudeUsageBar/
  App.swift              @main app: MenuBarExtra, notification setup, open-at-login on first run
  UsageStore.swift       Central state (ObservableObject): refresh loop, timer, wake, login flow
  InboxStore.swift       Agent Inbox state: watches ~/.claude/agent-inbox for the status file
  Inbox.swift            Parses the status file; wait ages and colours (pure, checked)
  InboxViews.swift       The Agents tab
  UsageClient.swift      Reads the Claude Code login, calls the usage API, opens login in Terminal
  History.swift          Saved readings → 7-day "% of weekly limit used each day" bars
  ModelStats.swift       Incremental, de-duplicated scan of Claude Code logs → tokens per model
  Notifier.swift         80% / 95% alerts (once per window) and the "window reset" notice
  Views.swift            Menu bar ring + popover UI (session, weekly, trend, models, settings)
  PreviewRenderer.swift  --render-preview: draws the UI with sample data into a PNG (README image)
  Support.swift          File paths, retention, date and number formatting
Checks/
  main.swift             Plain checks for the daily-usage calculation and the inbox file (run ./Checks/run.sh)
  run.sh                 Compiles History.swift, Support.swift and Inbox.swift with the checks and runs them
```

Design notes:

- **Single refresh at a time.** `UsageStore.refresh()` won't start while one is running. A
  request that arrives meanwhile is queued and runs right after. That way two log scans never
  overlap.
- **Incremental log scan.** `ModelStats` remembers how far it has read in each `.jsonl` file.
  It reads only new lines, in 4 MB chunks, so memory stays low even with large logs. Log
  files not changed in the last 14 days are skipped.
- **Thread safety.** `ModelStats.scan()` runs in the background on a copy of the state. The
  copy is swapped in under a lock, so the popover can read totals at any time.
- **Builds with only the Command Line Tools.** No `@State` macro is used, because the
  Command Line Tools lack SwiftUI's macro plugin. Small `ObservableObject` classes are used
  instead.

To work on it, open `Package.swift` in Xcode, or edit the files and run `./build.sh --install`.
For how the parts fit together, see [ARCHITECTURE.md](ARCHITECTURE.md).

## Troubleshooting

| Symptom | Fix |
|---|---|
| "You're not logged in" / "login has expired" | Click **Refresh** or **Log in**, finish in Terminal, then type `/exit`. Claude Code's tokens last a few hours. Using Claude Code normally keeps them fresh. |
| `swift: command not found` when building | `xcode-select --install`, then run `./build.sh --install` again |
| No ring in the menu bar | On Macs with a notch, macOS hides icons that don't fit. Quit a few menu bar apps, or hold ⌘ and drag icons to rearrange. |
| No alerts | System Settings → Notifications → Claude Usage Bar → Allow |
| "By model" is empty | It only counts Claude Code usage on this Mac. Use `claude` and it fills in. |
| Numbers stuck, "error 4xx/5xx" | Anthropic may have changed the usage endpoint (see below). Check for an update to this repo. |

## Limitations

- The usage endpoint isn't a documented public API. Anthropic could change it, and the app
  would then show its last saved numbers with a warning.
- Only Claude Code's login is supported. API keys and Console accounts don't have plan
  limits, so there's nothing to show for them.
- The ad-hoc signature only covers running on the Mac that built the app. To share a ready
  `.app` with others you would need an Apple Developer ID and notarization. Building from
  source avoids that.
- This is an unofficial tool and isn't affiliated with Anthropic.

## Contributing

Bug reports and pull requests are welcome through this repository's Issues and Pull requests
tabs. Run `./Checks/run.sh` to check the trend calculation. It's a few plain checks, since
XCTest needs full Xcode. Before opening a pull request, also run `./build.sh --install` and check the popover by hand: the session, weekly, trend and model
sections, plus the login card. If you change the UI, refresh the README screenshot (sample data
only, nothing is fetched):

```bash
swift build -c release && .build/release/ClaudeUsageBar --render-preview docs/screenshot.png
swift build -c release && .build/release/ClaudeUsageBar --render-preview docs/needs-you.png --inbox
```

Add `--tab usage` or `--tab needs` to pick the tab, or `--stale` to see the inbox as it looks
while Claude isn't running. You can see the login card by running `claude` and typing
`/logout`.

## License

[MIT](LICENSE): free to use, change and share. Keep the copyright notice, and note that it comes with no warranty.
