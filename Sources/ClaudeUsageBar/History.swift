import Foundation

struct Reading: Codable {
    let t: Date
    let s: Double?
    let w: Double?
    /// When this reading's 5-hour session resets. Missing in readings saved by older versions.
    var r: Date? = nil
    /// When this reading's weekly limit resets. Tells weeks apart even across sleep.
    /// Missing in readings saved by older versions.
    var wr: Date? = nil
}

struct DayBar: Identifiable {
    let id: String
    let label: String
    /// Share of the weekly limit used during this day. The days of a week add up to the weekly %.
    let used: Double?
    /// Highest session % seen during this day, used to colour the bar.
    let peak: Double?
    let isToday: Bool
}

struct DayUsage {
    var used: Double = 0
    var peak: Double = 0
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

    /// Session usage done on each of the last 7 days.
    func last7Days() -> [DayBar] {
        let labelFmt = DateFormatter()
        labelFmt.dateFormat = "EEE"
        let usage = Self.dailyUsage(readings)
        return (0..<7).reversed().map { ago in
            let day = Dates.daysAgo(ago)
            let k = Dates.dayKey(day)
            return DayBar(id: k, label: ago == 0 ? "Today" : labelFmt.string(from: day),
                          used: usage[k]?.used, peak: usage[k]?.peak, isToday: ago == 0)
        }
    }

    /// Credits each rise in weekly % to the day it happened, so a session that runs past
    /// midnight is split between the two days. A new week starts when the weekly reset time
    /// moves on, or (for older readings without one) when the % drops clearly; its usage is
    /// counted from 0. `peak` is the highest session % read that day, for the bar's colour.
    static func dailyUsage(_ readings: [Reading]) -> [String: DayUsage] {
        var days: [String: DayUsage] = [:]
        var prev: Reading?
        var high = 0.0  // highest weekly % so far this week, so a dip and recovery isn't counted twice
        for r in readings.sorted(by: { $0.t < $1.t }) {
            let k = Dates.dayKey(r.t)
            if let s = r.s { days[k, default: DayUsage()].peak = max(days[k]?.peak ?? 0, s) }
            guard let w = r.w else { continue }
            guard let p = prev, let pw = p.w else {
                // The first reading only sets the starting point: usage before it happened on
                // days we have no readings for.
                high = w
                prev = r
                continue
            }
            let newWeek: Bool
            if let rr = r.wr, let pr = p.wr {
                newWeek = abs(rr.timeIntervalSince(pr)) > 3600
            } else {
                newWeek = w < pw - 5
            }
            if newWeek { high = 0 }
            days[k, default: DayUsage()].used += max(0, w - high)
            high = max(high, w)
            prev = r
        }
        return days
    }
}
