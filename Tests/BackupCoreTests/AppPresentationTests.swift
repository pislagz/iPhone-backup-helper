import XCTest
@testable import BackupCore

final class AppPresentationTests: XCTestCase {
    func testPolicyMenuBarMode() {
        XCTAssertEqual(AppPresentation.policy(mode: .menuBar, showDockIcon: false, hasVisibleAppWindow: false), .accessory)
        XCTAssertEqual(AppPresentation.policy(mode: .menuBar, showDockIcon: false, hasVisibleAppWindow: true), .regular)
        XCTAssertEqual(AppPresentation.policy(mode: .menuBar, showDockIcon: true, hasVisibleAppWindow: false), .regular)
        XCTAssertEqual(AppPresentation.policy(mode: .menuBar, showDockIcon: true, hasVisibleAppWindow: true), .regular)
    }

    func testPolicyWindowsModeIsAlwaysRegular() {
        for dock in [false, true] {
            for visible in [false, true] {
                XCTAssertEqual(AppPresentation.policy(mode: .windows, showDockIcon: dock, hasVisibleAppWindow: visible), .regular)
            }
        }
    }

    func testStatusItemOnlyInMenuBarMode() {
        XCTAssertTrue(AppPresentation.hasStatusItem(mode: .menuBar))
        XCTAssertFalse(AppPresentation.hasStatusItem(mode: .windows))
    }

    func testLaunchAndReopenWindows() {
        XCTAssertEqual(AppPresentation.windowAtLaunch(mode: .menuBar, launchedAsLoginItem: false), .settings)
        XCTAssertEqual(AppPresentation.windowAtLaunch(mode: .windows, launchedAsLoginItem: false), .main)
        XCTAssertNil(AppPresentation.windowAtLaunch(mode: .menuBar, launchedAsLoginItem: true))
        XCTAssertNil(AppPresentation.windowAtLaunch(mode: .windows, launchedAsLoginItem: true))
        XCTAssertEqual(AppPresentation.windowOnReopen(mode: .menuBar), .settings)
        XCTAssertEqual(AppPresentation.windowOnReopen(mode: .windows), .main)
    }

    func testAppModeDefaultsAndPersistence() throws {
        XCTAssertEqual(GeneralSettings().appMode, .menuBar)
        let old = try JSONDecoder().decode(GeneralSettings.self, from: Data(#"{"notifyFailed": false}"#.utf8))
        XCTAssertEqual(old.appMode, .menuBar)
        let wrong = try JSONDecoder().decode(GeneralSettings.self, from: Data(#"{"appMode": "bogus"}"#.utf8))
        XCTAssertEqual(wrong.appMode, .menuBar)
        let on = GeneralSettings(appMode: .windows)
        let back = try JSONDecoder().decode(GeneralSettings.self, from: JSONEncoder().encode(on))
        XCTAssertEqual(back.appMode, .windows)
    }

    @MainActor
    func testAppModeSurvivesStoreReload() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ibh-\(UUID().uuidString)/settings.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = SettingsStore(fileURL: url)
        store.general.appMode = .windows
        XCTAssertEqual(SettingsStore(fileURL: url).general.appMode, .windows)
    }

    func testShowDockIconDefaultsAndPersistence() throws {
        XCTAssertFalse(GeneralSettings().showDockIcon)
        let old = try JSONDecoder().decode(GeneralSettings.self, from: Data(#"{"notifyFailed": false}"#.utf8))
        XCTAssertFalse(old.showDockIcon)
        let wrong = try JSONDecoder().decode(GeneralSettings.self, from: Data(#"{"showDockIcon": "yes"}"#.utf8))
        XCTAssertFalse(wrong.showDockIcon)
        let on = GeneralSettings(showDockIcon: true)
        let back = try JSONDecoder().decode(GeneralSettings.self, from: JSONEncoder().encode(on))
        XCTAssertTrue(back.showDockIcon)
    }

    @MainActor
    func testShowDockIconSurvivesStoreReload() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ibh-\(UUID().uuidString)/settings.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = SettingsStore(fileURL: url)
        store.general.showDockIcon = true
        XCTAssertTrue(SettingsStore(fileURL: url).general.showDockIcon)
    }

    func testSuppressHiddenIconNoticeDefaultsAndPersistence() throws {
        XCTAssertFalse(GeneralSettings().suppressHiddenIconNotice)
        let old = try JSONDecoder().decode(GeneralSettings.self, from: Data(#"{"notifyFailed": false}"#.utf8))
        XCTAssertFalse(old.suppressHiddenIconNotice)
        let wrong = try JSONDecoder().decode(GeneralSettings.self, from: Data(#"{"suppressHiddenIconNotice": "yes"}"#.utf8))
        XCTAssertFalse(wrong.suppressHiddenIconNotice)
        let on = GeneralSettings(suppressHiddenIconNotice: true)
        let back = try JSONDecoder().decode(GeneralSettings.self, from: JSONEncoder().encode(on))
        XCTAssertTrue(back.suppressHiddenIconNotice)
    }

    @MainActor
    func testSuppressHiddenIconNoticeSurvivesStoreReload() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ibh-\(UUID().uuidString)/settings.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = SettingsStore(fileURL: url)
        store.general.suppressHiddenIconNotice = true
        XCTAssertTrue(SettingsStore(fileURL: url).general.suppressHiddenIconNotice)
    }
}
