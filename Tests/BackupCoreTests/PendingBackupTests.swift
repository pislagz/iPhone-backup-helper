import XCTest
@testable import BackupCore

final class PendingBackupTrackerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    func testStartsAsSoonAsTheDeviceIsReachable() {
        var tracker = PendingBackupTracker()
        tracker.begin(udid: "A", kind: "iPhone", now: t0)
        XCTAssertFalse(tracker.shouldAttempt(udid: "A", now: at(10), reachable: false))
        XCTAssertTrue(tracker.shouldAttempt(udid: "A", now: at(20), reachable: true))
        tracker.attemptStarted(udid: "A")
        XCTAssertFalse(tracker.shouldAttempt(udid: "A", now: at(21), reachable: true), "one attempt at a time")
    }

    func testRetriesOneMinuteAfterAFailureNotThree() {
        var tracker = PendingBackupTracker()
        tracker.begin(udid: "A", kind: "iPhone", now: t0)
        tracker.attemptStarted(udid: "A")
        tracker.attemptFailed(udid: "A", failure: .passcodeNotEntered, now: at(100))
        XCTAssertFalse(tracker.shouldAttempt(udid: "A", now: at(159), reachable: true))
        XCTAssertTrue(tracker.shouldAttempt(udid: "A", now: at(160), reachable: true))
    }

    func testAnInterruptedAttemptIsRetriedAtOnce() {
        var tracker = PendingBackupTracker()
        tracker.begin(udid: "A", kind: "iPhone", now: t0)
        tracker.attemptStarted(udid: "A")
        tracker.attemptInterrupted(udid: "A")
        XCTAssertTrue(tracker.shouldAttempt(udid: "A", now: at(1), reachable: true))
    }

    func testTimesOutAfterFifteenMinutesWithTheRightMessage() {
        var tracker = PendingBackupTracker()
        tracker.begin(udid: "A", kind: "iPhone", now: t0)
        XCTAssertTrue(tracker.expire(now: at(899)).isEmpty)
        XCTAssertFalse(tracker.shouldAttempt(udid: "A", now: at(900), reachable: true), "no attempt after the deadline")
        XCTAssertEqual(tracker.expire(now: at(900)), ["A"])
        XCTAssertTrue(tracker.isEmpty)
        XCTAssertEqual(tracker.messages["A"]?.text, "Didn't back up: iPhone wasn't connected")
    }

    func testTimeoutAfterFailedAttemptsNamesTheReason() {
        var tracker = PendingBackupTracker()
        tracker.begin(udid: "A", kind: "iPad", now: t0)
        tracker.attemptStarted(udid: "A")
        tracker.attemptFailed(udid: "A", failure: .passcodeNotEntered, now: at(300))
        tracker.expire(now: at(900))
        XCTAssertEqual(tracker.messages["A"]?.text, "Didn't back up: passcode not entered")

        tracker.begin(udid: "B", kind: "iPhone", now: t0)
        tracker.observe(udid: "B", needsTrust: true)
        tracker.expire(now: at(900))
        XCTAssertEqual(tracker.messages["B"]?.text, "Didn't back up: Trust wasn't tapped on the iPhone")

        tracker.begin(udid: "C", kind: "iPhone", now: t0)
        tracker.attemptStarted(udid: "C")
        tracker.attemptFailed(udid: "C", failure: .other("The iPhone is locked."), now: at(10))
        tracker.expire(now: at(900))
        XCTAssertEqual(tracker.messages["C"]?.text, "Didn't back up: the iPhone is locked")
    }

    func testARunningAttemptIsNotCutOffByTheDeadline() {
        var tracker = PendingBackupTracker()
        tracker.begin(udid: "A", kind: "iPhone", now: t0)
        tracker.attemptStarted(udid: "A")
        XCTAssertTrue(tracker.expire(now: at(1000)).isEmpty)
        tracker.attemptFailed(udid: "A", failure: .disconnected, now: at(1001))
        XCTAssertEqual(tracker.expire(now: at(1001)), ["A"])
    }

    func testSuccessCancelAndNewClickClearThingsUp() {
        var tracker = PendingBackupTracker()
        tracker.begin(udid: "A", kind: "iPhone", now: t0)
        tracker.succeeded(udid: "A")
        XCTAssertTrue(tracker.isEmpty)
        XCTAssertNil(tracker.messages["A"])

        tracker.begin(udid: "A", kind: "iPhone", now: t0)
        tracker.cancel(udid: "A")
        tracker.expire(now: at(2000))
        XCTAssertTrue(tracker.isEmpty)
        XCTAssertNil(tracker.messages["A"], "cancelling leaves no failure message")

        tracker.begin(udid: "A", kind: "iPhone", now: t0)
        tracker.expire(now: at(900))
        XCTAssertNotNil(tracker.messages["A"])
        tracker.begin(udid: "A", kind: "iPhone", now: at(1000))
        XCTAssertNil(tracker.messages["A"], "the next click clears the message")
    }

    func testAMessageClearsOnALaterSuccess() {
        var tracker = PendingBackupTracker()
        tracker.begin(udid: "A", kind: "iPhone", now: t0)
        tracker.expire(now: at(900))
        tracker.clearMessages { _ in self.at(800) }
        XCTAssertNotNil(tracker.messages["A"], "an older success doesn't clear it")
        tracker.clearMessages { _ in self.at(1200) }
        XCTAssertNil(tracker.messages["A"])
    }

    func testPhases() {
        var tracker = PendingBackupTracker()
        tracker.begin(udid: "A", kind: "iPhone", now: t0)
        let entry = { tracker.entries["A"]! }
        XCTAssertEqual(entry().phase(now: at(1), reachable: false, needsTrust: false, jobRunning: false, passcodeWaiting: false), .waitingForDevice)
        XCTAssertEqual(entry().phase(now: at(1), reachable: true, needsTrust: true, jobRunning: false, passcodeWaiting: false), .waitingForTrust)
        XCTAssertEqual(entry().phase(now: at(1), reachable: true, needsTrust: false, jobRunning: true, passcodeWaiting: true), .waitingForPasscode)
        XCTAssertEqual(entry().phase(now: at(1), reachable: true, needsTrust: false, jobRunning: true, passcodeWaiting: false), .backingUp)
        tracker.attemptStarted(udid: "A")
        tracker.attemptFailed(udid: "A", failure: .passcodeNotEntered, now: at(100))
        XCTAssertEqual(entry().phase(now: at(115), reachable: true, needsTrust: false, jobRunning: false, passcodeWaiting: false), .retrying(45))
    }

    func testCountdownIsMinutesAndSecondsRoundedUp() {
        XCTAssertEqual(PendingBackupText.countdown(900), "15:00")
        XCTAssertEqual(PendingBackupText.countdown(894.2), "14:55")
        XCTAssertEqual(PendingBackupText.countdown(61), "01:01")
        XCTAssertEqual(PendingBackupText.countdown(0.3), "00:01")
        XCTAssertEqual(PendingBackupText.countdown(0), "00:00")
    }

    func testStatusTexts() {
        XCTAssertEqual(PendingBackupText.status(phase: .waitingForDevice, kind: "iPhone"), "Waiting for iPhone…")
        XCTAssertEqual(PendingBackupText.status(phase: .waitingForPasscode, kind: "iPhone"), "Enter passcode on iPhone…")
        XCTAssertEqual(PendingBackupText.status(phase: .retrying(44), kind: "iPhone"), "Retrying…")
        XCTAssertEqual(PendingBackupText.status(phase: .waitingForTrust, kind: "iPad"), "Tap Trust on iPad")
        XCTAssertNil(PendingBackupText.status(phase: .backingUp, kind: "iPhone"))
        XCTAssertTrue(PendingBackupText.needsUser(.waitingForPasscode))
        XCTAssertTrue(PendingBackupText.needsUser(.waitingForTrust))
        XCTAssertFalse(PendingBackupText.needsUser(.retrying(5)))
        XCTAssertFalse(PendingBackupText.needsUser(.waitingForDevice))
    }

    func testTooltipMentionsTheDeadline() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let deadline = Date(timeIntervalSince1970: 1_800_000_000 + 900)
        let c = calendar.dateComponents([.hour, .minute], from: deadline)
        let expected = String(format: "%02d:%02d", c.hour!, c.minute!)
        XCTAssertEqual(PendingBackupText.tooltip(kind: "iPhone", deadline: deadline, calendar: calendar),
                       "Will back up as soon as this iPhone connects (until \(expected)).")
    }
}

