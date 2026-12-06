import XCTest
@testable import BackupCore

private final class CountingBlocker: SleepBlocking {
    var begins = 0
    var ends = 0
    var reasons: [String] = []
    func begin(reason: String) { begins += 1; reasons.append(reason) }
    func end() { ends += 1 }
}

private final class LogBox: @unchecked Sendable {
    var lines: [String] = []
}

private final class MutableClock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

/// Scheduler behaviour that doesn't need a backup to run: keep-awake and the overdue status.
@MainActor
final class AwakeAndOverdueSchedulerTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }()

    private var clock: MutableClock!
    private var blocker: CountingBlocker!
    private var keeper: WindowAwakeKeeper!
    private var scheduler: BackupScheduler!
    private var devices: [DeviceState] = []
    private var settings: [String: DeviceSettings] = [:]
    private var lastBackups: [String: Date] = [:]
    private var mac = MacState(onACPower: true, freeDiskBytes: 500_000_000_000)
    private var keepAwakeSetting = true
    private let log = LogBox()
    private var logLines: [String] { log.lines }

    private func local(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }

    /// An absent device (so no backup is started) that is due in its window.
    private func absentDevice(_ udid: String = "A", firstSeen: String? = nil) -> DeviceState {
        DeviceState(udid: udid, name: "Phone", connections: [], encryption: .unknown, firstSeen: firstSeen.map(local))
    }

    private func enabled(_ change: (inout DeviceSettings) -> Void = { _ in }) -> DeviceSettings {
        var s = DeviceSettings(
            enabled: true, windowEnabled: true, windowStartMinute: 20 * 60, windowEndMinute: 23 * 60,
            minFreeDiskGB: 0, minIntervalHours: 0)
        change(&s)
        return s
    }

    private func build(at start: String) {
        let clock = MutableClock(local(start))
        self.clock = clock
        blocker = CountingBlocker()
        keeper = WindowAwakeKeeper(blocker: blocker, log: { [log] _, text in log.lines.append(text) })
        let controller = BackupController(
            engine: UnimplementedBackupEngine(), notifier: nil, sleepBlocker: nil,
            history: BackupHistoryStore(fileURL: nil), clock: { clock.now })
        scheduler = BackupScheduler(
            controller: controller,
            devices: { [unowned self] in self.devices },
            settings: { [unowned self] in self.settings[$0] ?? DeviceSettings() },
            lastBackup: { [unowned self] in self.lastBackups[$0] },
            macState: { [unowned self] in self.mac },
            clock: { clock.now },
            calendar: { [unowned self] in self.calendar },
            awakeKeeper: keeper,
            keepAwakeEnabled: { [unowned self] in self.keepAwakeSetting })
    }

    // MARK: Keep awake

    func testHoldsWhileTheWindowIsOpenAndReleasesWhenItEnds() {
        build(at: "2026-03-27 19:00")
        devices = [absentDevice()]
        settings["A"] = enabled()
        scheduler.evaluate()
        XCTAssertFalse(keeper.isHolding, "window not open yet")

        clock.now = local("2026-03-27 20:30")
        scheduler.evaluate()
        XCTAssertTrue(keeper.isHolding)
        XCTAssertEqual(blocker.begins, 1)

        scheduler.evaluate() // no repeated assertions
        XCTAssertEqual(blocker.begins, 1)

        clock.now = local("2026-03-27 23:01")
        scheduler.evaluate()
        XCTAssertFalse(keeper.isHolding)
        XCTAssertEqual(blocker.ends, 1)
        XCTAssertEqual(logLines.count, 2, "take and release are logged")
        XCTAssertTrue(logLines[0].contains("assertion taken"))
        XCTAssertTrue(logLines[1].contains("released"))
    }

    func testReleasesWhenTheBackupSucceeded() {
        build(at: "2026-03-27 21:00")
        devices = [absentDevice()]
        settings["A"] = enabled()
        scheduler.evaluate()
        XCTAssertTrue(keeper.isHolding)
        lastBackups["A"] = local("2026-03-27 21:05") // e.g. a manual backup
        scheduler.evaluate()
        XCTAssertFalse(keeper.isHolding)
    }

    func testReleasesOnBatteryPowerAndTakesAgainOnAC() {
        build(at: "2026-03-27 21:00")
        devices = [absentDevice()]
        settings["A"] = enabled()
        scheduler.evaluate()
        XCTAssertTrue(keeper.isHolding)
        mac = MacState(onACPower: false, freeDiskBytes: 1)
        scheduler.evaluate()
        XCTAssertFalse(keeper.isHolding)
        mac = MacState(onACPower: true, freeDiskBytes: 1)
        scheduler.evaluate()
        XCTAssertTrue(keeper.isHolding)
        mac = MacState(onACPower: nil, freeDiskBytes: 1)
        scheduler.evaluate()
        XCTAssertFalse(keeper.isHolding, "unknown power source: don't hold")
    }

    func testSettingOffAndAutomaticBackupsOffNeverHold() {
        build(at: "2026-03-27 21:00")
        devices = [absentDevice()]
        settings["A"] = enabled()
        keepAwakeSetting = false
        scheduler.evaluate()
        XCTAssertFalse(keeper.isHolding)
        keepAwakeSetting = true
        settings["A"] = enabled { $0.enabled = false }
        scheduler.evaluate()
        XCTAssertFalse(keeper.isHolding)
    }

    func testAbsentDeviceWithoutAWindowDoesNotHoldTheMacAwakeAllDay() {
        build(at: "2026-03-27 12:00")
        devices = [absentDevice()]
        settings["A"] = enabled { $0.windowEnabled = false }
        scheduler.evaluate()
        XCTAssertFalse(keeper.isHolding)
    }

    func testStopReleases() {
        build(at: "2026-03-27 21:00")
        devices = [absentDevice()]
        settings["A"] = enabled()
        scheduler.evaluate()
        XCTAssertTrue(keeper.isHolding)
        scheduler.stop()
        XCTAssertFalse(keeper.isHolding)
    }

    // MARK: Overdue

    func testOverdueIsExposedPerDevice() {
        build(at: "2026-12-04 12:00")
        devices = [absentDevice("A"), absentDevice("B")]
        settings["A"] = enabled()
        settings["B"] = enabled { $0.enabled = false }
        lastBackups["A"] = local("2026-11-30 21:00")
        lastBackups["B"] = local("2026-11-30 21:00")
        scheduler.evaluate()
        XCTAssertTrue(scheduler.isOverdue("A"))
        XCTAssertEqual(scheduler.overdue["A"], OverdueStatus(behind: 3, since: local("2026-11-30 21:00")))
        XCTAssertFalse(scheduler.isOverdue("B"), "automatic backups are off")

        lastBackups["A"] = local("2026-12-03 21:00")
        scheduler.evaluate()
        XCTAssertFalse(scheduler.isOverdue("A"), "a (manual) backup brings it back on track")
    }

    func testNeverBackedUpDeviceCountsFromFirstSeenOrEnabled() {
        build(at: "2026-12-04 12:00")
        devices = [absentDevice("A", firstSeen: "2026-12-02 10:00")]
        settings["A"] = enabled { $0.automaticSince = self.local("2026-11-01 10:00") }
        scheduler.evaluate()
        XCTAssertEqual(scheduler.overdue["A"], OverdueStatus(behind: 2, since: nil))
    }
}
