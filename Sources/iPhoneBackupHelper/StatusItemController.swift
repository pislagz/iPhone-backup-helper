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

        // The button gets its window a moment after creation; if it never does, the icon isn't shown.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                let shown = self?.statusItem.button?.window != nil
                AppLog.shared.log(.info, "window", "menu bar status item created (button has window: \(shown))")
            }
        }
    }

    /// Removes the icon from the menu bar.
    func remove() {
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
