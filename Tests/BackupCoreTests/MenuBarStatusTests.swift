import XCTest
@testable import BackupCore

final class MenuBarStatusTests: XCTestCase {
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

    private var now: Date { local("2026-12-07 21:30") }

    private func job(
        _ phase: BackupPhase, fraction: Double? = nil, automatic: Bool = true, started: Date? = nil
    ) -> BackupJob {
        BackupJob(
            udid: "x", deviceName: "x", phase: phase, fraction: fraction, message: "",
            startedAt: started ?? local("2026-12-07 21:00"), automatic: automatic)
    }

    private func device(
        _ name: String = "Paweł's iPhone", automatic: Bool = true, issue: DeviceIssue? = nil,
        job: BackupJob? = nil, overdue: OverdueStatus? = nil, day: DayStatus? = DayStatus(scheduled: true, done: false),
        block: RuleEngine.BlockReason? = nil, wait: String? = nil, result: BackupResult? = nil, last: Date? = nil
    ) -> DeviceStatusInput {
        DeviceStatusInput(
            udid: name, name: name, automatic: automatic, issue: issue, job: job, overdue: overdue,
            day: automatic ? day : nil, block: block, waitReason: wait, result: result, lastBackup: last)
    }

    private func make(_ devices: [DeviceStatusInput], fda: Bool = false) -> MenuBarSnapshot {
        MenuBarStatus.make(devices: devices, fullDiskAccessDenied: fda, now: now, calendar: calendar, locale: locale)
    }

    private let done = DayStatus(scheduled: true, done: true)

    // MARK: Icon priority: Passcode › Backing up › Overdue › ✓/✓✓ › plain

    func testPasscodeBeatsEverything() {
        let s = make([
            device("A", job: job(.waitingForPasscode)),
            device("B", job: job(.transferring, fraction: 0.4)),
            device("C", overdue: OverdueStatus(behind: 2, since: nil)),
        ])
        XCTAssertEqual(s.icon, .passcode)
        XCTAssertEqual(s.summary, "Waiting for passcode on A")
    }

    func testTrustUsesTheSameIconAsPasscode() {
        let s = make([device(issue: .needsTrust)])
        XCTAssertEqual(s.icon, .passcode)
        XCTAssertEqual(s.summary, "Waiting for Trust on Paweł's iPhone")
    }

    func testTrustOnADeviceWithoutAutomaticBackupsIsIgnored() {
        XCTAssertEqual(make([device(automatic: false, issue: .needsTrust)]).icon, .off)
    }

    func testBackingUpBeatsOverdueAndDone() {
        let s = make([
            device("A", job: job(.transferring, fraction: 0.42)),
            device("B", overdue: OverdueStatus(behind: 1, since: nil)),
            device("C", day: done),
        ])
        XCTAssertEqual(s.icon, .backingUp)
        XCTAssertEqual(s.summary, "Backing up A · 42%")
    }

    func testBackingUpWithoutKnownProgress() {
        let s = make([device(job: job(.connecting))])
        XCTAssertEqual(s.icon, .backingUp)
        XCTAssertEqual(s.summary, "Backing up Paweł's iPhone")
    }

    func testOverdueBeatsDone() {
        let s = make([
            device("A", day: done),
            device("B", overdue: OverdueStatus(behind: 3, since: nil)),
        ])
        XCTAssertEqual(s.icon, .attention)
        XCTAssertEqual(s.summary, "1 overdue")
    }

    func testDiskFullAndFullDiskAccessNeedAction() {
        let full = BackupResult(kind: .diskFull, finishedAt: now, duration: 1)
        let s = make([device(result: full)])
        XCTAssertEqual(s.icon, .attention)
        XCTAssertEqual(s.summary, "Disk full: Paweł's iPhone")
        let fda = make([device(day: done)], fda: true)
        XCTAssertEqual(fda.icon, .attention)
        XCTAssertEqual(fda.summary, "Full Disk Access needed")
    }

    func testOtherFailuresDoNotShowAFailedIcon() {
        for kind in [BackupResult.Kind.failed("x"), .deviceBusy, .passcodeTimeout, .deviceLocked("x"), .disconnected] {
            let r = BackupResult(kind: kind, finishedAt: now, duration: 1)
            XCTAssertEqual(make([device(result: r)]).icon, .plain, "\(kind)")
        }
    }

