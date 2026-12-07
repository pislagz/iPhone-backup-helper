import AppKit
import BackupCore
import SwiftUI

/// Whether the menu-bar icon is currently detected as hidden (drives the warning row in Settings).
@MainActor
final class MenuBarIconStatus: ObservableObject {
    static let shared = MenuBarIconStatus()
    @Published var hidden = false
}

/// Owns the app's windows (plain AppKit windows, no SwiftUI scenes, so nothing opens or is restored
/// by itself), the menu-bar status item and the activation policy, for both app modes.
@MainActor
final class WindowCoordinator {
    static let shared = WindowCoordinator()

    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var statusItem: StatusItemController?
    private var observing = false
    private var launchCheckDone = false
    private var noticeShown = false
    private var hiddenIconNotifier: HiddenIconNotifier?
    /// Set by the app delegate: the app was started as a login item (no window opens then).
    var launchedAsLogin = false

    private(set) var mode: AppMode = .menuBar
    private(set) var showDockIcon = false

    /// Applies the settings: status item present or not, main window closed in Menu bar mode, policy.
    func configure(mode: AppMode, showDockIcon: Bool) {
        let modeChanged = mode != self.mode || !configuredOnce
        configuredOnce = true
        self.mode = mode
        self.showDockIcon = showDockIcon
        startObserving()
        if modeChanged {
            AppLog.shared.log(.info, "window", "app mode: \(mode.rawValue)")
            syncStatusItem()
            if mode == .menuBar { closeMainWindow() }
        }
        updatePolicy()
    }
    private var configuredOnce = false

    private func syncStatusItem() {
        if AppPresentation.hasStatusItem(mode: mode) {
            guard statusItem == nil, let model = AppDelegate.model else { return }
            let item = StatusItemController(model: model, openSettings: { [weak self] in self?.showSettingsWindow() })
            statusItem = item
            item.checkAfterLayout { [weak self] state in self?.iconChecked(state) }
        } else {
            statusItem?.remove()
            statusItem = nil
            MenuBarIconStatus.shared.hidden = false
        }
    }

    // MARK: Hidden menu-bar icon

    private func iconChecked(_ state: MenuBarIconState) {
        guard mode == .menuBar else { return }
        MenuBarIconStatus.shared.hidden = state.isHidden
        guard !launchCheckDone else { return }
        launchCheckDone = true
        noticeIfNeeded(state)
    }

    /// Re-reads the icon state (Settings became key, screens changed). No timers.
    func refreshIconState(reason: String) {
        guard mode == .menuBar, launchCheckDone, let item = statusItem else { return }
        MenuBarIconStatus.shared.hidden = item.evaluate(reason: reason).isHidden
    }

    /// Reopen: the launch check may have found the icon hidden while the notice was not shown yet
    /// (e.g. the check finished before). Shows it at most once per launch.
    func noticeOnReopen() {
        guard mode == .menuBar, launchCheckDone, let item = statusItem else { return }
        let state = item.evaluate(reason: "reopen")
        MenuBarIconStatus.shared.hidden = state.isHidden
        noticeIfNeeded(state)
    }

    private func noticeIfNeeded(_ state: MenuBarIconState) {
        guard mode == .menuBar, state.isHidden, !noticeShown, let model = AppDelegate.model,
              !model.settings.general.suppressHiddenIconNotice else { return }
        noticeShown = true
        if let window = settingsWindow, window.isVisible {
            AppLog.shared.log(.info, "window", "menu bar icon hidden: showing notice sheet")
            runAlert(on: window, model: model)
        } else if launchedAsLogin {
            AppLog.shared.log(.info, "window", "menu bar icon hidden: posting notification (login start)")
            if hiddenIconNotifier == nil {
                hiddenIconNotifier = HiddenIconNotifier { [weak self] in self?.showSettingsWindow() }
            }
            hiddenIconNotifier?.post { posted in
                AppLog.shared.log(.info, "window", "hidden-icon notification posted: \(posted)")
            }
        } else {
            AppLog.shared.log(.info, "window", "menu bar icon hidden: showing notice alert")
            runAlert(on: nil, model: model)
        }
    }

