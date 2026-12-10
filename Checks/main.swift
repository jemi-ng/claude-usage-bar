// Run with: ./Checks/run.sh
// Plain asserts instead of XCTest, which needs full Xcode.
import Foundation

func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

func expect(_ got: Double?, _ want: Double?, _ what: String) {
    let ok = (got == nil && want == nil) || (got != nil && want != nil && abs(got! - want!) < 0.01)
    print(ok ? "PASS" : "FAIL", what, "got", got.map { "\($0)" } ?? "nil", "want", want.map { "\($0)" } ?? "nil")
    if !ok { failures += 1 }
}
var failures = 0

// A session that starts Wed evening and runs past midnight, then a new session on Thu.
// Bars show weekly % used that day; colour comes from the day's highest session %.
let readings = [
    Reading(t: at(9, 21), s: 0, w: 0),
    Reading(t: at(9, 23, 0), s: 80, w: 10),
    Reading(t: at(9, 23, 55), s: 88, w: 11),
    Reading(t: at(10, 0, 30), s: 97, w: 12),   // same session, after midnight
    Reading(t: at(10, 2, 5), s: 0, w: 12),     // session reset
    Reading(t: at(10, 3, 0), s: 40, w: 15),
]
let days = History.dailyUsage(readings)
expect(days[Dates.dayKey(at(9, 12))]?.used, 11, "Wed counts the weekly % used on Wed")
expect(days[Dates.dayKey(at(10, 12))]?.used, 4, "Thu counts only what was used after midnight")
expect(days[Dates.dayKey(at(10, 12))]?.peak, 97, "Thu knows a session reached 97%")
expect(days[Dates.dayKey(at(9, 12))]?.peak, 88, "Wed knows its highest session reading")

// The weekly limit resets: the new week's usage counts from 0.
let newWeek = [
    Reading(t: at(13, 9), s: 50, w: 90),
    Reading(t: at(13, 18), s: 10, w: 5),
]
expect(History.dailyUsage(newWeek)[Dates.dayKey(at(13, 12))]?.used, 5, "A weekly reset counts the new week from 0, and the first reading is only a starting point")

// The Mac slept through a weekly reset and the new week is already past the old value.
let slept = [
    Reading(t: at(14, 9), s: 30, w: 30, wr: at(15, 0)),
    Reading(t: at(16, 9), s: 50, w: 40, wr: at(22, 0)),  // different weekly reset = new week
]
expect(History.dailyUsage(slept)[Dates.dayKey(at(16, 12))]?.used, 40, "A changed weekly reset time starts a new week")

// Small wobbles down don't count as a reset, or count twice.
let wobble = [
    Reading(t: at(12, 8), s: 40, w: 0),
    Reading(t: at(12, 9), s: 50, w: 20),
    Reading(t: at(12, 9, 5), s: 50, w: 19.5),
    Reading(t: at(12, 9, 10), s: 55, w: 25),
]
expect(History.dailyUsage(wobble)[Dates.dayKey(at(12, 12))]?.used, 25, "A tiny dip is not a reset")

// MARK: - Agent Inbox status file

func expectEq<T: Equatable>(_ got: T, _ want: T, _ what: String) {
    let ok = got == want
    print(ok ? "PASS" : "FAIL", what, "got", "\(got)", "want", "\(want)")
    if !ok { failures += 1 }
}

let inboxNow = Date(timeIntervalSince1970: 1_796_912_000)
let nowMs = inboxNow.timeIntervalSince1970 * 1000
func inboxJSON(at: Double, version: Int = 1) -> Data {
    Data("""
    {"version": \(version), "at": \(at),
     "needs": [
       {"id": "a", "name": "Fix flaky upload test", "detail": "Allow npm test?", "since": \(nowMs - 25 * 60_000),
        "project": "photo-app", "surface": "desktop", "open": {"kind": "url", "value": "claude://claude.ai/epitaxy/local_a"}},
       {"id": "b", "name": "Restyle settings", "since": \(nowMs - 45 * 60_000), "open": {"kind": "copy", "value": "claude --resume b"}}
     ],
     "working": [{"id": "w", "name": "Migrate auth", "since": \(nowMs - 12 * 60_000)}],
     "done": 5}
    """.utf8)
}

let good = Inbox.parse(inboxJSON(at: nowMs))
expectEq(good?.needs.count, 2, "parse reads every needs row")
expectEq(good?.working.count, 1, "parse reads working rows")
expectEq(good?.done, 5, "parse reads the done count")
expectEq(good?.needs[1].detail, nil, "a row without detail decodes")
expectEq(good?.needs[0].open?.kind, "url", "a row keeps how to open it")
expectEq(Inbox.parse(inboxJSON(at: nowMs, version: 2)) == nil, true, "an unknown version reads as no inbox")
expectEq(Inbox.parse(Data("{\"version\": 1, \"at\": ".utf8)) == nil, true, "a part-written file reads as nothing")

expectEq(Inbox.read(inboxJSON(at: nowMs)).status?.done, 5, "read gives a good v1 file's status")
expectEq(Inbox.read(inboxJSON(at: nowMs, version: 2)), .unsupported, "a newer version is unsupported, not malformed")
expectEq(Inbox.read(Data("{\"version\": 1, \"at\": ".utf8)), .malformed, "a part-written file is malformed")
expectEq(Inbox.read(Data("not json".utf8)), .malformed, "junk is malformed")

func status(at: Double) -> InboxStatus { Inbox.parse(inboxJSON(at: at))! }
expectEq(Inbox.isLive(status(at: nowMs - 59_000), now: inboxNow), true, "59 s old is live")
expectEq(Inbox.isLive(status(at: nowMs - 61_000), now: inboxNow), false, "61 s old is stale")
expectEq(Inbox.isLive(status(at: nowMs - 86_400_000), now: inboxNow), false, "yesterday's file with sessions waiting is not live")
expectEq(Inbox.isLive(status(at: nowMs + 120_000), now: inboxNow), false, "a file dated 2 min ahead is not live")

func sinceAgo(_ seconds: Double) -> Double { nowMs - seconds * 1000 }
expectEq(Inbox.tone(since: sinceAgo(29 * 60), now: inboxNow), .amber, "29 min waits amber")
expectEq(Inbox.tone(since: sinceAgo(30 * 60), now: inboxNow), .red, "30 min waits red")
expectEq(Inbox.age(since: sinceAgo(30), now: inboxNow), "1 min", "under a minute reads 1 min")
expectEq(Inbox.age(since: sinceAgo(25 * 60), now: inboxNow), "25 min", "25 min")
expectEq(Inbox.age(since: sinceAgo(125 * 60), now: inboxNow), "2 h", "125 min reads 2 h")
expectEq(Inbox.age(since: sinceAgo(50 * 3600), now: inboxNow), "2 d", "50 h reads 2 d")
expectEq(Inbox.longestTone(good!, now: inboxNow), .red, "the longest wait sets the badge tone")
let empty = Inbox.parse(Data("{\"version\": 1, \"at\": \(nowMs), \"needs\": [], \"working\": [], \"done\": 0}".utf8))!
expectEq(Inbox.longestTone(empty, now: inboxNow), nil, "nothing waiting has no tone")

print(failures == 0 ? "All checks passed" : "\(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
