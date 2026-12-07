import AppKit
import BackupCore
import Combine
import SwiftUI

/// Plain AppKit entry point: no SwiftUI scenes, so no window is ever opened or restored by itself
/// and the menu-bar icon is an NSStatusItem (see `StatusItemController`).
@main
enum EntryPoint {
    @MainActor static let delegate = AppDelegate()

    static func main() {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.delegate = delegate
            app.run()
        }
    }
}

/// Makes quitting safe while a backup runs: cancel it, wait for the cleanup (partial files removed,
/// device sync lock released), and only then exit.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set by `AppModel.init`.
    @MainActor static weak var model: AppModel?
    @MainActor private var ownedModel: AppModel?

    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        let model = AppModel() // applies the mode: status item, activation policy
        ownedModel = model
        // Login-item starts stay quiet; manual launches open the window of the current mode.
        let login = WindowCoordinator.launchedAsLoginItem()
        AppLog.shared.log(.info, "app", "launched as login item: \(login)")
        WindowCoordinator.shared.launchedAsLogin = login
        let mode = model.settings.general.appMode
        if let kind = AppPresentation.windowAtLaunch(mode: mode, launchedAsLoginItem: login) {
            WindowCoordinator.shared.show(kind)
        }
    }

    /// Double-clicking the app again (or its Dock icon) opens the window of the current mode.
    @MainActor
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        WindowCoordinator.shared.show(AppPresentation.windowOnReopen(mode: WindowCoordinator.shared.mode))
        WindowCoordinator.shared.noticeOnReopen()
        return true
    }

    /// Closing the windows must never quit the app (backups and schedules keep running).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// The Dock icon's menu (Quit is added by macOS).
    @MainActor
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        if WindowCoordinator.shared.mode == .windows {
            menu.addItem(withTitle: "Show Devices", action: #selector(showMain), keyEquivalent: "").target = self
        }
        let backupItems = AppDelegate.model.map { BackupMenuItems.shared.items(model: $0) } ?? []
        backupItems.forEach { menu.addItem($0) }
        if !backupItems.isEmpty { menu.addItem(.separator()) }
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: "").target = self
        return menu
    }

    @MainActor @objc private func showMain() { WindowCoordinator.shared.showMainWindow() }
    @MainActor @objc func showSettings() { WindowCoordinator.shared.showSettingsWindow() }

    /// A minimal main menu: gives Windows mode (and the Settings window) ⌘Q, ⌘, and text editing keys.
    @MainActor
    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let app = NSMenu(); appItem.submenu = app
        let settings = app.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Quit iPhone Backup Helper", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let fileItem = NSMenuItem(); main.addItem(fileItem)
        let file = NSMenu(title: "File"); fileItem.submenu = file
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        // Backup: Cancel Pending Backup / Stop Backup (the only place in Windows mode besides the Dock menu).
        let backupItem = NSMenuItem(); main.addItem(backupItem)
        let backup = NSMenu(title: "Backup"); backupItem.submenu = backup
        backup.delegate = BackupMenuItems.shared
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit"); editItem.submenu = edit
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let windowItem = NSMenuItem(); main.addItem(windowItem)
        let window = NSMenu(title: "Window"); windowItem.submenu = window
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        NSApp.windowsMenu = window
        NSApp.mainMenu = main
    }

    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = Self.model, model.backups.isBusy else { return .terminateNow }
        AppLog.shared.log(.info, "app", "quit requested during a backup: cancelling it first")
        Task { @MainActor in
            let clean = await model.backups.shutdown(timeout: 25)
            if !clean { AppLog.shared.log(.error, "app", "backup did not stop in time; quitting anyway") }
            AppLog.shared.flush()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// Owns the long-lived objects of the app.
@MainActor
final class AppModel: ObservableObject {
    let monitor: DeviceMonitor
    let backups: BackupController
    let settings: SettingsStore
    let scheduler: BackupScheduler
    let statusCenter: MenuBarStatusCenter
    private var fullDiskAccessNotified = false
    private let notifier: UserNotificationNotifier
    private var observers: [NSObjectProtocol] = []
    private var cancellables: Set<AnyCancellable> = []

    init() {
        OfflineGuard.sanitizeEnvironment() // before any library call
        AppLog.shared.log(.info, "app", "iPhone Backup Helper started")
        let settings = SettingsStore()
        let monitor = DeviceMonitor()
        let notifier = UserNotificationNotifier()
        let backups = BackupController(
            notifier: notifier,
            history: BackupHistoryStore(),
            passcodeWaitProvider: { [settings] udid in settings.settings(for: udid).passcodeWaitSeconds })
        backups.deviceLookup = { [monitor] udid in monitor.devices.first { $0.udid == udid } }
        let folder = BackupFolder()
        let scheduler = BackupScheduler(
            controller: backups,
            devices: { [monitor] in monitor.devices },
            settings: { [settings] in settings.settings(for: $0) },
            lastBackup: { folder.lastBackupDate(udid: $0) },
            macState: { MacState.current(backupRoot: folder.root) },
            awakeKeeper: WindowAwakeKeeper(),
            pendingAwakeKeeper: WindowAwakeKeeper(reason: "iPhone backup pending"),
            keepAwakeEnabled: { [settings] in settings.general.keepAwakeDuringWindows })
        backups.onFinished = { [monitor, weak scheduler] in
            monitor.refreshBackupFolderSoon()
            scheduler?.evaluate() // the ✓ state follows a finished backup at once
        }
        monitor.onBackupFolderMissing = { [weak backups] udid in backups?.backupFolderMissing(udid: udid) }
        self.settings = settings
        self.monitor = monitor
        self.backups = backups
        self.scheduler = scheduler
        self.notifier = notifier
        self.statusCenter = MenuBarStatusCenter(
            monitor: monitor, backups: backups, scheduler: scheduler, settings: settings)
        AppDelegate.model = self

        WindowCoordinator.shared.configure(
            mode: settings.general.appMode, showDockIcon: settings.general.showDockIcon)
        // Mode and Dock-icon changes apply at once (@Published fires before the value is stored).
        settings.$general.dropFirst().sink { [weak scheduler] general in
            Task { @MainActor in
                WindowCoordinator.shared.configure(mode: general.appMode, showDockIcon: general.showDockIcon)
                scheduler?.evaluate() // e.g. "keep the Mac awake" toggled
            }
        }.store(in: &cancellables)

        // One notification per launch when Full Disk Access turns out to be missing (needs the user).
        monitor.$diskAccess.sink { [weak self] access in
            Task { @MainActor [weak self] in
                guard access == .denied, let self, !self.fullDiskAccessNotified else { return }
                self.fullDiskAccessNotified = true
                self.notifier.fullDiskAccessMissing()
            }
        }.store(in: &cancellables)

        monitor.start()
        scheduler.start()
        observeSystemEvents()
        // @Published fires before the value is stored; look at it one turn later.
        monitor.$devices.dropFirst().sink { [weak scheduler, weak backups] _ in
            Task { @MainActor in
                backups?.deviceListChanged()
                scheduler?.evaluate()
            }
        }.store(in: &cancellables)
        // Changing a device's settings takes effect right away.
        settings.$devices.dropFirst().sink { [weak scheduler] _ in
            Task { @MainActor in scheduler?.evaluate() }
        }.store(in: &cancellables)
    }

    /// Sleep, wake, clock and time-zone changes.
    private func observeSystemEvents() {
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // The connections to the iPhones won't survive the sleep: stop cleanly now, don't wait for
            // timeouts after wake. Whatever is still due is started again after wake.
            // Already on the main queue: issue the abort now, before the system goes to sleep.
            MainActor.assumeIsolated { self?.backups.suspendForSleep() }
        })
        observers.append(workspace.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.handleWake() }
        })
        for name in [NSNotification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            observers.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.scheduler.evaluate() }
            })
        }
    }

    /// Right after wake the device list is the one from before the sleep: a device that was unplugged
    /// meanwhile still looks reachable, and a backup started now would fail and then be delayed by the
    /// retry interval. So: hold automatic starts, refresh the list now and again once usbmuxd has caught
    /// up (15 s), and only then let the scheduler start backups.
    private func handleWake() async {
        scheduler.holdStarts(for: 60) // safety limit; released below
        await monitor.refreshNow()
        try? await Task.sleep(nanoseconds: 15_000_000_000)
        await monitor.refreshNow()
        try? await Task.sleep(nanoseconds: 2_000_000_000) // let the detail reads finish
        scheduler.releaseStarts()
    }
}
