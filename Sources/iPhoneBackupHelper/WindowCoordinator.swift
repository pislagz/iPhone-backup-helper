import AppKit
import BackupCore
import SwiftUI

/// Opens the main window from AppKit code (launch, "reopen") and keeps the activation policy in step
/// with the windows that are open.
///
/// SwiftUI only hands out `openWindow` inside views. The menu-bar label view is created at launch (even
/// when the icon is hidden behind the notch), so it registers the action here; a request made before
/// that is remembered and carried out on registration. If the window already exists (also minimised)
/// it is brought to the front directly.
@MainActor
final class WindowCoordinator {
    static let shared = WindowCoordinator()

    private var openMainWindow: (() -> Void)?
    private var openSettingsWindow: (() -> Void)?
    private var pendingShow = false
    /// Plain AppKit windows, used when the menu-bar label (and so SwiftUI's `openWindow`) never appears
    /// (icon not allowed in the menu bar, MenuBarExtra not rendered). Kept and reused, never duplicated.
    private var fallbackMain: NSWindow?
    private var fallbackSettings: NSWindow?
    private(set) var labelAppeared = false
    private var observing = false

    /// "Show icon in Dock" setting.
    var showDockIcon = false {
        didSet { updatePolicy() }
    }

    func register(openWindow: OpenWindowAction) {
        openMainWindow = { openWindow(id: MainWindow.id) }
        openSettingsWindow = { openWindow(id: SettingsWindow.id) }
        if !labelAppeared { AppLog.shared.log(.info, "window", "menu bar label appeared (openWindow registered)") }
        labelAppeared = true
        startObserving()
        if pendingShow {
            pendingShow = false
            showMainWindow()
        }
    }

    func showMainWindow() {
        setPolicy(.regular) // a window of an accessory app can't properly come to the front
        if let window = appWindows().first(where: { $0.title == AppPresentation.mainWindowTitle }),
            window.isVisible || window.isMiniaturized
        {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else if let fallback = fallbackMain {
            AppLog.shared.log(.info, "window", "main window: reusing AppKit fallback window")
            present(fallback)
        } else if let open = openMainWindow {
            AppLog.shared.log(.info, "window", "main window: opened via SwiftUI openWindow")
            open()
        } else {
            pendingShow = true
            AppLog.shared.log(.info, "window", "main window requested, openWindow not registered yet; fallback in 1 s")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                MainActor.assumeIsolated { self?.fallbackIfStillPending() }
            }
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        // The window may be created a moment later; make sure it ends up in front.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            self.appWindows().first { $0.title == AppPresentation.mainWindowTitle && $0.isVisible }?
                .makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            self.updatePolicy()
        }
    }

    private func fallbackIfStillPending() {
        guard pendingShow else { return } // registered meanwhile and handled
        pendingShow = false
        // SwiftUI may have opened the scene window by itself in the meantime.
        if appWindows().contains(where: { $0.title == AppPresentation.mainWindowTitle && ($0.isVisible || $0.isMiniaturized) }) {
            AppLog.shared.log(.info, "window", "main window: already open (scene), no fallback needed")
            return
        }
        guard let model = AppDelegate.model else { return }
        AppLog.shared.log(.info, "window", "menu bar label did not appear within 1 s (icon not rendered or not allowed?): using AppKit fallback window")
        let view = MenuContentView(
            monitor: model.monitor, backups: model.backups, scheduler: model.scheduler,
            style: .window, openSettings: { [weak self] in self?.showSettingsWindow() })
        let window = makeWindow(title: AppPresentation.mainWindowTitle, content: view, minSize: NSSize(width: 360, height: 320),
                                size: NSSize(width: 400, height: 460))
        fallbackMain = window
        present(window)
    }

    /// Settings from the AppKit fallback window (or anywhere without a working `openWindow`).
    func showSettingsWindow() {
        setPolicy(.regular)
        if let window = appWindows().first(where: { $0.title == AppPresentation.settingsWindowTitle }),
            window.isVisible || window.isMiniaturized
        {
            present(window)
        } else if let fallback = fallbackSettings {
            present(fallback)
        } else if let open = openSettingsWindow {
            open()
            NSApplication.shared.activate(ignoringOtherApps: true)
        } else if let model = AppDelegate.model {
            AppLog.shared.log(.info, "window", "settings: using AppKit fallback window")
            let window = makeWindow(
                title: AppPresentation.settingsWindowTitle, content: SettingsView(model: model),
                minSize: NSSize(width: 720, height: 560), size: NSSize(width: 760, height: 600))
            fallbackSettings = window
            present(window)
        }
    }

    private func makeWindow<Content: View>(title: String, content: Content, minSize: NSSize, size: NSSize) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.contentMinSize = minSize
        window.setContentSize(size)
        window.center()
        return window
    }

    private func present(_ window: NSWindow) {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        updatePolicy()
    }

    /// SwiftUI may open `Window` scenes by itself at launch; a login-item start must stay quiet.
    func hideAppWindows() {
        AppLog.shared.log(.info, "window", "login-item start: hiding any window opened by SwiftUI")
        for window in appWindows() where window.isVisible { window.orderOut(nil) }
        updatePolicy()
    }

    func appWindows() -> [NSWindow] {
        NSApplication.shared.windows.filter {
            AppPresentation.isAppWindow(identifier: $0.identifier?.rawValue, title: $0.title)
        }
    }

    func updatePolicy() {
        let visible = appWindows().contains { $0.isVisible || $0.isMiniaturized }
        setPolicy(AppPresentation.policy(showDockIcon: showDockIcon, hasVisibleAppWindow: visible))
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
            NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification,
            NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
            NSWindow.didExposeNotification,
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

enum MainWindow {
    static let id = "main"
}

/// The menu-bar icon. Its view exists from launch on, which makes it the place to grab `openWindow`.
struct MenuBarLabel: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: "iphone.gen3")
            .onAppear { WindowCoordinator.shared.register(openWindow: openWindow) }
    }
}
