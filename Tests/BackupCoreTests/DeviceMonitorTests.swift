import XCTest
@testable import BackupCore

private final class FakeBackend: DeviceBackend, @unchecked Sendable {
    var present: [ConnectedDevice] = []
    var result: DeviceReadResult = .failure(.unreachable("none"))
    var listError: Error?

    func listDevices() async throws -> [ConnectedDevice] {
        if let listError { throw listError }
        return present
    }

    func readDetails(udid: String) async -> DeviceReadResult { result }
}

@MainActor
final class DeviceMonitorTests: XCTestCase {
    func testTickPublishesDeviceWithBatteryAndBackupDate() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent("UDID1")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let backupDate = Date(timeIntervalSince1970: 1_700_000_000)
        try PropertyListSerialization.data(fromPropertyList: ["Last Backup Date": backupDate], format: .xml, options: 0)
            .write(to: dir.appendingPathComponent("Info.plist"))

        let backend = FakeBackend()
        backend.present = [ConnectedDevice(udid: "UDID1", connection: .wifi)]
        backend.result = .success(DeviceDetails(
            name: "Phone", battery: BatteryStatus(level: 55, isCharging: true), encryption: .unencrypted))

        let monitor = DeviceMonitor(
            backend: backend, store: nil, backupFolder: BackupFolder(root: root),
            clock: { Date(timeIntervalSince1970: 1_800_000_000) })

        await monitor.tick()
        // The probe runs in a child task; give it a moment.
        for _ in 0..<50 where monitor.devices.first?.battery == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        await monitor.tick()

        let device = try XCTUnwrap(monitor.devices.first)
        XCTAssertEqual(device.name, "Phone")
        XCTAssertEqual(device.connections, [.wifi])
        XCTAssertEqual(device.battery, BatteryStatus(level: 55, isCharging: true))
        XCTAssertEqual(device.encryption, .unencrypted)
        XCTAssertEqual(device.lastBackup, backupDate)
        XCTAssertTrue(monitor.usbmuxAvailable)
    }

    func testUsbmuxFailureIsReported() async {
        let backend = FakeBackend()
        backend.listError = DeviceBackendError.usbmuxUnavailable(-3)
        let monitor = DeviceMonitor(backend: backend, store: nil, backupFolder: BackupFolder(root: URL(fileURLWithPath: "/nonexistent")))
        await monitor.tick()
        XCTAssertFalse(monitor.usbmuxAvailable)
    }
}

private final class OneDeviceBackend: DeviceBackend, @unchecked Sendable {
    func listDevices() async throws -> [ConnectedDevice] { [ConnectedDevice(udid: "UDID1", connection: .usb)] }
    func readDetails(udid: String) async -> DeviceReadResult { .failure(.unreachable("test")) }
}

@MainActor
final class DeletedBackupTests: XCTestCase {
    private func writeBackup(_ dir: URL, date: Date, payload: Int) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try PropertyListSerialization.data(
            fromPropertyList: ["SnapshotState": "finished", "Date": date], format: .xml, options: 0)
            .write(to: dir.appendingPathComponent("Status.plist"), options: .atomic)
        try Data(count: payload).write(to: dir.appendingPathComponent("Manifest.db"), options: .atomic)
    }

    private func settle(_ monitor: DeviceMonitor, until condition: () -> Bool) async {
        for _ in 0..<100 {
            await monitor.tick()
            if condition() { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testDeletedFolderClearsDateAndSizeAndRefreshesWhenItChanges() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent("UDID1")
        let first = Date(timeIntervalSince1970: 1_700_000_000)
        try writeBackup(dir, date: first, payload: 200_000)

        var missing: [String] = []
        let monitor = DeviceMonitor(
            backend: OneDeviceBackend(), store: nil, backupFolder: BackupFolder(root: root),
            clock: { Date(timeIntervalSince1970: 1_800_000_000) })
        monitor.onBackupFolderMissing = { missing.append($0) }

        await settle(monitor) { monitor.devices.first?.backupSize != nil }
        XCTAssertEqual(monitor.devices.first?.lastBackup, first)
        let size1 = try XCTUnwrap(monitor.devices.first?.backupSize)
        XCTAssertGreaterThan(size1, 0)
        XCTAssertTrue(missing.isEmpty)
        XCTAssertNotNil(monitor.devices.first?.firstSeen, "first-seen is stamped on attach")

        // A new backup rewrites the folder: date and size follow after a re-check.
        let second = Date(timeIntervalSince1970: 1_700_500_000)
        try writeBackup(dir, date: second, payload: 2_000_000)
        monitor.recheckBackupFolders()
        await settle(monitor) { (monitor.devices.first?.backupSize ?? 0) > size1 }
        XCTAssertEqual(monitor.devices.first?.lastBackup, second)
        XCTAssertGreaterThan(try XCTUnwrap(monitor.devices.first?.backupSize), size1)

        // Deleted in Finder: "Last backup: never".
        try FileManager.default.removeItem(at: dir)
        monitor.recheckBackupFolders()
        await settle(monitor) { monitor.devices.first?.lastBackup == nil }
        XCTAssertNil(monitor.devices.first?.lastBackup)
        XCTAssertNil(monitor.devices.first?.backupSize)
        XCTAssertEqual(missing.last, "UDID1")

        // And it must not come back by itself.
        monitor.recheckBackupFolders()
        await monitor.tick()
        XCTAssertNil(monitor.devices.first?.lastBackup)
    }

    func testRecheckIsOnlyDoneOnRequestOrEveryTenMinutes() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent("UDID1")
        try writeBackup(dir, date: Date(timeIntervalSince1970: 1_700_000_000), payload: 10)
        let now = ClockBox(Date(timeIntervalSince1970: 1_800_000_000))
        let monitor = DeviceMonitor(
            backend: OneDeviceBackend(), store: nil, backupFolder: BackupFolder(root: root), clock: { now.value })
        await settle(monitor) { monitor.devices.first?.lastBackup != nil }
        try FileManager.default.removeItem(at: dir)

        now.value = now.value.addingTimeInterval(599)
        await monitor.tick()
        XCTAssertNotNil(monitor.devices.first?.lastBackup, "not re-checked yet")
        now.value = now.value.addingTimeInterval(2)
        await monitor.tick()
        XCTAssertNil(monitor.devices.first?.lastBackup, "10 minutes passed")
    }
}

private final class ClockBox: @unchecked Sendable {
    var value: Date
    init(_ value: Date) { self.value = value }
}
