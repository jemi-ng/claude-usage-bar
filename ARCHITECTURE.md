# Architecture

How Claude Usage Bar is put together, for anyone changing the code. For installing and using
the app, see the [README](README.md).

## The big picture

Claude Usage Bar is a single-process SwiftUI menu bar app with no server and no third-party
dependencies. It pulls numbers from two places, keeps a little history on disk, and draws
them in the menu bar and a popover.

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
```

| Piece | File | Job |
|---|---|---|
| App entry | `App.swift` | Creates the `MenuBarExtra`, the shared `UsageStore`, notification permission and open-at-login on first run |
| `UsageStore` | `UsageStore.swift` | The one source of truth the UI watches. Runs the refresh loop and the login flow |
| `UsageClient` | `UsageClient.swift` | Reads the Claude Code login and calls the usage API. Stateless |
| `ModelStats` | `ModelStats.swift` | Counts tokens per model from Claude Code's local logs |
| `History` | `History.swift` | Saves one reading per refresh and turns them into the 7-day trend: % of the weekly limit used each day, crediting each rise to the day it happened |
| `Notifier` | `Notifier.swift` | 80% / 95% alerts and the "busy window has reset" notice. Also holds settings keys |
| Views | `Views.swift` | Menu bar label, popover, settings |
| `PreviewRenderer` | `PreviewRenderer.swift` | `--render-preview`: draws the UI with sample data to a PNG |
| Support | `Support.swift` | File paths, retention, date and number formatting |
| Checks | `Checks/` | Plain checks for the daily trend calculation, run with `./Checks/run.sh` |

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

## Design decisions

- **One state object.** Every view reads `UsageStore`. Nothing else is shared, which keeps
  refresh ordering easy to reason about.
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
  text, so the "both" setting draws both rings and both percentages into a single `NSImage`.
- **Popover sizing.** SwiftUI's menu bar window grows with its content but never shrinks,
  and restores that stale size when it reopens. A small `WindowFitter` view behind the content
  measures itself and resizes the window, keeping the top edge under the menu bar.

## Limits of the design

- The usage endpoint is undocumented and may change. All knowledge of its shape is in
  `UsageSnapshot.parse`, so a change should only need edits there.
- Token counts cover Claude Code on this Mac only. The session and weekly percentages cover
  every surface, because they come from the API.
- History only exists for the times the app was running and refreshing.

## Where to start when changing things

| You want to… | Start in |
|---|---|
| Show a new number from the API | `UsageSnapshot` in `UsageClient.swift`, then `Views.swift` |
| Change refresh timing | `UsageStore.init` |
| Add an alert | `Notifier.evaluate` and a key in `Prefs` |
| Change the popover look | `Views.swift`, then regenerate `docs/screenshot.png` with `--render-preview` |
| Change what's saved | `AppPaths` in `Support.swift` and the owner in the table above |
| Change how the trend is counted | `History.dailyUsage`, then add a case to `Checks/main.swift` |
