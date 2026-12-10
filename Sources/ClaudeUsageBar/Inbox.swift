import Foundation

// The Agent Inbox status file (`~/.claude/agent-inbox/status.json`), written by the Agent Inbox mod
// inside Claude Code. Foundation only, so `Checks/` can compile it. Times in the file are epoch ms.

struct InboxOpen: Decodable, Equatable {
    /// "url" opens `value`; "copy" puts `value` (a `claude --resume` command) on the clipboard.
    let kind: String
    let value: String
}

struct InboxRow: Decodable, Identifiable, Equatable {
    let id: String
    let name: String
    let since: Double
    let project: String?
    let surface: String?
    let detail: String?
    let open: InboxOpen?
}

struct InboxStatus: Decodable, Equatable {
    let version: Int
    let at: Double
    let needs: [InboxRow]
    let working: [InboxRow]
    let done: Int
}

enum WaitTone { case amber, red }

/// What reading the status file found.
enum InboxRead: Equatable {
    case ok(InboxStatus)
    /// A version this app doesn't know: treated as no inbox, so no dead tab lingers after a format change.
    case unsupported
    /// Not a whole status file, such as one being written by another tool: keep the last good status.
    case malformed

    var status: InboxStatus? { if case .ok(let s) = self { return s } else { return nil } }
}

enum Inbox {
    /// The inbox rewrites the file at least every 20 s while Claude runs; older than this, it has stopped.
    static let liveWindow: TimeInterval = 60

    private struct Versioned: Decodable { let version: Int }

    static func read(_ data: Data) -> InboxRead {
        guard let v = try? JSONDecoder().decode(Versioned.self, from: data) else { return .malformed }
        guard v.version == 1 else { return .unsupported }
        guard let s = try? JSONDecoder().decode(InboxStatus.self, from: data) else { return .malformed }
        return .ok(s)
    }

    /// The status, or nil for a file of another version or one that's part written.
    static func parse(_ data: Data) -> InboxStatus? { read(data).status }

    static func isLive(_ s: InboxStatus, now: Date) -> Bool {
        abs(now.timeIntervalSince1970 - s.at / 1000) < liveWindow
    }

    private static func minutes(since: Double, now: Date) -> Int {
        max(0, Int((now.timeIntervalSince1970 - since / 1000) / 60))
    }

    /// Amber under 30 min, red from 30 min: the inbox's own rule.
    static func tone(since: Double, now: Date) -> WaitTone {
        minutes(since: since, now: now) < 30 ? .amber : .red
    }

    /// `25 min`, `2 h`, `3 d`, each rounded down, never under 1 min.
    static func age(since: Double, now: Date) -> String {
        let mins = max(1, minutes(since: since, now: now))
        let hours = mins / 60
        return mins < 60 ? "\(mins) min" : hours < 24 ? "\(hours) h" : "\(hours / 24) d"
    }

    /// The tone of the longest wait, or nil when nothing waits.
    static func longestTone(_ s: InboxStatus, now: Date) -> WaitTone? {
        guard let oldest = s.needs.map(\.since).min() else { return nil }
        return tone(since: oldest, now: now)
    }
}
