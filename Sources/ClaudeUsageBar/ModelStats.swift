import Foundation

struct ModelShare: Identifiable {
    var id: String { name }
    let name: String
    let tokens: Int
    let fraction: Double
}

enum ModelRange: String, CaseIterable, Identifiable {
    case today = "Today"
    case week = "7d"
    var id: String { rawValue }
}

/// Reads Claude Code's local session logs and keeps daily token totals per model.
/// Only new lines are read on each scan; totals older than `retentionDays` are dropped.
/// Tokens counted = input + cache writes + output (cached re-reads are left out).
final class ModelStats {
    struct State: Codable {
        var offsets: [String: UInt64] = [:]
        /// Message ids already counted (any file) → their day, so repeats in resumed sessions count once.
        var countedIds: [String: String] = [:]
        var days: [String: [String: Int]] = [:]
    }

    private let lock = NSLock()
    private var current = State()
    /// Thread-safe copy: scan() runs in the background while the popover reads totals.
    private var state: State {
        lock.lock(); defer { lock.unlock() }
        return current
    }
    private let usageNeedle = Data("\"usage\"".utf8)
    private static let chunkSize = 4 * 1024 * 1024

    init() {
        if let data = try? Data(contentsOf: AppPaths.modelStats),
           let s = try? JSONDecoder().decode(State.self, from: data) {
            current = s
        }
    }

    /// Must not run twice at once (UsageStore only runs one refresh at a time).
    func scan() {
        let cutoffDate = Dates.daysAgo(retentionDays - 1)
        let cutoffKey = Dates.dayKey(cutoffDate)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        var st = state
        var seen = Set<String>()

        if let en = FileManager.default.enumerator(at: AppPaths.claudeProjects, includingPropertiesForKeys: keys) {
            for case let file as URL in en where file.pathExtension == "jsonl" {
                let path = file.path
                seen.insert(path)
                let vals = try? file.resourceValues(forKeys: Set(keys))
                let size = UInt64(vals?.fileSize ?? 0)

                // A log we've never seen that hasn't changed within the window: skip it entirely.
                if st.offsets[path] == nil, let m = vals?.contentModificationDate, m < cutoffDate {
                    st.offsets[path] = size
                    continue
                }
                var offset = st.offsets[path] ?? 0
                if size < offset { offset = 0 }
                if size == offset { continue }

                guard let h = try? FileHandle(forReadingFrom: file) else { continue }
                defer { try? h.close() }
                try? h.seek(toOffset: offset)
                // Read in chunks; a partial last line is carried into the next chunk.
                var carry = Data()
                while let chunk = try? h.read(upToCount: Self.chunkSize), !chunk.isEmpty {
                    carry.append(chunk)
                    guard let lastNL = carry.lastIndex(of: 0x0A) else { continue }
                    let complete = carry[carry.startIndex...lastNL]
                    for line in complete.split(separator: 0x0A) {
                        process(Data(line), into: &st, cutoffKey: cutoffKey)
                    }
                    offset += UInt64(complete.count)
                    carry = Data(carry[carry.index(after: lastNL)...])
                }
                st.offsets[path] = offset
            }
        }

        st.offsets = st.offsets.filter { seen.contains($0.key) }
        st.days = st.days.filter { $0.key >= cutoffKey }
        st.countedIds = st.countedIds.filter { $0.value >= cutoffKey }
        lock.lock(); current = st; lock.unlock()
        if let data = try? JSONEncoder().encode(st) {
            try? data.write(to: AppPaths.modelStats, options: .atomic)
        }
    }

    private func process(_ line: Data, into st: inout State, cutoffKey: String) {
        guard line.range(of: usageNeedle) != nil,
              let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              obj["type"] as? String == "assistant",
              let msg = obj["message"] as? [String: Any],
              let model = msg["model"] as? String, !model.hasPrefix("<"),
              let usage = msg["usage"] as? [String: Any],
              let ts = Dates.parseISO(obj["timestamp"] as? String)
        else { return }

        let key = Dates.dayKey(ts)
        guard key >= cutoffKey else { return }
        // Claude Code writes one line per reply part (and resumed sessions repeat lines): count each reply once.
        if let id = (msg["id"] as? String) ?? (obj["requestId"] as? String) {
            if st.countedIds[id] != nil { return }
            st.countedIds[id] = key
        }
        let n = ["input_tokens", "cache_creation_input_tokens", "output_tokens"]
            .reduce(0) { $0 + ((usage[$1] as? NSNumber)?.intValue ?? 0) }
        guard n > 0 else { return }
        st.days[key, default: [:]][Self.displayName(model), default: 0] += n
    }

    func shares(for range: ModelRange) -> [ModelShare] {
        let fromKey = Dates.dayKey(Dates.daysAgo(range == .today ? 0 : 6))
        var totals: [String: Int] = [:]
        for (day, models) in state.days where day >= fromKey {
            for (m, n) in models { totals[m, default: 0] += n }
        }
        let sum = totals.values.reduce(0, +)
        guard sum > 0 else { return [] }
        return totals.map { ModelShare(name: $0.key, tokens: $0.value, fraction: Double($0.value) / Double(sum)) }
            .sorted { $0.tokens > $1.tokens }
    }

    /// "claude-opus-5-5" → "Opus 5.5", "claude-3-5-haiku-20241022" → "Haiku 3.5".
    static func displayName(_ raw: String) -> String {
        let parts = raw.lowercased().split(separator: "-").map(String.init)
        let families = ["opus", "sonnet", "haiku", "fable"]
        guard let fi = parts.firstIndex(where: { families.contains($0) }) else { return raw }
        let isVersion: (String) -> Bool = { $0.count <= 2 && Int($0) != nil }
        var version = Array(parts[(fi + 1)...].prefix(while: isVersion))
        if version.isEmpty { version = parts[..<fi].filter(isVersion) }
        let name = parts[fi].capitalized
        return version.isEmpty ? name : "\(name) \(version.joined(separator: "."))"
    }
}