// MARK: - Scheduler integration

private final class PendingTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ start: Date) { current = start }
    var now: Date { lock.lock(); defer { lock.unlock() }; return current }
    func advance(_ seconds: TimeInterval) { lock.lock(); current = current.addingTimeInterval(seconds); lock.unlock() }
}

private final class ScriptedEngine: BackupEngine, @unchecked Sendable {
    enum Behavior { case succeed, failPasscode, hold }
    private let lock = NSLock()
    private var _targets = 0
    private var _behavior = Behavior.succeed
    private var released = false
    var targets: Int { lock.lock(); defer { lock.unlock() }; return _targets }
    var behavior: Behavior {
        get { lock.lock(); defer { lock.unlock() }; return _behavior }
        set { lock.lock(); _behavior = newValue; lock.unlock() }
    }

    func backup(_ target: BackupTarget, progress: @escaping @Sendable (BackupProgress) -> Void) async throws -> BackupSummary {
        lock.lock(); _targets += 1; let behavior = _behavior; lock.unlock()
        switch behavior {
        case .succeed: return BackupSummary(duration: 1, bytesWritten: 1)
        case .failPasscode: throw BackupError.passcodeTimeout
        case .hold:
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 5_000_000) }
            throw BackupError.cancelled
        }
    }
}

