# Architecture

How Claude Usage Bar is put together, for anyone changing the code. For installing and using
the app, see the [README](README.md).

## The big picture

Claude Usage Bar is a single-process SwiftUI menu bar app with no server and no third-party
dependencies. It pulls numbers from two places, keeps a little history on disk, and draws
them in the menu bar and a popover. If the Agent Inbox Claude Code plugin is installed, it
also reads that plugin's status file and shows which sessions are waiting on you.

```mermaid
flowchart LR
    KC[("Keychain<br/>Claude Code login")] -->|token| UC[UsageClient]
    UC -->|"GET /api/oauth/usage"| API[(api.anthropic.com)]
    API -->|session %, weekly %, resets| UC
    LOGS[("~/.claude/projects<br/>*.jsonl logs")] --> MS[ModelStats]
    UC --> US[UsageStore]
    MS --> US
    US --> H[History]
    US --> N[Notifier]
    US --> V["Views<br/>menu bar ring + popover"]
    H -->|7-day trend| US
    N --> NC[(macOS notifications)]
    AI["Agent Inbox plugin<br/>(inside Claude Code)"] -->|writes| SF[("~/.claude/agent-inbox<br/>status.json")]
    SF -->|folder watch| IS[InboxStore]
    IS --> V
```

| Piece | File | Job |
|---|---|---|
| App entry | `App.swift` | Creates the `MenuBarExtra`, the shared `UsageStore`, notification permission and open-at-login on first run |
| `UsageStore` | `UsageStore.swift` | The one source of truth the UI watches. Runs the refresh loop and the login flow |
| `UsageClient` | `UsageClient.swift` | Reads the Claude Code login and calls the usage API. Stateless |
| `ModelStats` | `ModelStats.swift` | Counts tokens per model from Claude Code's local logs |
| `History` | `History.swift` | Saves one reading per refresh and turns them into the 7-day trend: % of the weekly limit used each day, crediting each rise to the day it happened |
| `Notifier` | `Notifier.swift` | 80% / 95% alerts and the "busy window has reset" notice. Also holds settings keys |
| `InboxStore` | `InboxStore.swift` | Watches `~/.claude/agent-inbox` and publishes the Agent Inbox status, whether it's live, and whether there's a file at all |
| `Inbox` | `Inbox.swift` | Parses the status file; liveness, wait ages and amber/red tone. Pure, so `Checks/` covers it |
| Views | `Views.swift` | Menu bar label (with the needs-you badge), popover with its Usage / Agents switch, settings |
| Inbox views | `InboxViews.swift` | The Agents tab: waiting sessions, what's working, opening or copying a session |
| `PreviewRenderer` | `PreviewRenderer.swift` | `--render-preview`: draws the UI with sample data to a PNG |
| Support | `Support.swift` | File paths, retention, date and number formatting |
| Checks | `Checks/` | Plain checks for the daily trend calculation and the inbox file, run with `./Checks/run.sh` |

## How a refresh flows

A refresh runs every 5 minutes, 8 seconds after the Mac wakes, and when you click **Refresh**.

1. **Guard.** `UsageStore.refresh()` returns early if one is already running and marks
   `pendingRefresh`, so a second refresh runs right after instead of overlapping.
2. **Fetch.** `UsageClient.fetch()` reads the token through `/usr/bin/security` (falling back
   to `~/.claude/.credentials.json`) and checks `expiresAt` before sending anything. It then
   calls the API. Errors come back as a small `UsageError` enum.
3. **Store.** On success the raw response is saved to `last-usage.json`, `History` records a
   reading, and `Notifier.evaluate` decides whether to alert. On failure the last numbers stay
   on screen with a plain-language `problem` message. A missing or expired login sets
   `needsLogin`.
4. **Scan.** `ModelStats.scan()` runs on a background task and reads only what's new in each
   log file.
5. **Publish.** `UsageStore` updates its `@Published` properties on the main actor, and
   SwiftUI redraws.

## How the inbox updates

The Agent Inbox plugin's leader session writes `status.json` after a poll whenever it changed,
and otherwise on the first poll at least 20 seconds after the last write: about every 30 seconds
when no inbox pane is open, since it then polls every 15. It writes a temp file and renames it into place, so the file is
never seen half written.

1. **Watch.** `InboxStore` watches the `agent-inbox` folder with a `DispatchSource`. A rename
   changes the folder, so every write shows up. Until the folder exists, it watches `~/.claude`
   for it to appear, and if the folder is deleted it goes back to that.
2. **Read.** Events are debounced by 200 ms, then the file is read and parsed. A file that
   won't parse keeps the last good status. A missing file, or one of a version this app doesn't
   know, clears it, and the Agents switch disappears.
