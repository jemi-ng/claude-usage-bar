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

print(failures == 0 ? "All checks passed" : "\(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
