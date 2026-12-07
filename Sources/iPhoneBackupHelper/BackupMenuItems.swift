import AppKit
import BackupCore

/// "Cancel Pending Backup" and "Stop Backup" menu items, shared by the menu-bar icon's right-click menu,
/// the main menu's Backup menu and the Dock menu (the row has no buttons for these).
@MainActor
final class BackupMenuItems: NSObject, NSMenuDelegate {
    static let shared = BackupMenuItems()

    /// One item per pending device (cancel) and per running backup (stop); empty when there are none.
    /// With several devices the name is added: "Cancel Pending Backup – Anna's iPhone".
    func items(model: AppModel) -> [NSMenuItem] {
        // A device whose attempt is running is stopped, not "pending": one item per device.
        let running = model.backups.jobs.keys.sorted()
        let pending = model.scheduler.pending.keys.filter { !running.contains($0) }.sorted()
        func name(_ udid: String) -> String {
            model.monitor.devices.first { $0.udid == udid }?.name ?? model.backups.jobs[udid]?.deviceName ?? "device"
        }
        var result: [NSMenuItem] = []
        for udid in pending {
            let title = "Cancel Pending Backup" + (pending.count > 1 ? " – " + name(udid) : "")
            result.append(item(title, #selector(cancelPending(_:)), udid))
        }
        for udid in running {
            let title = "Stop Backup" + (running.count > 1 ? " – " + name(udid) : "")
            result.append(item(title, #selector(stopBackup(_:)), udid))
        }
        return result
    }

    private func item(_ title: String, _ action: Selector, _ udid: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = udid
        return item
    }

    @objc private func cancelPending(_ sender: NSMenuItem) {
        guard let udid = sender.representedObject as? String else { return }
        AppDelegate.model?.scheduler.cancelPending(udid: udid)
    }

    @objc private func stopBackup(_ sender: NSMenuItem) {
        guard let udid = sender.representedObject as? String else { return }
        AppDelegate.model?.scheduler.stopBackup(udid: udid)
    }

    /// The main menu's "Backup" menu is rebuilt each time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let entries = AppDelegate.model.map { items(model: $0) } ?? []
        if entries.isEmpty {
            let none = NSMenuItem(title: "No pending or running backups", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        } else {
            entries.forEach { menu.addItem($0) }
        }
    }
}
