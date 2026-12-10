import AppKit
import SwiftUI

enum PopoverTab: Hashable { case usage, agents }

/// The popover's Agents tab: what the Agent Inbox says is waiting on you, and what's still working.
struct AgentsView: View {
    @EnvironmentObject var inbox: InboxStore
    @ObservedObject var ui: PopoverUIState
    let now: Date

    static let maxNeeds = 6
    static let maxWorking = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let s = inbox.status {
                if !inbox.isLive {
                    Text("as of \(Dates.time(Date(timeIntervalSince1970: s.at / 1000))) · Claude isn't running")
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                        .padding(.bottom, 8)
                }
                content(s).opacity(inbox.isLive ? 1 : 0.45)
            } else {
                Text("Waiting for Agent Inbox…").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func content(_ s: InboxStatus) -> some View {
        if s.needs.isEmpty {
            Text("Nothing needs you · \(s.working.count) working · \(s.done) done")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(s.needs.prefix(Self.maxNeeds)) { row in
                    NeedRow(row: row, now: now, isCopied: ui.copiedID == row.id) { open(row) }
                }
                if s.needs.count > Self.maxNeeds {
                    Text("+\(s.needs.count - Self.maxNeeds) more")
                        .font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 4)
                }
            }
            Divider().padding(.vertical, 10)
            working(s)
        }
    }

    private func working(_ s: InboxStatus) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Working · \(s.working.count)").font(.system(size: 11)).foregroundStyle(.secondary)
            ForEach(s.working.prefix(Self.maxWorking)) { row in
                HStack {
                    Text(row.name).font(.system(size: 12)).lineLimit(1)
                    Spacer()
                    Text(Inbox.age(since: row.since, now: now))
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            let more = s.working.count - Self.maxWorking
            Text((more > 0 ? "+\(more) more · " : "") + "\(s.done) done")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    /// A desktop chat opens in Claude; anything else has no link, so its resume command is copied.
    private func open(_ row: InboxRow) {
        guard let o = row.open else { return }
        if o.kind == "url", let url = URL(string: o.value) {
            NSWorkspace.shared.open(url)
        } else if o.kind == "copy" {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(o.value, forType: .string)
            ui.copiedID = row.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [ui] in
                if ui.copiedID == row.id { ui.copiedID = nil }
            }
        }
    }
}

private struct NeedRow: View {
    let row: InboxRow
    let now: Date
    let isCopied: Bool
    let action: () -> Void

    var body: some View {
        let color = Color(nsColor: MenuBarLabel.badgeColor(Inbox.tone(since: row.since, now: now)))
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                Circle().fill(color).frame(width: 7, height: 7).padding(.top, 5)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.name).font(.system(size: 12.5)).lineLimit(1)
                        Spacer()
                        Text(Inbox.age(since: row.since, now: now))
                            .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(color)
                    }
                    if isCopied {
                        Text("Copied — paste in Terminal").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    } else if let d = row.detail {
                        Text(d).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    let meta = [row.project, row.surface.map(Self.surfaceLabel)].compactMap { $0 }
                    if !meta.isEmpty {
                        Text(meta.joined(separator: " · ")).font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(row.open?.kind == "url" ? "Open in Claude" : "Copy the command that resumes it")
    }

    static func surfaceLabel(_ s: String) -> String {
        switch s {
        case "desktop": return "Desktop"
        case "terminal": return "Terminal"
        case "vscode": return "VS Code"
        case "mobile": return "Mobile"
        default: return s
        }
    }
}