private final class PendingTestBlocker: SleepBlocking {
    var reasons: [String] = []
    var ends = 0
    func begin(reason: String) { reasons.append(reason) }
    func end() { ends += 1 }
}

@MainActor
final class PendingBackupSchedulerTests: XCTestCase {
    private var clock: PendingTestClock!
    private var engine: ScriptedEngine!
    private var controller: BackupController!
    private var scheduler: BackupScheduler!
    private var blocker: PendingTestBlocker!
    private var devices: [DeviceState] = []
    private var settings: [String: DeviceSettings] = [:]
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }()

    private func present(_ udid: String = "A", reachable: Bool = true) -> DeviceState {
        DeviceState(udid: udid, name: "Phone \(udid)", connections: reachable ? [.usb] : [], encryption: .unencrypted)
    }

    override func setUp() async throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let clock = PendingTestClock(formatter.date(from: "2026-03-27 12:00")!) // outside every window
        self.clock = clock
        engine = ScriptedEngine()
        blocker = PendingTestBlocker()
        controller = BackupController(
            engine: engine, notifier: nil, sleepBlocker: nil, history: BackupHistoryStore(fileURL: nil),
            clock: { clock.now })
        scheduler = BackupScheduler(
            controller: controller,
            devices: { [unowned self] in self.devices },
            settings: { [unowned self] in self.settings[$0] ?? DeviceSettings() },
            lastBackup: { _ in nil },
            macState: { MacState(onACPower: true, freeDiskBytes: 500_000_000_000) },
            clock: { clock.now },
            calendar: { [unowned self] in self.calendar },
            pendingAwakeKeeper: WindowAwakeKeeper(
                blocker: blocker, reason: "iPhone backup pending", log: { _, _ in }))
        controller.onFinished = { [weak scheduler] in scheduler?.evaluate() }
    }

    private func waitUntil(_ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<400 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("condition not reached", file: file, line: line)
    }

    func testClickOnAReachableDeviceStartsAtOnceAndSuccessEndsPending() async {
        devices = [present()]
        scheduler.backUpNow(udid: "A")
        XCTAssertTrue(controller.isRunning("A"))
        await waitUntil { self.controller.jobs.isEmpty }
        XCTAssertTrue(scheduler.pending.isEmpty)
        XCTAssertTrue(scheduler.didntBackUp.isEmpty)
        XCTAssertEqual(engine.targets, 1)
    }

    func testClickOnAnUnreachableDeviceWaitsThenStartsWhenItConnects() async {
        devices = [present(reachable: false)]
        scheduler.backUpNow(udid: "A")
        XCTAssertNotNil(scheduler.pending["A"])
        XCTAssertEqual(engine.targets, 0)
        clock.advance(300)
        scheduler.evaluate()
        XCTAssertEqual(engine.targets, 0)
        devices = [present()] // USB or Wi-Fi: any connection counts
        scheduler.evaluate()
        XCTAssertTrue(controller.isRunning("A"))
        await waitUntil { self.controller.jobs.isEmpty }
        XCTAssertTrue(scheduler.pending.isEmpty)
        XCTAssertNil(scheduler.didntBackUp["A"])
    }

    func testFailedAttemptRetriesAfterOneMinuteUntilFifteenMinutesRunOut() async {
        engine.behavior = .failPasscode
        devices = [present()]
        scheduler.backUpNow(udid: "A")
        await waitUntil { self.controller.jobs.isEmpty }
        XCTAssertNotNil(scheduler.pending["A"], "still pending after the failed attempt")
        XCTAssertEqual(engine.targets, 1)
        clock.advance(59)
        scheduler.evaluate()
        XCTAssertEqual(engine.targets, 1, "not before one minute")
        clock.advance(1)
        scheduler.evaluate()
        await waitUntil { self.engine.targets == 2 && self.controller.jobs.isEmpty }
        // Keep failing: the last attempt that ends after 15 minutes closes it with the reason.
        for _ in 0..<20 {
            clock.advance(60)
            scheduler.evaluate()
            await waitUntil { self.controller.jobs.isEmpty }
            if scheduler.pending["A"] == nil { break }
        }
        XCTAssertNil(scheduler.pending["A"])
        XCTAssertEqual(scheduler.didntBackUp["A"], "Didn't back up: passcode not entered")
        XCTAssertLessThanOrEqual(engine.targets, 16)
    }

    func testTimeoutWithoutEverConnecting() {
        devices = [present(reachable: false)]
        scheduler.backUpNow(udid: "A")
        clock.advance(899)
        scheduler.evaluate()
        XCTAssertNotNil(scheduler.pending["A"])
        clock.advance(1)
        scheduler.evaluate()
        XCTAssertNil(scheduler.pending["A"])
        XCTAssertEqual(scheduler.didntBackUp["A"], "Didn't back up: iPhone wasn't connected")
        // The next click clears it.
        scheduler.backUpNow(udid: "A")
        XCTAssertNil(scheduler.didntBackUp["A"])
    }

    func testScheduledWindowAndPendingRunOnlyOneBackup() async {
        // Window open and device due, plus a pending click: one backup.
        var s = DeviceSettings(enabled: true, windowEnabled: true, windowStartMinute: 11 * 60, windowEndMinute: 13 * 60,
                               minFreeDiskGB: 0, minIntervalHours: 0)
        s.retryIntervalMinutes = 1
        settings["A"] = s
        engine.behavior = .hold
        devices = [present(reachable: false)]
        scheduler.backUpNow(udid: "A")
        devices = [present()]
        for _ in 0..<5 { scheduler.evaluate() }
        await waitUntil { self.engine.targets >= 1 }
        XCTAssertEqual(engine.targets, 1)
        XCTAssertNotNil(scheduler.pending["A"])
        scheduler.stopBackup(udid: "A")
        await waitUntil { self.controller.jobs.isEmpty }
        XCTAssertNil(scheduler.pending["A"], "stopping ends the pending backup")
        XCTAssertNil(scheduler.didntBackUp["A"], "no failure message after a user stop")
    }

    func testSuccessWhileTheScheduleIsDueRunsOneBackup() async {
        var s = DeviceSettings(enabled: true, windowEnabled: true, windowStartMinute: 11 * 60, windowEndMinute: 13 * 60,
                               minFreeDiskGB: 0, minIntervalHours: 0)
        s.retryIntervalMinutes = 1
        settings["A"] = s
        devices = [present(reachable: false)]
        scheduler.backUpNow(udid: "A")
        devices = [present()]
        scheduler.evaluate()
        await waitUntil { self.controller.jobs.isEmpty }
        XCTAssertEqual(engine.targets, 1)
        XCTAssertTrue(scheduler.pending.isEmpty)
        scheduler.evaluate()
        XCTAssertEqual(engine.targets, 1, "done: no second backup")
    }

    func testCancelPendingAlsoStopsItsRunningAttempt() async {
        engine.behavior = .hold
        devices = [present()]
        scheduler.backUpNow(udid: "A")
        XCTAssertTrue(controller.isRunning("A"))
        scheduler.cancelPending(udid: "A")
        await waitUntil { self.controller.jobs.isEmpty }
        XCTAssertTrue(scheduler.pending.isEmpty)
        XCTAssertNil(scheduler.didntBackUp["A"])
    }

    func testCancelPendingReturnsToIdleWithoutAMessage() {
        devices = [present(reachable: false)]
        scheduler.backUpNow(udid: "A")
        scheduler.cancelPending(udid: "A")
        XCTAssertTrue(scheduler.pending.isEmpty)
        XCTAssertTrue(scheduler.didntBackUp.isEmpty)
        devices = [present()]
        scheduler.evaluate()
        XCTAssertEqual(engine.targets, 0, "cancelled: nothing starts when the device connects")
    }

    func testPendingKeepsTheMacAwakeUntilItEnds() {
        devices = [present(reachable: false)]
        scheduler.backUpNow(udid: "A")
        XCTAssertEqual(blocker.reasons, ["iPhone backup pending"])
        scheduler.cancelPending(udid: "A")
        XCTAssertEqual(blocker.ends, 1)
    }
}
