import AppKit
import BackupCore
import SwiftUI

/// The menu-bar icon (Menu bar mode). Left click: popover with the device list. Right click or
/// ctrl-click: small menu with Settings… and Quit. SwiftUI's MenuBarExtra can't tell the clicks apart.
@MainActor
final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let model: AppModel
    private let openSettings: () -> Void

    init(model: AppModel, openSettings: @escaping () -> Void) {
        self.model = model
        self.openSettings = openSettings
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "iphone.gen3", accessibilityDescription: "iPhone Backup Helper")
            image?.isTemplate = true
            button.image = image
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        let content = MenuContentView(
            monitor: model.monitor, backups: model.backups, scheduler: model.scheduler,
            openSettings: { [weak self] in
                self?.popover.performClose(nil)
                self?.openSettings()
            })
        let host = NSHostingController(rootView: content)
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = false

        AppLog.shared.log(.info, "window", "menu bar status item created")
    }

    private var removed = false

    /// Checks whether the icon is visible: first after 1.5 s (the menu bar needs time to lay out), and
    /// if that says hidden, once more 3 s later before deciding. `completion` gets the final state.
    func checkAfterLayout(completion: @escaping @MainActor (MenuBarIconState) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.removed else { return }
                let first = self.evaluate(reason: "launch check 1")
                guard first.isHidden else { return completion(first) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, !self.removed else { return }
                        completion(self.evaluate(reason: "launch check 2"))
                    }
                }
            }
        }
    }

    /// Looks at the status item now and logs the raw values.
    @discardableResult
    func evaluate(reason: String) -> MenuBarIconState {
        let env = ProcessInfo.processInfo.environment
        if NSScreen.screens.isEmpty || env["GITHUB_ACTIONS"] != nil {
            AppLog.shared.log(.info, "window", "menu bar icon (\(reason)): unknown (no screen / headless)")
            return .unknown
        }
        let button = statusItem.button
        let window = button?.window
        let screen = window?.screen
        var gap: ClosedRange<CGFloat>?
        if let screen, #available(macOS 12.0, *),
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            // Assumed to be in global screen coordinates; if they look screen-local (origin 0 on a
            // screen that doesn't start at 0), shift them. Unverified on hardware: the raw values are logged.
            let offset = (left.minX == 0 && screen.frame.minX != 0) ? screen.frame.minX : 0
            let lo = left.maxX + offset, hi = right.minX + offset
            if lo < hi { gap = lo...hi }
        }
        let observation = MenuBarIconObservation(
            hasWindow: window != nil,
            itemVisible: statusItem.isVisible,
            occlusionVisible: window?.occlusionState.contains(.visible) ?? false,
            itemFrame: window?.frame,
            screenFrame: screen?.frame,
            notchGap: gap)
        let state = MenuBarIconVisibility.evaluate(observation)
        AppLog.shared.log(
            .info, "window",
            "menu bar icon (\(reason)): \(state) frame=\(String(describing: observation.itemFrame)) "
                + "screen=\(String(describing: observation.screenFrame)) "
                + "occlusionVisible=\(observation.occlusionVisible) itemVisible=\(observation.itemVisible) "
                + "notchGap=\(String(describing: gap))")
        return state
    }

    /// Removes the icon from the menu bar.
    func remove() {
        removed = true
        popover.performClose(nil)
        NSStatusBar.system.removeStatusItem(statusItem)
        AppLog.shared.log(.info, "window", "menu bar status item removed")
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        let rightClick = event.type == .rightMouseUp
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control))
        if rightClick {
            popover.performClose(nil)
            showMenu()
        } else {
            togglePopover(relativeTo: sender)
        }
    }

    private func togglePopover(relativeTo button: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        model.monitor.recheckBackupFolders()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func showMenu() {
        let menu = NSMenu()
        let settings = NSMenuItem(title: "Settings…", action: #selector(settingsChosen), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        let quit = NSMenuItem(
            title: "Quit iPhone Backup Helper", action: #selector(quitChosen), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
        // Attach only for this click, so left clicks keep reaching the button action.
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func settingsChosen() { openSettings() }

    /// Same path as Cmd-Q: the app delegate cancels a running backup and waits for the cleanup.
    @objc private func quitChosen() { NSApp.terminate(nil) }
}
