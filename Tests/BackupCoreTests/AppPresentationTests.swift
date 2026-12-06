import XCTest
@testable import BackupCore

final class AppPresentationTests: XCTestCase {
    func testPolicyFollowsWindowsAndSetting() {
        XCTAssertEqual(AppPresentation.policy(showDockIcon: false, hasVisibleAppWindow: false), .accessory)
        XCTAssertEqual(AppPresentation.policy(showDockIcon: false, hasVisibleAppWindow: true), .regular)
        XCTAssertEqual(AppPresentation.policy(showDockIcon: true, hasVisibleAppWindow: false), .regular)
        XCTAssertEqual(AppPresentation.policy(showDockIcon: true, hasVisibleAppWindow: true), .regular)
    }

    func testLaunchWindowDecision() {
        XCTAssertTrue(AppPresentation.shouldOpenWindowAtLaunch(launchedAsLoginItem: false))
        XCTAssertFalse(AppPresentation.shouldOpenWindowAtLaunch(launchedAsLoginItem: true))
    }

    func testAppWindowDetection() {
        XCTAssertTrue(AppPresentation.isAppWindow(identifier: nil, title: "iPhone Backup Helper"))
        XCTAssertTrue(AppPresentation.isAppWindow(identifier: nil, title: "iPhone Backup Helper Settings"))
        XCTAssertTrue(AppPresentation.isAppWindow(identifier: "main-AppWindow-1", title: ""))
        XCTAssertTrue(AppPresentation.isAppWindow(identifier: "settings-AppWindow-2", title: ""))
        XCTAssertFalse(AppPresentation.isAppWindow(identifier: "SwiftUI.MenuBarExtra", title: ""))
        XCTAssertFalse(AppPresentation.isAppWindow(identifier: nil, title: "Item-0"))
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
}