    func testOneDeviceDoneIsASingleCheckEvenWhenItIsTheOnlyDevice() {
        let s = make([device(day: done)])
        XCTAssertEqual(s.icon, .done)
        XCTAssertEqual(s.summary, "All backed up")
    }

    func testTwoDevicesAllDoneIsDoubleCheck() {
        let s = make([device("A", day: done), device("B", day: done)])
        XCTAssertEqual(s.icon, .doneAll)
        XCTAssertEqual(s.summary, "All backed up")
    }

    func testSomeDoneIsASingleCheck() {
        let s = make([device("A", day: done), device("B")])
        XCTAssertEqual(s.icon, .done)
        XCTAssertEqual(s.summary, "1 of 2 backed up today")
    }

    func testDevicesWhoseWindowHasNotOpenedAreNotInTheSet() {
        // A is done; B's window opens later today: only A counts, so it is "all done" but a single device.
        let s = make([device("A", day: done), device("B", day: DayStatus(scheduled: false, done: false))])
        XCTAssertEqual(s.icon, .done)
        // Two scheduled devices, one more with automatic backups off: still ✓✓.
        let t = make([device("A", day: done), device("B", day: done), device("C", automatic: false)])
        XCTAssertEqual(t.icon, .doneAll)
    }

    func testNothingDoneYetIsPlain() {
        XCTAssertEqual(make([device()]).icon, .plain)
        XCTAssertEqual(make([device(day: DayStatus(scheduled: false, done: false))]).icon, .plain)
        XCTAssertEqual(make([]).icon, .plain)
        XCTAssertNil(make([]).summary)
    }

    func testSummaryOnlyWhenSomethingIsDue() {
        // Window not opened yet: no "Nothing due yet" line.
        XCTAssertNil(make([device(day: DayStatus(scheduled: true, done: false, due: false))]).summary)
        XCTAssertNil(make([device(day: DayStatus(scheduled: false, done: false))]).summary)
        XCTAssertEqual(make([device(day: DayStatus(scheduled: true, done: false))]).summary, "Waiting for the next backup")
    }

    func testBackupEarlierTodayShowsCheckmarkBeforeTheWindow() {
        let s = make([device(day: DayStatus(scheduled: true, done: true, due: false))])
        XCTAssertEqual(s.icon, .done)
        XCTAssertEqual(s.summary, "All backed up")
    }

    func testAutomaticBackupsOffEverywhereDimsTheIconWithoutBadge() {
        let s = make([device("A", automatic: false), device("B", automatic: false)])
        XCTAssertEqual(s.icon, .off)
        XCTAssertEqual(s.summary, "Automatic backups are off")
        XCTAssertEqual(make([device("A", automatic: false), device("B")]).icon, .plain)
    }

    func testBlockedBackupKeepsThePlainIcon() {
        let s = make([device(block: .battery, wait: "Waiting: battery 14% < 20%")])
        XCTAssertEqual(s.icon, .plain)
    }

    // MARK: Tooltip

    func testTooltipHasOneLinePerDevice() {
        let last = local("2026-12-07 21:14")
        let s = make([
            device("A", day: done, last: last),
            device("B", job: job(.transferring, fraction: 0.42)),
            device("C", block: .battery, wait: "Waiting: battery 14% < 20%"),
            device("D", overdue: OverdueStatus(behind: 3, since: nil)),
            device("E", job: job(.waitingForPasscode)),
            device("F", automatic: false, last: local("2026-12-06 08:00")),
            device("G", automatic: false),
        ])
        XCTAssertEqual(s.tooltip, [
            "A: backed up today at 21:14",
            "B: backing up 42%",
            "C: waiting — battery 14% < 20%",
            "D: 3 scheduled backups behind",
            "E: waiting for passcode",
            "F: backed up yesterday at 08:00",
            "G: never backed up",
        ])
    }

    // MARK: Reminders

