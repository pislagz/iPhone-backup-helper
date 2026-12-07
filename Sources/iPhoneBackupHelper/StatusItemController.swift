import AppKit
import BackupCore
import Combine
import SwiftUI

/// The menu-bar icon (Menu bar mode). Left click: popover with the device list. Right click or
/// ctrl-click: small menu with Settings… and Quit (plus Cancel Pending Backup / Stop Backup when there is one). SwiftUI's MenuBarExtra can't tell the clicks apart.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let model: AppModel
    private let openSettings: () -> Void

    // Icon state (rendered by StatusIconRenderer from the snapshot of BackupCore).
    private var snapshot = MenuBarSnapshot.empty
    private var animationFrame = 0
    private var animationTimer: Timer?
    private var appearanceObservation: NSKeyValueObservation?
    private var cancellables: Set<AnyCancellable> = []

    // One-line popover under the icon.
    private let reminderPanel = ReminderPanel()
    private var planner = ReminderPlanner(ledger: DailyReminderLedger())
    private var hideTimer: Timer?
    private var screenLocked = false
    private var systemObservers: [(NotificationCenter, NSObjectProtocol)] = []

    init(model: AppModel, openSettings: @escaping () -> Void) {
        self.model = model
        self.openSettings = openSettings
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = statusItem.button {
            button.setAccessibilityLabel("iPhone Backup Helper")
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        let content = MenuContentView(
            monitor: model.monitor, backups: model.backups, scheduler: model.scheduler,
            statusCenter: model.statusCenter,
            openSettings: { [weak self] in
                self?.popover.performClose(nil)
                self?.openSettings()
            })
        let host = NSHostingController(rootView: content)
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self

        reminderPanel.onClick = { [weak self] in self?.reminderClicked() }
        // The icon must be correct on light and dark menu bars: redraw when the button's appearance changes.
        appearanceObservation = statusItem.button?.observe(\.effectiveAppearance, options: []) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.renderIcon() }
        }
        model.statusCenter.$snapshot.sink { [weak self] snapshot in
            Task { @MainActor [weak self] in self?.apply(snapshot) }
        }.store(in: &cancellables)
        // Re-check the reminder rules with the clock (Trust repeats) and when the setting changes.
        model.scheduler.$evaluations.sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshReminder() }
        }.store(in: &cancellables)
        model.settings.$general.sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshReminder() }
        }.store(in: &cancellables)
        observeScreenLock()
        model.statusCenter.recompute()
        apply(model.statusCenter.snapshot)

        AppLog.shared.log(.info, "window", "menu bar status item created")
    }

    // MARK: Icon, tooltip

    private func apply(_ new: MenuBarSnapshot) {
        let iconChanged = new.icon != snapshot.icon
        snapshot = new
        if iconChanged { animationFrame = 0 }
        statusItem.button?.toolTip = new.tooltip.isEmpty ? "iPhone Backup Helper" : new.tooltip.joined(separator: "\n")
        renderIcon()
        updateAnimationTimer()
        refreshReminder()
    }

    private func renderIcon() {
        guard let button = statusItem.button else { return }
        let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        button.image = StatusIconRenderer.image(kind: snapshot.icon, dark: dark, frame: animationFrame)
    }

    /// Runs only while a backup is running, at a few ticks per second at most.
    private func updateAnimationTimer() {
        if snapshot.icon == .backingUp {
            guard animationTimer == nil else { return }
            let timer = Timer(timeInterval: StatusIconStyle.tickInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.animationFrame = (self.animationFrame + 1) % StatusIconStyle.frames
                    self.renderIcon()
                }
            }
            timer.tolerance = StatusIconStyle.tickInterval / 4
            RunLoop.main.add(timer, forMode: .common)
            animationTimer = timer
        } else {
            animationTimer?.invalidate()
            animationTimer = nil
        }
    }

    // MARK: One-line popover

    private func observeScreenLock() {
        let distributed = DistributedNotificationCenter.default()
        let workspace = NSWorkspace.shared.notificationCenter
        let table: [(NotificationCenter, Notification.Name, Bool)] = [
            (distributed, .init("com.apple.screenIsLocked"), true),
            (distributed, .init("com.apple.screenIsUnlocked"), false),
            (distributed, .init("com.apple.screensaver.didstart"), true),
            (distributed, .init("com.apple.screensaver.didstop"), false),
            (workspace, NSWorkspace.screensDidSleepNotification, true),
            (workspace, NSWorkspace.screensDidWakeNotification, false),
        ]
        for (center, name, locked) in table {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.screenLocked = locked
                    self?.refreshReminder()
                }
            }
            systemObservers.append((center, token))
        }
    }

    /// Shows, replaces or hides the one-line popover according to `ReminderPlanner`. Suppression (setting
    /// off, device panel open, Mac locked, icon hidden) only affects this popover, never the backups.
    private func refreshReminder() {
        guard !removed else { return }
        let suppressed = !model.settings.general.showPasscodeReminder || popover.isShown || screenLocked
            || MenuBarIconStatus.shared.hidden || statusItem.button?.window == nil
        let action = planner.update(now: Date(), reminders: snapshot.reminders, suppressed: suppressed)
        switch action {
        case .show(let text, let udid)?:
            if let window = statusItem.button?.window {
                reminderPanel.show(text: text, below: window.frame, on: window.screen)
                AppLog.shared.log(.info, "reminder", "shown for \(udid.prefix(8))")
            }
        case .hide?:
            reminderPanel.hide()
        case nil:
            break
        }
        hideTimer?.invalidate()
        hideTimer = nil
        if let deadline = planner.hideDeadline {
            let timer = Timer(timeInterval: max(0.1, deadline.timeIntervalSinceNow), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshReminder() }
            }
            RunLoop.main.add(timer, forMode: .common)
            hideTimer = timer
        }
    }

    private func reminderClicked() {
        planner.dismiss()
        reminderPanel.hide()
        if let button = statusItem.button, !popover.isShown { togglePopover(relativeTo: button) }
    }

    func popoverDidClose(_ notification: Notification) { refreshReminder() }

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
        animationTimer?.invalidate()
        hideTimer?.invalidate()
        reminderPanel.hide()
        cancellables.removeAll()
        systemObservers.forEach { $0.0.removeObserver($0.1) }
        systemObservers.removeAll()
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
        if let window = popover.contentViewController?.view.window {
            window.makeKey()
            // No focus ring on the first button (Settings…) until the user presses Tab.
            window.makeFirstResponder(nil)
            DispatchQueue.main.async { window.makeFirstResponder(nil) }
        }
        refreshReminder() // hides the one-line popover while the panel is open
    }

    private func showMenu() {
        let menu = NSMenu()
        let backupItems = BackupMenuItems.shared.items(model: model)
        backupItems.forEach { menu.addItem($0) }
        if !backupItems.isEmpty { menu.addItem(.separator()) }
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
