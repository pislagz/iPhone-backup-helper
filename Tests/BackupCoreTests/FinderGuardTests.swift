import XCTest
@testable import BackupCore

final class FinderGuardTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }
    private let cooldown = FinderGuard.Timing.defaultCooldown

    func testDefaultCooldownIsTenMinutes() {
        XCTAssertEqual(FinderGuard.Timing.defaultCooldown, 600)
        XCTAssertEqual(FinderGuard().timing.cooldown, 600)
    }

    func testSyncLockBusyTurnsTheGuardOnForTheCooldownThenOff() {
        var g = FinderGuard()
        XCTAssertFalse(g.isActive("A", now: at(0)))
        XCTAssertEqual(g.syncLockBusy("A", now: at(0)), [.on(udid: "A", reason: .syncLockHeld)])
        XCTAssertTrue(g.isActive("A", now: at(cooldown - 1)))
        XCTAssertTrue(g.blocksContact("A", now: at(cooldown - 1)))
        XCTAssertFalse(g.isActive("B", now: at(1)), "other devices are not affected")
        XCTAssertEqual(g.expire(now: at(cooldown - 1)), [])
        let off = g.expire(now: at(cooldown))
        XCTAssertEqual(off.map(\.udid), ["A"])
        guard case .off? = off.first else { return XCTFail("expected .off") }
        XCTAssertFalse(g.isActive("A", now: at(cooldown)))
    }

    func testAnotherSignOfFinderExtendsTheCooldown() {
        var g = FinderGuard()
        _ = g.syncLockBusy("A", now: at(0))
        let events = g.syncLockBusy("A", now: at(500))
        guard case .extended? = events.first else { return XCTFail("expected .extended") }
        XCTAssertTrue(g.isActive("A", now: at(500 + cooldown - 1)))
        XCTAssertFalse(g.isActive("A", now: at(500 + cooldown)))
    }

    func testDeviceDisappearingWhileGuardedKeepsTheGuardAndRestartsTheCooldownOnReturn() {
        var g = FinderGuard()
        _ = g.observePresence(["A"], now: at(0))
        _ = g.syncLockBusy("A", now: at(10))
        // Reboot in the middle of the restore: gone for 20 minutes (longer than the cooldown).
        _ = g.observePresence([], now: at(60))
        XCTAssertTrue(g.isActive("A", now: at(60 + 20 * 60)), "stays guarded while it is away")
        XCTAssertEqual(g.expire(now: at(60 + 20 * 60)), [])
        // It comes back: the cooldown starts again from now.
        let back = at(60 + 20 * 60)
        let events = g.observePresence(["A"], now: back)
        guard case .extended? = events.first else { return XCTFail("expected .extended") }
        XCTAssertTrue(g.isActive("A", now: back.addingTimeInterval(cooldown - 1)))
        XCTAssertFalse(g.isActive("A", now: back.addingTimeInterval(cooldown)))
    }

    func testSeveralRebootsKeepExtending() {
        var g = FinderGuard()
        _ = g.observePresence(["A"], now: at(0))
        _ = g.syncLockBusy("A", now: at(0))
        var t: TimeInterval = 0
        for _ in 0..<3 {
            t += 300
            _ = g.observePresence([], now: at(t))
            t += 120
            _ = g.observePresence(["A"], now: at(t))
        }
        XCTAssertTrue(g.isActive("A", now: at(t + cooldown - 1)))
    }

    func testAGuardedDeviceThatNeverReturnsEndsAfterTheMaximumAbsence() {
        var g = FinderGuard()
        _ = g.observePresence(["A"], now: at(0))
        _ = g.syncLockBusy("A", now: at(0))
        _ = g.observePresence([], now: at(30))
        XCTAssertTrue(g.isActive("A", now: at(30 + g.timing.maxAbsence - 1)))
        XCTAssertEqual(g.expire(now: at(30 + g.timing.maxAbsence)).map(\.udid), ["A"])
    }

    func testAnUnguardedDeviceThatReplugsIsNotGuardedButSettlesBeforeContact() {
        var g = FinderGuard()
        XCTAssertEqual(g.observePresence(["A"], now: at(0)), [])
        XCTAssertFalse(g.isSettling("A", now: at(1)), "first sight at launch: no delay")
        _ = g.observePresence([], now: at(100))
        XCTAssertEqual(g.observePresence(["A"], now: at(200)), [])
        XCTAssertFalse(g.isActive("A", now: at(200)), "a plain replug is not Finder")
        XCTAssertTrue(g.isSettling("A", now: at(200 + g.timing.reattachSettle - 1)))
        XCTAssertTrue(g.blocksContact("A", now: at(200)))
        XCTAssertFalse(g.isSettling("A", now: at(200 + g.timing.reattachSettle)))
        XCTAssertFalse(g.blocksContact("A", now: at(200 + g.timing.reattachSettle)))
    }

    func testAnErasedPhoneAfterAGoodReadIsTreatedAsARestoreOnce() {
        var g = FinderGuard()
        XCTAssertEqual(g.observeProbe("A", .ok(activated: true), now: at(0)), [])
        XCTAssertEqual(g.observeProbe("A", .trustLost, now: at(300)), [.on(udid: "A", reason: .restoreSuspected)])
        XCTAssertTrue(g.isActive("A", now: at(301)))
        // After the cooldown the phone sits on its setup screens: it is not guarded again by every probe.
        XCTAssertEqual(g.expire(now: at(300 + cooldown)).count, 1)
        XCTAssertEqual(g.observeProbe("A", .trustLost, now: at(300 + cooldown + 5)), [])
        XCTAssertFalse(g.isActive("A", now: at(300 + cooldown + 5)))
    }

    func testUnactivatedAfterAGoodReadIsTreatedAsARestore() {
        var g = FinderGuard()
        _ = g.observeProbe("A", .ok(activated: true), now: at(0))
        XCTAssertEqual(g.observeProbe("A", .ok(activated: false), now: at(10)), [.on(udid: "A", reason: .restoreSuspected)])
    }

    func testNeverReadDevicesAndOtherFailuresDoNotArmTheGuard() {
        var g = FinderGuard()
        XCTAssertEqual(g.observeProbe("A", .trustLost, now: at(0)), [], "a new phone that was never trusted")
        XCTAssertEqual(g.observeProbe("A", .ok(activated: false), now: at(1)), [])
        _ = g.observeProbe("B", .ok(activated: true), now: at(0))
        XCTAssertEqual(g.observeProbe("B", .other, now: at(5)), [], "locked / unreachable says nothing about Finder")
        XCTAssertFalse(g.isActive("B", now: at(6)))
    }

    func testForgetClearsEverything() {
        var g = FinderGuard()
        _ = g.syncLockBusy("A", now: at(0))
        g.forget("A")
        XCTAssertFalse(g.isActive("A", now: at(1)))
    }

    func testLogTextsNameTheDeviceAndTheReason() {
        XCTAssertTrue(FinderGuard.Event.on(udid: "ABCDEFGH1234", reason: .syncLockHeld).logText.contains("ABCDEFGH"))
        XCTAssertTrue(FinderGuard.Event.on(udid: "A", reason: .syncLockHeld).logText.contains("sync lock"))
        XCTAssertTrue(FinderGuard.Event.off(udid: "A", why: "no sign of Finder").logText.contains("OFF"))
    }
}

