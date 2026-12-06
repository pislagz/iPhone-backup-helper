import Foundation

/// Mirrors `NSApplication.ActivationPolicy` without importing AppKit, so the decision is unit-testable.
public enum PresentationPolicy: Equatable, Sendable {
    /// No Dock icon, no Cmd-Tab entry (menu-bar only).
    case accessory
    /// Dock icon and Cmd-Tab entry.
    case regular
}

/// How the app presents itself (Settings → General → "App mode").
public enum AppMode: String, Codable, CaseIterable, Sendable {
    /// Menu-bar icon (left click: popover, right click: Settings/Quit). Dock icon only while Settings is open.
    case menuBar
    /// No menu-bar icon: Dock icon always, a main window with the device list, and Settings as its own window.
    case windows
}

/// Which of the app's windows to open.
public enum AppWindowKind: Equatable, Sendable {
    case main
    case settings
}

/// Pure decisions about how the app presents itself.
public enum AppPresentation {
    /// Whether the app has a menu-bar status item.
    public static func hasStatusItem(mode: AppMode) -> Bool { mode == .menuBar }

    /// Windows mode always shows the Dock icon. Menu-bar mode: regular (Dock icon) while one of our
    /// windows is visible or when the user wants the icon permanently; accessory otherwise.
    public static func policy(mode: AppMode, showDockIcon: Bool, hasVisibleAppWindow: Bool) -> PresentationPolicy {
        if mode == .windows { return .regular }
        return (showDockIcon || hasVisibleAppWindow) ? .regular : .accessory
    }

    /// The window opened by a manual launch (nil: none). A login-item start stays quiet in both modes.
    /// Menu-bar mode opens only Settings, never the main window.
    public static func windowAtLaunch(mode: AppMode, launchedAsLoginItem: Bool) -> AppWindowKind? {
        launchedAsLoginItem ? nil : windowOnReopen(mode: mode)
    }

    /// The window opened when the user opens the app again (double-click, Dock icon click).
    public static func windowOnReopen(mode: AppMode) -> AppWindowKind {
        mode == .menuBar ? .settings : .main
    }

    public static let mainWindowTitle = "iPhone Backup Helper"
    public static let settingsWindowTitle = "iPhone Backup Helper Settings"
}
