import XCTest
@testable import BackupCore

final class DayStatusTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return c
    }()

    private func local(_ text: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: text)!
    }

    private func settings(_ change: (inout DeviceSettings) -> Void = { _ in }) -> DeviceSettings {
        var s = DeviceSettings(
            enabled: true, frequency: .daily, windowEnabled: true,
            windowStartMinute: 20 * 60, windowEndMinute: 23 * 60, minIntervalHours: 0)
        change(&s)
        return s
    }

    private func status(_ now: String, last: String?, _ s: DeviceSettings? = nil) -> DayStatus {
        DayStatus.evaluate(now: local(now), calendar: calendar, settings: s ?? settings(), lastBackup: last.map(local))
    }

    func testOffDevicesAreNeverScheduled() {
        XCTAssertEqual(status("2026-12-07 21:00", last: nil, settings { $0.enabled = false }), DayStatus(scheduled: false, done: false))
    }

    func testWindowNotOpenedYet() {
        XCTAssertEqual(status("2026-12-07 12:00", last: "2026-12-06 21:00"), DayStatus(scheduled: true, done: false, due: false))
    }

    func testBackupEarlierTodayCountsBeforeTheWindowOpens() {
        // Finder backup at 13:33, window 20:00–23:00: ✓ for the whole calendar day.
        XCTAssertEqual(status("2026-12-07 13:46", last: "2026-12-07 13:33"), DayStatus(scheduled: true, done: true, due: false))
        XCTAssertEqual(status("2026-12-07 00:10", last: "2026-12-06 23:59").done, false, "yesterday doesn't count")
    }

    func testEveryHoursNotScheduledBeforeTheWindowOpens() {
        let s = settings { $0.frequency = .everyHours; $0.everyHours = 6 }
        XCTAssertEqual(status("2026-12-07 12:00", last: "2026-12-07 11:00", s), DayStatus(scheduled: false, done: false))
    }

    func testOpenWindowNotDoneThenDone() {
        XCTAssertEqual(status("2026-12-07 20:30", last: "2026-12-06 21:00"), DayStatus(scheduled: true, done: false))
        XCTAssertEqual(status("2026-12-07 21:30", last: "2026-12-07 21:14"), DayStatus(scheduled: true, done: true))
    }

    func testStaysDoneAfterTheWindowClosesUntilMidnight() {
        XCTAssertEqual(status("2026-12-07 23:50", last: "2026-12-07 21:14").done, true)
        XCTAssertEqual(status("2026-12-08 08:00", last: "2026-12-07 21:14"), DayStatus(scheduled: true, done: false, due: false), "reset at midnight")
    }

    func testManualBackupEarlierTheSameDayCounts() {
        XCTAssertEqual(status("2026-12-07 20:10", last: "2026-12-07 09:00"), DayStatus(scheduled: true, done: true))
    }

    func testWindowPastMidnightBelongsToTheDayItStarted() {
        let s = settings { $0.windowStartMinute = 22 * 60; $0.windowEndMinute = 2 * 60 }
        XCTAssertEqual(status("2026-12-08 01:00", last: "2026-12-07 22:30", s), DayStatus(scheduled: true, done: true))
        XCTAssertEqual(status("2026-12-08 01:00", last: "2026-12-06 22:30", s), DayStatus(scheduled: true, done: false))
        XCTAssertEqual(status("2026-12-08 03:00", last: "2026-12-07 22:30", s), DayStatus(scheduled: true, done: false, due: false), "yesterday's window is over")
    }

    func testNoWindowCountsPerDay() {
        let s = settings { $0.windowEnabled = false }
        XCTAssertEqual(status("2026-12-07 00:05", last: "2026-12-06 12:00", s), DayStatus(scheduled: true, done: false))
        XCTAssertEqual(status("2026-12-07 15:00", last: "2026-12-07 09:00", s), DayStatus(scheduled: true, done: true))
    }

    func testWeeklyOnlyOnItsDays() {
        // 2026-12-07 is a Monday (weekday 2).
        let monday = settings { $0.frequency = .weekly; $0.weeklyDays = [2] }
        let tuesday = settings { $0.frequency = .weekly; $0.weeklyDays = [3] }
        XCTAssertTrue(status("2026-12-07 21:00", last: nil, monday).scheduled)
        XCTAssertFalse(status("2026-12-07 21:00", last: nil, tuesday).scheduled)
    }

    func testEveryHoursNeedsABackupSinceTheWindowOpened() {
        let s = settings { $0.frequency = .everyHours; $0.everyHours = 6 }
        XCTAssertEqual(status("2026-12-07 21:00", last: "2026-12-07 08:00", s), DayStatus(scheduled: true, done: false))
        XCTAssertEqual(status("2026-12-07 21:00", last: "2026-12-07 20:30", s), DayStatus(scheduled: true, done: true))
    }
}