    private func runAlert(on window: NSWindow?, model: AppModel) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = HiddenIconNotice.title
        alert.informativeText = HiddenIconNotice.text
        alert.addButton(withTitle: HiddenIconNotice.switchButton)
        alert.addButton(withTitle: HiddenIconNotice.keepButton)
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = HiddenIconNotice.suppressionButton
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if alert.suppressionButton?.state == .on { model.settings.general.suppressHiddenIconNotice = true }
            if response == .alertFirstButtonReturn {
                AppLog.shared.log(.info, "window", "notice: switching to Windows mode")
                model.settings.general.appMode = .windows
            }
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            NSApplication.shared.activate(ignoringOtherApps: true)
            DispatchQueue.main.async { MainActor.assumeIsolated { finish(alert.runModal()) } }
        }
    }

    func show(_ kind: AppWindowKind) {
        switch kind {
        case .main: showMainWindow()
        case .settings: showSettingsWindow()
        }
    }

    /// The device-list window. Only exists in Windows mode.
    func showMainWindow() {
        guard mode == .windows, let model = AppDelegate.model else { return }
        if mainWindow == nil {
            let view = MenuContentView(
                monitor: model.monitor, backups: model.backups, scheduler: model.scheduler,
                statusCenter: model.statusCenter, style: .window, openSettings: { [weak self] in self?.showSettingsWindow() })
            mainWindow = makeWindow(
                title: AppPresentation.mainWindowTitle, content: view,
                minSize: NSSize(width: 360, height: 320), size: NSSize(width: 400, height: 460))
        }
        present(mainWindow!)
    }

    func showSettingsWindow() {
        guard let model = AppDelegate.model else { return }
        if settingsWindow == nil {
            settingsWindow = makeWindow(
                title: AppPresentation.settingsWindowTitle, content: SettingsView(model: model),
                minSize: NSSize(width: 720, height: 560), size: NSSize(width: 760, height: 600))
        }
        present(settingsWindow!)
    }

    func closeMainWindow() {
        mainWindow?.close()
        mainWindow = nil
    }

    private func makeWindow<Content: View>(title: String, content: Content, minSize: NSSize, size: NSSize) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        // Closing must only hide the window: a released window or a quit-on-last-window rule would
        // make the app vanish.
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentMinSize = minSize
        window.setContentSize(size)
        window.center()
        return window
    }

    private func present(_ window: NSWindow) {
        setPolicy(.regular) // a window of an accessory app can't properly come to the front
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        updatePolicy()
    }

    private var appWindows: [NSWindow] { [mainWindow, settingsWindow].compactMap { $0 } }

    func updatePolicy() {
        let visible = appWindows.contains { $0.isVisible || $0.isMiniaturized }
        setPolicy(AppPresentation.policy(mode: mode, showDockIcon: showDockIcon, hasVisibleAppWindow: visible))
    }

    private func setPolicy(_ policy: PresentationPolicy) {
        let app = NSApplication.shared
        let target: NSApplication.ActivationPolicy = policy == .regular ? .regular : .accessory
        guard app.activationPolicy() != target else { return }
        app.setActivationPolicy(target)
        if target == .regular { app.activate(ignoringOtherApps: true) }
    }

    private func startObserving() {
        guard !observing else { return }
        observing = true
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let window = note.object as? NSWindow else { return }
                if window === self.settingsWindow || window === self.mainWindow {
                    AppDelegate.model?.monitor.recheckBackupFolders() // deleted/changed backups, Full Disk Access
                }
                guard window === self.settingsWindow else { return }
                self.refreshIconState(reason: "Settings became key")
            }
        }
        center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIconState(reason: "screens changed") }
        }
        for name in [
            NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
        ] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // willClose arrives while the window still counts as visible: look one turn later.
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.updatePolicy() } }
            }
        }
    }

    /// True when macOS started the app as a login item. Uses the Apple event that launched us
    /// (`keyAEPropData == keyAELaunchedAsLogInItem`). Whether SMAppService.mainApp launches set it
    /// is unverified; if it doesn't, the window is simply shown at login too (the safe failure mode).
    static func launchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        let value = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
        return value == OSType(keyAELaunchedAsLogInItem)
    }
}
