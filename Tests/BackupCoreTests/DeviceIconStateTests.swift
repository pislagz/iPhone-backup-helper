import XCTest
@testable import BackupCore

final class DeviceIconStateTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return c
    }()
    private let locale = Locale(identifier: "en_GB")

    private func local(_ text: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: text)!
    }

    private var now: Date { local("2026-12-07 15:00") }

    private func job(_ phase: BackupPhase, fraction: Double? = nil) -> BackupJob {
        BackupJob(
            udid: "x", deviceName: "x", phase: phase, fraction: fraction, message: "",
            startedAt: local("2026-12-07 14:50"), automatic: true)
    }

    private func state(
        automatic: Bool = true, reachable: Bool = true, issue: DeviceIssue? = nil, job: BackupJob? = nil,
        overdue: OverdueStatus? = nil, result: BackupResult? = nil, last: Date? = nil, fda: Bool = false,
        at: Date? = nil
    ) -> DeviceIconState {
        let d = DeviceStatusInput(
            udid: "u", name: "P", automatic: automatic, reachable: reachable, issue: issue, job: job,
            overdue: overdue, result: result, lastBackup: last)
        return DeviceIconState.make(d, fullDiskAccessDenied: fda, now: at ?? now, calendar: calendar, locale: locale)
    }

    private let behind = OverdueStatus(behind: 3, since: nil)

    func testNoBadgeByDefault() {
        let s = state()
        XCTAssertNil(s.badge)
        XCTAssertFalse(s.dimmed)
    }

    func testPriorityPasscodeBackingUpAttentionDone() {
        let last = local("2026-12-07 08:00")
        XCTAssertEqual(state(job: job(.waitingForPasscode), overdue: behind, last: last).badge, .passcode)
        XCTAssertEqual(state(issue: .needsTrust, overdue: behind, last: last).badge, .passcode)
        XCTAssertEqual(state(job: job(.transferring, fraction: 0.4), overdue: behind, last: last).badge, .backingUp)
        XCTAssertEqual(state(overdue: behind, last: last).badge, .attention)
        XCTAssertEqual(state(last: last).badge, .done)
    }

    func testTrustBadgeAlsoWithAutomaticOff() {
        XCTAssertEqual(state(automatic: false, issue: .needsTrust).badge, .passcode)
    }

    func testAttentionForDiskFullAndFullDiskAccess() {
        let full = BackupResult(kind: .diskFull, finishedAt: now, duration: 1)
        XCTAssertEqual(state(result: full).badge, .attention)
        XCTAssertEqual(state(last: local("2026-12-07 08:00"), fda: true).badge, .attention)
    }

    func testOverdueIgnoredWhenAutomaticOff() {
        XCTAssertNil(state(automatic: false, overdue: behind).badge)
    }

    func testDoneForBackupEarlierToday() {
        XCTAssertEqual(state(last: local("2026-12-07 00:05")).badge, .done)
    }

    func testDoneWithAutomaticOffAfterManualBackupNotDimmed() {
        let s = state(automatic: false, last: local("2026-12-07 14:22"))
        XCTAssertEqual(s.badge, .done)
        XCTAssertFalse(s.dimmed)
        XCTAssertTrue(state(automatic: false, reachable: false, last: local("2026-12-07 14:22")).dimmed)
        XCTAssertEqual(s.tooltip, "Backed up today at 14:22")
    }

    func testNoDoneForYesterday() {
        XCTAssertNil(state(last: local("2026-12-06 23:59")).badge)
    }

    func testDimmedWhenUnreachableButBadgeStays() {
        let s = state(reachable: false, last: local("2026-12-07 14:22"))
        XCTAssertTrue(s.dimmed)
        XCTAssertEqual(s.badge, .done)
    }

    func testMidnightReset() {
        let last = local("2026-12-07 23:50")
        XCTAssertEqual(state(last: last, at: local("2026-12-07 23:59")).badge, .done)
        XCTAssertNil(state(last: last, at: local("2026-12-08 00:00")).badge)
    }

    func testTooltips() {
        XCTAssertEqual(state(last: local("2026-12-07 14:22")).tooltip, "Backed up today at 14:22")
        XCTAssertEqual(state(job: job(.waitingForPasscode)).tooltip, "Waiting for passcode")
        XCTAssertEqual(state(issue: .needsTrust).tooltip, "Tap Trust on the iPhone")
        XCTAssertEqual(state(job: job(.transferring, fraction: 0.42)).tooltip, "Backing up 42%")
        XCTAssertEqual(state(overdue: behind).tooltip, "3 scheduled backups behind")
        XCTAssertEqual(
            state(reachable: false, last: local("2026-12-07 14:22")).tooltip,
            "Not connected · backed up today at 14:22")
        XCTAssertEqual(state().tooltip, "Never backed up")
    }

    func testAgreesWithMenuBarForSingleDevice() {
        let d = DeviceStatusInput(udid: "u", name: "P", automatic: true, overdue: behind)
        let menu = MenuBarStatus.make(devices: [d], now: now, calendar: calendar, locale: locale)
        XCTAssertEqual(menu.icon, .attention)
        XCTAssertEqual(DeviceIconState.make(d, now: now, calendar: calendar, locale: locale).badge, .attention)
    }
}