    func testReminderTexts() {
        let auto = make([device(job: job(.waitingForPasscode, automatic: true))]).reminders
        XCTAssertEqual(auto.map(\.text), ["Enter the passcode on Paweł's iPhone to start the scheduled backup"])
        let manual = make([device(job: job(.waitingForPasscode, automatic: false))]).reminders
        XCTAssertEqual(manual.map(\.text), ["Enter the passcode on Paweł's iPhone to start the backup"])
        XCTAssertEqual(make([device(issue: .needsTrust)]).reminders.map(\.text), ["Tap Trust on Paweł's iPhone to allow backups"])
        XCTAssertEqual(
            make([device(block: .battery)]).reminders.map(\.text), ["Backup won't start until you charge Paweł's iPhone"])
        XCTAssertEqual(
            make([device(block: .diskSpace)]).reminders.map(\.text),
            ["Backup won't start until you free up disk space for Paweł's iPhone"])
    }

    func testRemindersAreOrderedPasscodeTrustBlocked() {
        let s = make([
            device("A", block: .battery),
            device("B", issue: .needsTrust),
            device("C", job: job(.waitingForPasscode)),
        ])
        XCTAssertEqual(s.reminders.map(\.udid), ["C", "B", "A"])
    }

    func testNoReminderOnceTheBackupTransfersOrFinishedItsWait() {
        XCTAssertTrue(make([device(job: job(.transferring, fraction: 0.1))]).reminders.isEmpty)
        XCTAssertTrue(make([device(job: job(.transferring), block: .battery)]).reminders.isEmpty)
    }

    func testEachPasscodeAttemptHasItsOwnKey() {
        let a = make([device(job: job(.waitingForPasscode, started: local("2026-12-07 21:00")))]).reminders[0].key
        let b = make([device(job: job(.waitingForPasscode, started: local("2026-12-07 21:03")))]).reminders[0].key
        XCTAssertNotEqual(a, b)
    }

    // MARK: Summary under the title

    func testOneDeviceShowsOnlyGlobalProblemsUnderTheTitle() {
        let backedUp = make([device(day: done, last: local("2026-12-07 20:30"))])
        XCTAssertEqual(backedUp.summary, "All backed up")
        XCTAssertNil(backedUp.panelSummary(deviceCount: 1), "the row already says it")

        let backingUp = make([device(job: job(.transferring, fraction: 0.4))])
        XCTAssertNil(backingUp.panelSummary(deviceCount: 1))

        let overdue = make([device(overdue: OverdueStatus(behind: 2, since: nil))])
        XCTAssertEqual(overdue.summary, "1 overdue")
        XCTAssertNil(overdue.panelSummary(deviceCount: 1))

        let fda = make([device(overdue: OverdueStatus(behind: 2, since: nil))], fda: true)
        XCTAssertEqual(fda.panelSummary(deviceCount: 1), "Full Disk Access needed")

        let full = BackupResult(kind: .diskFull, finishedAt: now, duration: 1)
        XCTAssertEqual(make([device(result: full)]).panelSummary(deviceCount: 1), "Disk full: Paweł's iPhone")
    }

    func testSeveralDevicesShowTheWholeSummary() {
        let s = make([device("A", day: done, last: local("2026-12-07 20:30")), device("B")])
        XCTAssertEqual(s.panelSummary(deviceCount: 2), "1 of 2 backed up today")
        XCTAssertNil(s.panelSummary(deviceCount: 0))
    }
}


final class FinderStatusTests: XCTestCase {
    func testFinderUseIsNeitherABadgeNorATrustReminder() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // A wiped phone on its setup screens reads as "needs Trust"; while Finder is using it, that is silent.
        let d = DeviceStatusInput(
            udid: "A", name: "Phone", automatic: true, reachable: true, issue: .needsTrust, finderInUse: true)
        let snapshot = MenuBarStatus.make(devices: [d], now: now)
        XCTAssertEqual(snapshot.icon, .plain)
        XCTAssertTrue(snapshot.reminders.isEmpty)
        XCTAssertNil(DeviceIconState.make(d, now: now).badge)
        XCTAssertEqual(DeviceIconState.make(d, now: now).tooltip, "Finder is using this iPhone")

        var plain = d
        plain.finderInUse = false
        XCTAssertEqual(MenuBarStatus.make(devices: [plain], now: now).icon, .passcode, "without Finder it is the Trust badge")
    }
}
