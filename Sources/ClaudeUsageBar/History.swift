import Foundation

struct Reading: Codable {
    let t: Date
    let s: Double?
    let w: Double?
}

struct DayBar: Identifiable {
    let id: String
    let label: String
    let peak: Double?
    let isToday: Bool
}

/// Usage readings saved every refresh, kept for `retentionDays`.
final class History {
    private(set) var readings: [Reading] = []

    init() {
        if let data = try? Data(contentsOf: AppPaths.readings) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .secondsSince1970
            readings = (try? dec.decode([Reading].self, from: data)) ?? []
        }
        prune()
    }

    func add(_ r: Reading) {
        readings.append(r)
        prune()
        save()
    }

    private func prune() {
        let cutoff = Dates.daysAgo(retentionDays - 1)
        readings.removeAll { $0.t < cutoff }
    }

    private func save() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        if let data = try? enc.encode(readings) {
            try? data.write(to: AppPaths.readings, options: .atomic)
        }
    }

    /// Highest 5-hour session % on each of the last 7 days.
    func last7Days() -> [DayBar] {
        let labelFmt = DateFormatter()
        labelFmt.dateFormat = "EEE"
        var peaks: [String: Double] = [:]
        for r in readings {
            guard let s = r.s else { continue }
            let k = Dates.dayKey(r.t)
            peaks[k] = max(peaks[k] ?? 0, s)
        }
        return (0..<7).reversed().map { ago in
            let day = Dates.daysAgo(ago)
            let k = Dates.dayKey(day)
            return DayBar(id: k, label: ago == 0 ? "Today" : labelFmt.string(from: day), peak: peaks[k], isToday: ago == 0)
        }
    }
}
