import Foundation

enum AppPaths {
    static let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("ClaudeUsageBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    static let lastUsage = dir.appendingPathComponent("last-usage.json")
    static let readings = dir.appendingPathComponent("readings.json")
    static let modelStats = dir.appendingPathComponent("model-stats.json")
    static let claudeProjects = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/projects", isDirectory: true)
    static let claudeDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude", isDirectory: true)
    /// Written by the Agent Inbox mod, never by this app; the folder is left for the mod to create.
    static let inboxDir = claudeDir.appendingPathComponent("agent-inbox", isDirectory: true)
    static let inboxStatus = inboxDir.appendingPathComponent("status.json")
}

/// How long readings and model totals are kept.
let retentionDays = 14

enum Dates {
    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Parses ISO-8601 timestamps such as "2026-12-06T18:30:00.373324+00:00" or "...Z".
    static func parseISO(_ s: String?) -> Date? {
        guard var s else { return nil }
        if let r = s.range(of: #"\.\d+"#, options: .regularExpression) { s.removeSubrange(r) }
        return iso.date(from: s)
    }

    static func dayKey(_ d: Date) -> String { dayFormatter.string(from: d) }

    static func daysAgo(_ n: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -n, to: Calendar.current.startOfDay(for: Date()))!
    }

    static func countdown(to date: Date) -> String {
        let diff = max(0, Int(date.timeIntervalSinceNow))
        let d = diff / 86400, h = diff % 86400 / 3600, m = diff % 3600 / 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    static func weekdayTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "EEE HH:mm"
        return f.string(from: date)
    }

    static func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}

enum Format {
    static func tokens(_ n: Int) -> String {
        let d = Double(n)
        if d >= 1_000_000 { return String(format: "%.1fM", d / 1_000_000) }
        if d >= 1_000 { return String(format: "%.0fK", d / 1_000) }
        return "\(n)"
    }
}
