import XCTest
@testable import BackupCore

final class DeviceRegistryTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let udid = "00008030-AAAA"

    private func details(battery: Int = 80) -> DeviceDetails {
        DeviceDetails(
            name: "Anna's iPhone", productType: "iPhone15,2", productVersion: "17.5",
            battery: BatteryStatus(level: battery, isCharging: false), encryption: .encrypted)
    }

    func testAttachSchedulesImmediateProbeThenRefresh() {
        var registry = DeviceRegistry()
        registry.applyConnections([ConnectedDevice(udid: udid, connection: .usb)], now: t0)
        XCTAssertEqual(registry.udidsDueForProbe(now: t0), [udid])

        registry.markProbing(udid)
        XCTAssertTrue(registry.udidsDueForProbe(now: t0).isEmpty)

        let known = registry.applyRead(udid: udid, result: .success(details()), now: t0)
        XCTAssertEqual(known?.name, "Anna's iPhone")
        XCTAssertTrue(registry.udidsDueForProbe(now: t0.addingTimeInterval(119)).isEmpty)
        XCTAssertEqual(registry.udidsDueForProbe(now: t0.addingTimeInterval(120)), [udid])
    }

    func testUSBAndWiFiMerge() {
        var registry = DeviceRegistry()
        registry.applyConnections([
            ConnectedDevice(udid: udid, connection: .wifi), ConnectedDevice(udid: udid, connection: .usb),
        ], now: t0)
        let state = registry.states().first
        XCTAssertEqual(state?.connections, [.usb, .wifi])
        XCTAssertEqual(state?.preferredConnection, .usb)
    }

    func testForgetOnlyRemovesDevicesThatAreNotConnected() {
        var registry = DeviceRegistry()
        registry.applyConnections([ConnectedDevice(udid: udid, connection: .usb)], now: t0)
        XCTAssertFalse(registry.forget(udid), "a connected device would reappear immediately")
        registry.applyConnections([], now: t0.addingTimeInterval(5))
        XCTAssertTrue(registry.forget(udid))
        XCTAssertTrue(registry.states().isEmpty)
        XCTAssertFalse(registry.forget(udid))
    }

    func testDetachKeepsKnownDeviceAsUnreachable() {
        var registry = DeviceRegistry()
        registry.applyConnections([ConnectedDevice(udid: udid, connection: .usb)], now: t0)
        registry.applyRead(udid: udid, result: .success(details()), now: t0)
        let detached = registry.applyConnections([], now: t0.addingTimeInterval(10))
        XCTAssertTrue(detached)

        let state = registry.states().first
        XCTAssertEqual(state?.isReachable, false)
        XCTAssertEqual(state?.name, "Anna's iPhone")
        XCTAssertNil(state?.battery, "stale battery must not be shown for an absent device")
        XCTAssertEqual(state?.encryption, .encrypted)
        XCTAssertEqual(registry.knownDevices().first?.lastSeen, t0, "lastSeen is the last tick the device was present")
    }

    func testStaleProbeResultAfterDetachIsIgnored() {
        var registry = DeviceRegistry()
        registry.applyConnections([ConnectedDevice(udid: udid, connection: .wifi)], now: t0)
        registry.markProbing(udid)
        registry.applyConnections([], now: t0)
        XCTAssertNil(registry.applyRead(udid: udid, result: .success(details()), now: t0))
        XCTAssertNil(registry.states().first?.battery)
    }

    func testStaleProbeFromBeforeQuickReattachIsDropped() {
        var registry = DeviceRegistry()
        let usb = [ConnectedDevice(udid: udid, connection: .usb)]
        registry.applyConnections(usb, now: t0)
        let stale = registry.markProbing(udid)

        // Detach and re-attach before the first probe returns.
        registry.applyConnections([], now: t0.addingTimeInterval(1))
        registry.applyConnections(usb, now: t0.addingTimeInterval(2))
        XCTAssertEqual(registry.udidsDueForProbe(now: t0.addingTimeInterval(2)), [udid], "reattach probes again")
        let fresh = registry.markProbing(udid)
        XCTAssertNotEqual(stale, fresh)

        // The stale result arrives first: ignored, and it must not clear the newer probe's in-flight flag.
        XCTAssertNil(registry.applyRead(
            udid: udid, result: .success(details(battery: 11)), now: t0.addingTimeInterval(3), generation: stale))
        XCTAssertNil(registry.states().first?.battery)
        XCTAssertTrue(registry.udidsDueForProbe(now: t0.addingTimeInterval(3)).isEmpty, "second probe still in flight")

        // The current probe's result is applied.
        XCTAssertNotNil(registry.applyRead(
            udid: udid, result: .success(details(battery: 77)), now: t0.addingTimeInterval(4), generation: fresh))
        XCTAssertEqual(registry.states().first?.battery?.level, 77)
    }

    func testNeedsTrustBacksOffAndRecovers() {
        var registry = DeviceRegistry()
        registry.applyConnections([ConnectedDevice(udid: udid, connection: .usb)], now: t0)
        registry.applyRead(udid: udid, result: .failure(.needsTrust), now: t0)
        XCTAssertEqual(registry.states().first?.issue, .needsTrust)
        XCTAssertTrue(registry.udidsDueForProbe(now: t0.addingTimeInterval(29)).isEmpty)
        XCTAssertEqual(registry.udidsDueForProbe(now: t0.addingTimeInterval(30)), [udid])

        registry.applyRead(udid: udid, result: .success(details()), now: t0.addingTimeInterval(30))
        XCTAssertNil(registry.states().first?.issue)
    }

    func testKnownDevicesLoadedAsUnreachable() {
        let known = KnownDevice(udid: udid, name: "Old phone", productType: "iPhone12,1", lastSeen: t0)
        let registry = DeviceRegistry(known: [known])
        let state = registry.states().first
        XCTAssertEqual(state?.name, "Old phone")
        XCTAssertEqual(state?.modelName, "iPhone 11")
        XCTAssertEqual(state?.isReachable, false)
        XCTAssertEqual(state?.lastSeen, t0)
    }

    func testReachableSortedFirst() {
        var registry = DeviceRegistry(known: [KnownDevice(udid: "A", name: "Aardvark", lastSeen: t0)])
        registry.applyConnections([ConnectedDevice(udid: "Z", connection: .usb)], now: t0)
        registry.applyRead(udid: "Z", result: .success(DeviceDetails(name: "Zed")), now: t0)
        XCTAssertEqual(registry.states().map(\.name), ["Zed", "Aardvark"])
    }

    func testLastBackupAttached() {
        var registry = DeviceRegistry()
        registry.applyConnections([ConnectedDevice(udid: udid, connection: .usb)], now: t0)
        registry.applyLastBackup(udid: udid, date: t0)
        XCTAssertEqual(registry.states().first?.lastBackup, t0)
    }
}

final class DeviceRegistryBackupInfoTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testNilDateAndSizeKeepCachedValues() {
        let known = KnownDevice(udid: "U", name: "P", lastSeen: t0, lastBackup: t0, backupSize: 42)
        var registry = DeviceRegistry(known: [known])
        XCTAssertEqual(registry.states().first?.lastBackup, t0)
        XCTAssertEqual(registry.states().first?.backupSize, 42)
        XCTAssertFalse(registry.applyLastBackup(udid: "U", date: nil))
        XCTAssertFalse(registry.applyBackupSize(udid: "U", size: nil))
        XCTAssertEqual(registry.states().first?.lastBackup, t0)
        XCTAssertTrue(registry.applyBackupSize(udid: "U", size: 7))
        XCTAssertEqual(registry.knownDevices().first?.backupSize, 7)
    }
}

final class DeviceRegistryBackupFolderTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testClearBackupForgetsDateAndSize() {
        var registry = DeviceRegistry()
        registry.applyConnections([ConnectedDevice(udid: "U", connection: .usb)], now: t0)
        registry.applyLastBackup(udid: "U", date: t0)
        registry.applyBackupSize(udid: "U", size: 123)
        XCTAssertTrue(registry.clearBackup(udid: "U"))
        XCTAssertNil(registry.states().first?.lastBackup)
        XCTAssertNil(registry.states().first?.backupSize)
        XCTAssertFalse(registry.clearBackup(udid: "U"), "nothing left to clear")
        XCTAssertFalse(registry.clearBackup(udid: "unknown"))
        // A nil date from a readable-but-unfinished backup still keeps a known date (unchanged behaviour).
        registry.applyLastBackup(udid: "U", date: t0)
        XCTAssertFalse(registry.applyLastBackup(udid: "U", date: nil))
        XCTAssertEqual(registry.states().first?.lastBackup, t0)
    }

    func testFirstSeenIsStampedOnceAndPersisted() {
        var registry = DeviceRegistry()
        registry.applyConnections([ConnectedDevice(udid: "U", connection: .usb)], now: t0)
        registry.applyRead(
            udid: "U", result: .success(DeviceDetails(name: "P", encryption: .unknown)), now: t0)
        registry.applyConnections([ConnectedDevice(udid: "U", connection: .usb)], now: t0.addingTimeInterval(500))
        XCTAssertEqual(registry.states().first?.firstSeen, t0)
        XCTAssertEqual(registry.knownDevices().first?.firstSeen, t0)

        // Reloaded from disk: kept; a device saved by an older version gets stamped when next seen.
        var reloaded = DeviceRegistry(known: registry.knownDevices())
        XCTAssertEqual(reloaded.states().first?.firstSeen, t0)
        var old = registry.knownDevices()
        old[0].firstSeen = nil
        reloaded = DeviceRegistry(known: old)
        XCTAssertNil(reloaded.states().first?.firstSeen)
        reloaded.applyConnections([ConnectedDevice(udid: "U", connection: .usb)], now: t0.addingTimeInterval(900))
        XCTAssertEqual(reloaded.states().first?.firstSeen, t0.addingTimeInterval(900))
    }

    func testAnUnchangedReadDoesNotRequestPersistingBecauseOfFirstSeen() {
        var registry = DeviceRegistry()
        registry.applyConnections([ConnectedDevice(udid: "U", connection: .usb)], now: t0)
        let details = DeviceDetails(name: "P", encryption: .unknown)
        XCTAssertNotNil(registry.applyRead(udid: "U", result: .success(details), now: t0))
        XCTAssertNil(registry.applyRead(udid: "U", result: .success(details), now: t0.addingTimeInterval(120)))
    }
}
