import Foundation

/// Mirrors `NSApplication.ActivationPolicy` without importing AppKit, so the decision is unit-testable.
public enum PresentationPolicy: Equatable, Sendable {
    /// No Dock icon, no Cmd-Tab entry (menu-bar only).
    case accessory
    /// Dock icon and Cmd-Tab entry.
    case regular
}

/// Pure decisions about how the app presents itself.
public enum AppPresentation {
    /// Regular (Dock icon) while one of our windows is visible or when the user wants the icon
    /// permanently; accessory otherwise.
    public static func policy(showDockIcon: Bool, hasVisibleAppWindow: Bool) -> PresentationPolicy {
        (showDockIcon || hasVisibleAppWindow) ? .regular : .accessory
    }

    /// The main window opens on a manual launch, but not when the login item started the app
    /// (that should stay quiet in the menu bar). When unsure, the caller passes `false` → window shown.
    public static func shouldOpenWindowAtLaunch(launchedAsLoginItem: Bool) -> Bool {
        !launchedAsLoginItem
    }

    /// Whether a window belongs to the app's own windows (main or settings), by title or SwiftUI
    /// identifier. Menu-bar popover panels and system windows must not count.
    public static func isAppWindow(identifier: String?, title: String) -> Bool {
        if title == mainWindowTitle || title == settingsWindowTitle { return true }
        guard let identifier else { return false }
        return identifier.hasPrefix("main-") || identifier == "main"
            || identifier.hasPrefix("settings-") || identifier == "settings"
    }

    public static let mainWindowTitle = "iPhone Backup Helper"
    public static let settingsWindowTitle = "iPhone Backup Helper Settings"
}
