import AppKit
import SwiftUI

/// `ClaudeUsageBar --render-preview out.png` draws the real menu bar label and popover
/// with made-up sample numbers and saves them as an image (used for the README screenshot).
/// `--inbox` adds a made-up Agent Inbox (the badge and tabs); `--tab usage|agents` picks the tab drawn;
/// `--stale` draws that inbox as it looks while Claude isn't running.
/// Nothing is fetched and no personal data is shown.
enum PreviewRenderer {
    static var isRequested: Bool { CommandLine.arguments.contains("--render-preview") }

    @MainActor static func render() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--render-preview"), i + 1 < args.count else {
            FileHandle.standardError.write(Data("usage: --render-preview <file.png>\n".utf8))
            return
        }
        let out = URL(fileURLWithPath: args[i + 1])

        let inbox = InboxStore(live: false)
        if args.contains("--inbox") || args.contains("--tab") || args.contains("--stale") {
            inbox.setForPreview(sampleInbox(), live: !args.contains("--stale"))
        }
        let tab: PopoverTab? = args.firstIndex(of: "--tab").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
            .flatMap { ["usage": PopoverTab.usage, "agents": .agents][$0] }
            ?? (inbox.hasFile ? .agents : nil)  // what the app opens on while the sample waits
        let host = NSHostingView(rootView: PreviewScene(store: sampleStore(), inbox: inbox, tab: tab))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()

        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: out)
    }

    /// Two sessions waiting (25 min, 2 h), three working, five done: made up, like the usage numbers.
    private static func sampleInbox() -> InboxStatus {
        let now = Date().timeIntervalSince1970 * 1000
        let min = 60_000.0
        func row(_ id: String, _ name: String, ago: Double, detail: String? = nil, project: String? = nil,
                 surface: String? = nil, open: InboxOpen? = nil) -> InboxRow {
            InboxRow(id: id, name: name, since: now - ago * min, project: project, surface: surface, detail: detail, open: open)
        }
        return InboxStatus(version: 1, at: now, needs: [
            row("a", "Fix flaky upload test", ago: 25, detail: "Allow npm test?", project: "photo-app", surface: "desktop",
                open: InboxOpen(kind: "url", value: "claude://claude.ai/epitaxy/local_demo")),
            row("b", "Restyle settings pane", ago: 125, detail: "Which spacing do you prefer for the rows?", project: "notes-api",
                surface: "terminal", open: InboxOpen(kind: "copy", value: "claude --resume demo-b")),
        ], working: [
            row("w1", "Migrate auth to passkeys", ago: 12, project: "notes-api"),
            row("w2", "Write usage bar checks", ago: 4, project: "photo-app"),
            row("w3", "Draft release notes", ago: 2),
        ], done: 5)
    }

    @MainActor private static func sampleStore() -> UsageStore {
        let now = Date()
        let store = UsageStore(live: false)
        store.plan = "Pro"
        store.snapshot = UsageSnapshot(
            session: Limit(percent: 42, resetsAt: now.addingTimeInterval(2 * 3600 + 15 * 60)),
            weekly: Limit(percent: 18, resetsAt: now.addingTimeInterval(3 * 86400 + 5 * 3600)),
            fetchedAt: now)
        let usage: [(used: Double, peak: Double)?] = [(2, 12), (5, 35), nil, (9, 64), (17, 100), (4, 28), (6, 42)]
        let label = DateFormatter()
        label.dateFormat = "EEE"
        store.trend = usage.enumerated().map { i, u in
            let ago = 6 - i
            let day = Dates.daysAgo(ago)
            return DayBar(id: Dates.dayKey(day), label: ago == 0 ? "Today" : label.string(from: day),
                          used: u?.used, peak: u?.peak, isToday: ago == 0)
        }
        let tokens = [("Opus 5.5", 412_000), ("Sonnet 5.5", 158_000), ("Haiku 5.5", 61_000)]
        let sum = Double(tokens.map(\.1).reduce(0, +))
        store.models = tokens.map { ModelShare(name: $0.0, tokens: $0.1, fraction: Double($0.1) / sum) }
        return store
    }
}

/// A slice of menu bar with the app's label, and the popover open below it.
private struct PreviewScene: View {
    let store: UsageStore
    let inbox: InboxStore
    let tab: PopoverTab?

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 16) {
                MenuBarLabel(store: store, inbox: inbox)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.2)))
                Image(systemName: "wifi")
                Image(systemName: "battery.75percent")
                Text(Dates.weekdayTime(Date()))
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 28)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .background(Color.black.opacity(0.9))

            PopoverView(forcedTab: tab)
                .environmentObject(store)
                .environmentObject(inbox)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.12)))
                .padding(.leading, 150)
                .padding(.trailing, 50)
                .padding(.bottom, 24)
        }
        .frame(width: 520)
        .background(LinearGradient(colors: [Color(red: 0.16, green: 0.2, blue: 0.32), Color(red: 0.32, green: 0.22, blue: 0.36)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}
