import AppKit
import BackupCore
import SwiftUI

/// Owns the app's windows (plain AppKit windows, no SwiftUI scenes, so nothing opens or is restored
/// by itself), the menu-bar status item and the activation policy, for both app modes.
@MainActor
final class WindowCoordinator {
    static let shared = WindowCoordinator()

    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var statusItem: StatusItemController?
    private var observing = false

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
            statusItem = StatusItemController(model: model, openSettings: { [weak self] in self?.showSettingsWindow() })
        } else {
            statusItem?.remove()
            statusItem = nil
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
                style: .window, openSettings: { [weak self] in self?.showSettingsWindow() })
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
