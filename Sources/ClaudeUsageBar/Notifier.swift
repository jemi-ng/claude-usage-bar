import Foundation
import UserNotifications

enum Prefs {
    static let alert80 = "alert80"
    static let alert95 = "alert95"
    static let alertReset = "alertReset"
    static let sentAlerts = "sentAlerts"
    static let loginSetupDone = "loginSetupDone"
    static let menuBarShows = "menuBarShows"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [alert80: true, alert95: true, alertReset: true,
                                                  menuBarShows: MenuBarShows.session.rawValue])
    }
}

/// Which limit the menu bar shows.
enum MenuBarShows: String, CaseIterable, Identifiable {
    case session, weekly, both, higher
    var id: String { rawValue }
    var label: String {
        switch self {
        case .session: return "Current session"
        case .weekly: return "Weekly"
        case .both: return "Both (session, then weekly)"
        case .higher: return "Whichever is higher"
        }
    }
}

/// Session % at or above which a window counts as "busy", so its reset is worth a notification.
let busyWindowPercent = 50.0

enum Notifier {
    static var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    static func requestPermission() {
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func evaluate(_ snap: UsageSnapshot) {
        let d = UserDefaults.standard
        var sent = Set(d.stringArray(forKey: Prefs.sentAlerts) ?? [])

        let limits: [(String, String, Limit?)] = [
            ("session", "5-hour session", snap.session),
            ("weekly", "weekly limit", snap.weekly),
        ]
        let thresholds: [(Double, String)] = [(95, Prefs.alert95), (80, Prefs.alert80)]

        for (kind, label, limit) in limits {
            guard let limit else { continue }
            // Round to 10 minutes so small shifts in resets_at don't count as a new window;
            // without a reset time, fall back to the window length the fetch falls in.
            let window: Int
            if let r = limit.resetsAt {
                window = Int((r.timeIntervalSince1970 / 600).rounded()) * 600
            } else {
                let length = kind == "session" ? 5 * 3600.0 : 7 * 86400.0
                window = Int(snap.fetchedAt.timeIntervalSince1970 / length) * Int(length)
            }
            // Only the highest crossed threshold notifies, once per window.
            for (th, pref) in thresholds where limit.percent >= th {
                let key = "\(kind)-\(Int(th))-\(window)"
                if !sent.contains(key) {
                    if d.bool(forKey: pref) {
                        var when = ""
                        if let r = limit.resetsAt { when = " It resets in \(Dates.countdown(to: r))." }
                        post(id: key, title: "Claude \(label) at \(Int(limit.percent.rounded()))%",
                             body: "You've used \(Int(th))% or more.\(when)")
                    }
                    // Mark lower thresholds as handled too, so they don't fire afterwards.
                    for (t2, _) in thresholds where t2 <= th { sent.insert("\(kind)-\(Int(t2))-\(window)") }
                }
                break
            }
        }
        d.set(Array(sent.sorted().suffix(60)), forKey: Prefs.sentAlerts)

        scheduleResetNotice(snap.session)
    }

    private static func scheduleResetNotice(_ session: Limit?) {
        center.getPendingNotificationRequests { pending in
            let old = pending.map(\.identifier).filter { $0.hasPrefix("reset-") }
            guard UserDefaults.standard.bool(forKey: Prefs.alertReset),
                  let s = session, s.percent >= busyWindowPercent,
                  let at = s.resetsAt, at.timeIntervalSinceNow > 1
            else {
                center.removePendingNotificationRequests(withIdentifiers: old)
                return
            }
            let id = "reset-\(Int(at.timeIntervalSince1970))"
            center.removePendingNotificationRequests(withIdentifiers: old.filter { $0 != id })
            if old.contains(id) { return }
            let content = UNMutableNotificationContent()
            content.title = "Your 5-hour Claude window has reset"
            content.body = "You're back to a full session."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: at.timeIntervalSinceNow, repeats: false)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    static func post(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}