private final class ScriptedBackend: DeviceBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _present: [ConnectedDevice] = [ConnectedDevice(udid: "A", connection: .usb)]
    private var _result: DeviceReadResult = .success(DeviceDetails(name: "Phone", battery: BatteryStatus(level: 50, isCharging: false)))
    private var _reads: [String: Int] = [:]
    var present: [ConnectedDevice] { get { lock.lock(); defer { lock.unlock() }; return _present } set { lock.lock(); _present = newValue; lock.unlock() } }
    var result: DeviceReadResult { get { lock.lock(); defer { lock.unlock() }; return _result } set { lock.lock(); _result = newValue; lock.unlock() } }
    func reads(_ udid: String) -> Int { lock.lock(); defer { lock.unlock() }; return _reads[udid, default: 0] }
    func listDevices() async throws -> [ConnectedDevice] { present }
    func readDetails(udid: String) async -> DeviceReadResult {
        lock.lock(); _reads[udid, default: 0] += 1; let r = _result; lock.unlock()
        return r
    }
}

@MainActor
final class FinderGuardMonitorTests: XCTestCase {
    private func settleReads(_ backend: ScriptedBackend, _ udid: String, atLeast n: Int) async {
        for _ in 0..<100 where backend.reads(udid) < n { try? await Task.sleep(nanoseconds: 20_000_000) }
        try? await Task.sleep(nanoseconds: 30_000_000) // let finishProbe run on the main actor
    }

