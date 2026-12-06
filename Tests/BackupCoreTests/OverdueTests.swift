import XCTest
@testable import BackupCore

final class OverdueTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }()

    private func local(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }

    /// Daily, window 20:00-23:00, no minimum interval.
    private func settings(_ change: (inout DeviceSettings) -> Void = { _ in }) -> DeviceSettings {
        var s = DeviceSettings(
            enabled: true, frequency: .daily, windowEnabled: true,
            windowStartMinute: 20 * 60, windowEndMinute: 23 * 60, minIntervalHours: 0)
        change(&s)
        return s
    }

    private func missed(
        _ now: String, _ s: DeviceSettings? = nil, last: String? = nil, floor: String? = nil
    ) -> Int {
        OverdueCalculator.missedWindows(
            now: local(now), calendar: calendar, settings: s ?? settings(),
            lastBackup: last.map(local), floor: floor.map(local))
    }

    // MARK: Daily with a window

    func testDailyWindowsThatPassedWithoutABackupAreCounted() {
        // Backed up on 30 Nov evening; the windows of 1, 2, 3 Dec passed; 4 Dec's has not started.
        XCTAssertEqual(missed("2026-12-04 12:00", last: "2026-11-30 21:00"), 3)
        // During 4 Dec's window it is still open, not missed.
        XCTAssertEqual(missed("2026-12-04 21:00", last: "2026-11-30 21:00"), 3)
        // After it: missed too.
        XCTAssertEqual(missed("2026-12-04 23:01", last: "2026-11-30 21:00"), 4)
    }

    func testBackedUpToday() {
        XCTAssertEqual(missed("2026-12-04 21:30", last: "2026-12-04 21:00"), 0)
        XCTAssertEqual(missed("2026-12-05 12:00", last: "2026-12-04 21:00"), 0)
        XCTAssertEqual(missed("2026-12-05 23:30", last: "2026-12-04 21:00"), 1)
    }

    func testABackupBeforeTheWindowCountsForThatDay() {
        // Same rule as the scheduler: a backup any time on the day satisfies that day's window.
        XCTAssertEqual(missed("2026-12-04 23:30", last: "2026-12-04 08:00"), 0)
    }

    func testManualBackupsCountLikeAnyOther() {
        // The date is just "last backup", whoever made it.
        XCTAssertEqual(missed("2026-12-03 23:30", last: "2026-12-03 14:00"), 0)
    }

    func testWindowPastMidnight() {
        let s = settings { $0.windowStartMinute = 22 * 60; $0.windowEndMinute = 2 * 60 }
        // The window of 3 Dec runs 22:00 -> 02:00 on the 4th. A backup at 01:00 on the 4th is inside it.
        XCTAssertEqual(missed("2026-12-04 03:00", s, last: "2026-12-04 01:00"), 0)
        // A backup on the evening of the 2nd covers the 2nd's window only; the 3rd's window passed.
        XCTAssertEqual(missed("2026-12-04 03:00", s, last: "2026-12-02 21:00"), 1)
        // Window still open at 01:00 on the 4th: not missed yet.
        XCTAssertEqual(missed("2026-12-04 01:00", s, last: "2026-12-02 21:00"), 0)
    }

    func testNoWindowMeansWholeDaysThatPassAtMidnight() {
        let s = settings { $0.windowEnabled = false }
        XCTAssertEqual(missed("2026-12-04 12:00", s, last: "2026-12-01 10:00"), 2, "2 and 3 Dec; today is not over")
        XCTAssertEqual(missed("2026-12-04 12:00", s, last: "2026-12-04 08:00"), 0)
    }

    func testMinimumIntervalThatKeepsAWindowClosedIsNotCounted() {
        // Last backup 3 Dec 22:00, 48 h minimum: allowed again from 5 Dec 22:00. The window of 4 Dec could
        // never run (not counted); the one of 5 Dec (22:00-23:00) could, and passed.
        let s = settings { $0.minIntervalHours = 48 }
        XCTAssertEqual(missed("2026-12-06 12:00", s, last: "2026-12-03 22:00"), 1)
    }

    // MARK: Weekly and every N hours

    func testWeeklyCountsOnlySelectedDays() {
        // 2026-12-07 is a Monday. Mon + Wed selected. Last backup Mon 7 Dec; now Mon 14 Dec noon.
        let s = settings { $0.frequency = .weekly; $0.weeklyDays = [2, 4] }
        XCTAssertEqual(missed("2026-12-14 12:00", s, last: "2026-12-07 21:00"), 1, "Wed 9 Dec only")
        XCTAssertEqual(missed("2026-12-14 23:30", s, last: "2026-12-07 21:00"), 2, "plus Mon 14 Dec")
        XCTAssertEqual(missed("2026-12-14 23:30", settings { $0.frequency = .weekly; $0.weeklyDays = [] }, last: "2026-12-07 21:00"), 0)
    }

    func testEveryHoursWithoutAWindowCountsFullPeriods() {
        let s = settings { $0.frequency = .everyHours; $0.everyHours = 6; $0.windowEnabled = false }
        XCTAssertEqual(missed("2026-12-04 17:59", s, last: "2026-12-04 12:00"), 0, "due at 18:00, not passed yet")
        XCTAssertEqual(missed("2026-12-04 23:59", s, last: "2026-12-04 12:00"), 0, "still within the first period")
        XCTAssertEqual(missed("2026-12-05 00:00", s, last: "2026-12-04 12:00"), 1)
        XCTAssertEqual(missed("2026-12-05 12:00", s, last: "2026-12-04 12:00"), 3)
    }

    func testEveryHoursWithAWindowCountsWindowsAfterItBecameDue() {
        let s = settings { $0.frequency = .everyHours; $0.everyHours = 24 }
        // Due 2 Dec 21:00; windows ending after that: 2 Dec 23:00 (start = due 21:00 < 23:00), 3 Dec.
        XCTAssertEqual(missed("2026-12-04 12:00", s, last: "2026-12-01 21:00"), 2)
        // Not yet due at all.
        XCTAssertEqual(missed("2026-12-02 12:00", s, last: "2026-12-01 21:00"), 0)
    }

    // MARK: Never backed up

    func testNeverBackedUpCountsFromTheFloor() {
        XCTAssertEqual(missed("2026-12-04 12:00", floor: "2026-12-01 10:00"), 3, "1, 2, 3 Dec")
        XCTAssertEqual(missed("2026-12-04 12:00", floor: "2026-12-04 10:00"), 0)
        XCTAssertEqual(missed("2026-12-04 12:00"), 0, "no anchor at all: can't tell")
    }

    func testAWindowThatWasOpenWhenAutomaticBackupsWereSwitchedOnCounts() {
        XCTAssertEqual(missed("2026-12-04 12:00", floor: "2026-12-03 22:00"), 1)
    }

    func testAutomaticSinceBoundsTheCountOfAnOldBackup() {
        let s = settings { $0.automaticSince = local("2026-12-02 09:00") }
        let status = OverdueCalculator.status(
            now: local("2026-12-04 12:00"), calendar: calendar, settings: s,
            lastBackup: local("2026-11-20 21:00"), firstSeen: local("2026-11-01 10:00"))
        XCTAssertEqual(status?.behind, 2, "2 and 3 Dec, not the windows before it was switched on")
        XCTAssertEqual(status?.since, local("2026-11-20 21:00"))
    }

    func testStatusForANeverBackedUpDeviceUsesTheLaterOfEnabledAndFirstSeen() {
        let s = settings { $0.automaticSince = local("2026-11-01 09:00") }
        let status = OverdueCalculator.status(
            now: local("2026-12-04 12:00"), calendar: calendar, settings: s,
            lastBackup: nil, firstSeen: local("2026-12-02 09:00"))
        XCTAssertEqual(status, OverdueStatus(behind: 2, since: nil))
        let unanchored = settings()
        XCTAssertNil(OverdueCalculator.status(
            now: local("2026-12-04 12:00"), calendar: calendar, settings: unanchored, lastBackup: nil, firstSeen: nil))
    }

    func testDisabledDevicesAreNeverOverdue() {
        let s = settings { $0.enabled = false }
        XCTAssertNil(OverdueCalculator.status(
            now: local("2026-12-04 12:00"), calendar: calendar, settings: s,
            lastBackup: local("2026-11-01 12:00"), firstSeen: nil))
    }

    func testCountIsCapped() {
        XCTAssertLessThanOrEqual(missed("2026-12-04 12:00", last: "2020-01-01 12:00"), OverdueCalculator.maxDays)
    }

    // MARK: Text

    func testText() {
        let now = local("2026-12-04 12:00")
        XCTAssertEqual(
            OverdueStatus(behind: 4, since: local("2026-11-30 21:00")).text(now: now, calendar: calendar, locale: Locale(identifier: "en_GB")),
            "! No backup since 30 Nov, you are 4 scheduled backups behind")
        XCTAssertEqual(
            OverdueStatus(behind: 1, since: local("2026-11-30 21:00")).text(now: now, calendar: calendar, locale: Locale(identifier: "en_GB")),
            "! No backup since 30 Nov, you are 1 scheduled backup behind")
        XCTAssertEqual(
            OverdueStatus(behind: 3, since: nil).text(now: now, calendar: calendar),
            "! No backup yet, you are 3 scheduled backups behind")
        XCTAssertEqual(
            OverdueStatus(behind: 1, since: local("2026-12-03 21:00")).text(now: now, calendar: calendar),
            "! No backup since yesterday, you are 1 scheduled backup behind")
        XCTAssertEqual(
            OverdueStatus(behind: 2, since: local("2025-12-30 21:00")).text(now: now, calendar: calendar, locale: Locale(identifier: "en_GB")),
            "! No backup since 30 Dec 2025, you are 2 scheduled backups behind")
    }
}
