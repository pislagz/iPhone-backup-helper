import XCTest
@testable import BackupCore

final class LastBackupTextTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    private let gb = Locale(identifier: "en_GB")

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func when(_ d: Date?, now: Date, locale: Locale? = nil) -> String {
        LastBackupText.when(d, now: now, calendar: calendar, locale: locale ?? gb)
    }

    func testTodayYesterdayOlder() {
        let now = date(2026, 12, 6, 22, 0)
        XCTAssertEqual(when(date(2026, 12, 6, 20, 4), now: now), "Today at 20:04")
        XCTAssertEqual(when(date(2026, 12, 5, 21, 10), now: now), "Yesterday at 21:10")
        XCTAssertEqual(when(date(2026, 11, 30, 20, 4), now: now), "30 Nov at 20:04")
    }

    func testYesterdayAcrossMidnightAndYearBoundary() {
        let now = date(2027, 1, 1, 0, 30)
        XCTAssertEqual(when(date(2026, 12, 31, 23, 50), now: now), "Yesterday at 23:50")
        XCTAssertEqual(when(date(2026, 12, 30, 12, 0), now: now), "30 Dec 2026 at 12:00")
    }

    func testNever() {
        XCTAssertEqual(when(nil, now: date(2026, 12, 6, 12, 0)), "never")
    }

    func testTwelveHourLocale() {
        let now = date(2026, 12, 6, 22, 0)
        let text = when(date(2026, 12, 6, 20, 4), now: now, locale: Locale(identifier: "en_US"))
        XCTAssertTrue(text.hasPrefix("Today at 8:04"), text)
        XCTAssertTrue(text.contains("PM"), text)
    }

    func testLineWithAndWithoutSize() {
        let now = date(2026, 12, 6, 22, 0)
        let d = date(2026, 12, 6, 20, 4)
        XCTAssertEqual(LastBackupText.line(date: d, size: nil, now: now, calendar: calendar, locale: gb),
                       "Last backup: Today at 20:04")
        XCTAssertEqual(LastBackupText.line(date: d, size: 0, now: now, calendar: calendar, locale: gb),
                       "Last backup: Today at 20:04")
        let withSize = LastBackupText.line(date: d, size: 48_200_000_000, now: now, calendar: calendar, locale: gb)
        XCTAssertTrue(withSize.hasPrefix("Last backup: Today at 20:04 · "), withSize)
        XCTAssertTrue(withSize.hasSuffix("GB"), withSize)
        XCTAssertEqual(LastBackupText.line(date: nil, size: nil, now: now, calendar: calendar, locale: gb),
                       "Last backup: never")
    }
}

final class BackupFolderSizeTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("size-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func testCountsNestedFilesAndMissingFolderIsNil() throws {
        let folder = BackupFolder(root: root)
        XCTAssertNil(folder.sizeOnDisk(udid: "NOPE"))
        let dir = folder.directory(for: "U")
        let sub = dir.appendingPathComponent("ab", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        XCTAssertEqual(folder.sizeOnDisk(udid: "U"), 0)
        try Data(count: 100_000).write(to: dir.appendingPathComponent("a"))
        try Data(count: 50_000).write(to: sub.appendingPathComponent("b"))
        let size = try XCTUnwrap(folder.sizeOnDisk(udid: "U"))
        XCTAssertGreaterThanOrEqual(size, 150_000)
        XCTAssertLessThan(size, 150_000 + 2 * 1_048_576)
    }

    func testDoesNotFollowSymlinksOutOfFolder() throws {
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data(count: 5_000_000).write(to: outside.appendingPathComponent("big"))
        let folder = BackupFolder(root: root.appendingPathComponent("backups"))
        let dir = folder.directory(for: "U")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(count: 10_000).write(to: dir.appendingPathComponent("f"))
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("dirlink"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(
            at: dir.appendingPathComponent("filelink"), withDestinationURL: outside.appendingPathComponent("big"))
        let size = try XCTUnwrap(folder.sizeOnDisk(udid: "U"))
        XCTAssertLessThan(size, 1_000_000)
    }
}