    func testGuardedDeviceIsNotReadAndOthersAre() async throws {
        let clock = FakeClock()
        let backend = ScriptedBackend()
        backend.present = [ConnectedDevice(udid: "A", connection: .usb), ConnectedDevice(udid: "B", connection: .wifi)]
        let monitor = DeviceMonitor(
            backend: backend, store: nil, backupFolder: BackupFolder(root: URL(fileURLWithPath: "/nonexistent")),
            clock: { clock.now })
        await monitor.tick()
        await settleReads(backend, "A", atLeast: 1)
        await settleReads(backend, "B", atLeast: 1)

        monitor.reportSyncLockBusy(udid: "A")
        XCTAssertEqual(monitor.devices.first { $0.udid == "A" }?.finderInUse, true)
        XCTAssertEqual(monitor.devices.first { $0.udid == "B" }?.finderInUse, false)

        let before = (backend.reads("A"), backend.reads("B"))
        for _ in 0..<4 { // the 120 s detail refresh is due each time
            clock.advance(130)
            await monitor.tick()
            await settleReads(backend, "B", atLeast: 1)
        }
        XCTAssertEqual(backend.reads("A"), before.0, "no lockdown contact while Finder is using the device")
        XCTAssertGreaterThan(backend.reads("B"), before.1, "other devices continue normally")

        clock.advance(FinderGuard.Timing.defaultCooldown)
        await monitor.tick()
        await settleReads(backend, "A", atLeast: before.0 + 1)
        XCTAssertGreaterThan(backend.reads("A"), before.0, "read again once the guard is over")
        XCTAssertEqual(monitor.devices.first { $0.udid == "A" }?.finderInUse, false)
    }

    func testRestoreRebootKeepsTheGuardAndTheReturningPhoneIsLeftAlone() async throws {
        let clock = FakeClock()
        let backend = ScriptedBackend()
        let monitor = DeviceMonitor(
            backend: backend, store: nil, backupFolder: BackupFolder(root: URL(fileURLWithPath: "/nonexistent")),
            clock: { clock.now })
        await monitor.tick()
        await settleReads(backend, "A", atLeast: 1)
        monitor.reportSyncLockBusy(udid: "A")
        let reads = backend.reads("A")

        backend.present = [] // the phone reboots
        clock.advance(60)
        await monitor.tick()
        XCTAssertEqual(monitor.devices.first?.finderInUse, true)
        clock.advance(15 * 60) // longer than the cooldown, still away
        await monitor.tick()
        XCTAssertEqual(monitor.devices.first?.finderInUse, true)

        backend.present = [ConnectedDevice(udid: "A", connection: .usb)] // back, as a wiped phone
        backend.result = .failure(.needsTrust)
        clock.advance(5)
        await monitor.tick()
        clock.advance(9 * 60)
        await monitor.tick()
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(backend.reads("A"), reads, "no contact within the cooldown after it reappeared")
        XCTAssertEqual(monitor.devices.first?.finderInUse, true)
        backend.result = .success(DeviceDetails(name: "Phone")) // set up again
        clock.advance(2 * 60)
        await monitor.tick()
        XCTAssertEqual(monitor.devices.first?.finderInUse, false)
    }

    func testAnErasedPhoneIsGuardedAfterTheFirstRefusedRead() async throws {
        let clock = FakeClock()
        let backend = ScriptedBackend()
        let monitor = DeviceMonitor(
            backend: backend, store: nil, backupFolder: BackupFolder(root: URL(fileURLWithPath: "/nonexistent")),
            clock: { clock.now })
        await monitor.tick()
        await settleReads(backend, "A", atLeast: 1)
        backend.present = []
        clock.advance(30)
        await monitor.tick()
        backend.present = [ConnectedDevice(udid: "A", connection: .usb)]
        backend.result = .failure(.needsTrust)
        clock.advance(60)
        await monitor.tick() // reappears: settling, then read
        XCTAssertEqual(monitor.devices.first?.settling, true)
        XCTAssertEqual(monitor.devices.first?.isHeldOff, true)
        clock.advance(31)
        await monitor.tick()
        await settleReads(backend, "A", atLeast: 2)
        XCTAssertEqual(monitor.devices.first?.finderInUse, true)
    }

    func testOurOwnBackupDoesNotTurnTheGuardOn() async throws {
        let clock = FakeClock()
        let backend = ScriptedBackend()
        let monitor = DeviceMonitor(
            backend: backend, store: nil, backupFolder: BackupFolder(root: URL(fileURLWithPath: "/nonexistent")),
            clock: { clock.now })
        monitor.isBackupRunning = { _ in true }
        await monitor.tick()
        await settleReads(backend, "A", atLeast: 1)
        backend.result = .failure(.needsTrust)
        clock.advance(130)
        await monitor.tick()
        await settleReads(backend, "A", atLeast: 2)
        XCTAssertEqual(monitor.devices.first?.finderInUse, false)
    }
}