3. **Liveness.** A 30-second timer re-reads and recomputes `isLive` (`at` within 60 s of now).
   No writes means Claude Code isn't running, so within about a minute and a half of Claude
   quitting the badge hides and the tab greys out. The
   same timer redraws the label, so a wait turns the dot red on time.
4. **Draw.** The label draws `● N` into its image while the inbox is live and something waits.
   Each time the popover becomes key it picks the Agents tab if something waits, else Usage.
   The tab shows no count; the badge already does.

## Login flow

The app never touches the login itself. Claude Code owns it.

1. When `needsLogin` is set, the popover shows a login card. **Refresh** becomes "log in, then
   refresh".
2. `startLogin()` writes a small `.command` script to the temp folder and opens it in Terminal.
   The script runs `claude`. Temp is used so macOS doesn't ask for access to Application Support.
3. Every 3 seconds, for up to 10 minutes, the store compares the current token with the one
   from before. When it changes, the store refreshes by itself.

## Data on disk

Everything lives in `~/Library/Application Support/ClaudeUsageBar/` and is pruned after 14 days
(`retentionDays`).

| File | Written by | Holds |
|---|---|---|
| `last-usage.json` | `UsageStore` | Last API response, shown instantly at launch and when offline |
| `readings.json` | `History` | Timestamped session and weekly %, with their reset times |
| `model-stats.json` | `ModelStats` | Tokens per model per day, read offsets per log file, counted message IDs |

Settings live in `UserDefaults` (`local.claude-usage-bar`). The token is never written anywhere.

One file outside that folder is read but never written:

| File | Written by | Holds |
|---|---|---|
| `~/.claude/agent-inbox/status.json` | The Agent Inbox plugin | Sessions that need you (name, question, project, where it runs, since when, how to open it), working sessions, the done count, and `at`, when it was written |

## Design decisions

- **Two state objects.** Usage views read `UsageStore`; the inbox badge and tab read
  `InboxStore`. They're separate because the inbox updates within a second of its file
  changing, while usage refreshes every 5 minutes, and neither depends on the other.
- **The inbox logic lives in the plugin.** The app never decides what "needs you" means. It
  shows the plugin's list in the plugin's order, so the menu bar and the inbox can't disagree.
  It also sends no notifications for waiting sessions, because the plugin already does.
- **Incremental, de-duplicated log scan.** Logs can be hundreds of MB. `ModelStats` remembers
  a byte offset per file, reads new data in 4 MB chunks, and counts each reply once by message
  ID, even if it shows up in several files. Cached re-reads are excluded so totals reflect new
  work.
- **Thread safety by copy and swap.** The scan works on a copy of the state and swaps it in
  under an `NSLock`, so the UI can read totals at any time without waiting.
- **Builds with only the Command Line Tools.** No Xcode project and no `@State` macro, because
  the Command Line Tools lack SwiftUI's macro plugin. Small `ObservableObject` classes stand in.
  `build.sh` assembles the `.app` bundle by hand and ad-hoc signs it.
- **Menu bar label is a drawn image.** A `MenuBarExtra` label only shows one image and one
  text, and won't colour the text, so the "both" setting and the needs-you badge draw rings,
  percentages, the coloured dot and the count into a single `NSImage`. The label has no
  `TimelineView` of its own, because one hangs the offscreen `--render-preview`.
- **Popover sizing.** SwiftUI's menu bar window grows with its content but never shrinks,
  and restores that stale size when it reopens. A small `WindowFitter` view behind the content
  measures itself and resizes the window, keeping the top edge under the menu bar.

## Limits of the design

- The usage endpoint is undocumented and may change. All knowledge of its shape is in
  `UsageSnapshot.parse`, so a change should only need edits there.
- Token counts cover Claude Code on this Mac only. The session and weekly percentages cover
  every surface, because they come from the API.
- History only exists for the times the app was running and refreshing.
- The inbox is only as fresh as the plugin: it updates only while a Claude Code session runs,
  and only on this Mac. A session other than a Claude desktop chat can't be opened directly, so
  clicking it copies `claude --resume <id>`.

## Where to start when changing things

| You want to… | Start in |
|---|---|
| Show a new number from the API | `UsageSnapshot` in `UsageClient.swift`, then `Views.swift` |
| Change refresh timing | `UsageStore.init` |
| Add an alert | `Notifier.evaluate` and a key in `Prefs` |
| Change the popover look | `Views.swift`, then regenerate `docs/screenshot.png` with `--render-preview` |
| Change what's saved | `AppPaths` in `Support.swift` and the owner in the table above |
| Change how the trend is counted | `History.dailyUsage`, then add a case to `Checks/main.swift` |
| Change what the inbox shows | What's in the file: the Agent Inbox plugin. How it's drawn: `InboxViews.swift`, the badge in `MenuBarLabel` |
| Change inbox liveness or colours | `Inbox` in `Inbox.swift`, then `Checks/main.swift` |
