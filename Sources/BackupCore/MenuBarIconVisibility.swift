import CoreGraphics
import Foundation

/// Raw facts about the menu-bar status item, gathered by the app from AppKit. Kept free of AppKit so
/// the decision below can be unit-tested.
public struct MenuBarIconObservation: Equatable, Sendable {
    /// The status item's button is attached to a window.
    public var hasWindow: Bool
    /// `NSStatusItem.isVisible`.
    public var itemVisible: Bool
    /// The button window's `occlusionState` contains `.visible`.
    public var occlusionVisible: Bool
    /// The button window's frame in screen coordinates (nil without a window).
    public var itemFrame: CGRect?
    /// Frame of the screen the window is on (nil: the window is on no screen).
    public var screenFrame: CGRect?
    /// Horizontal extent (screen coordinates) of the notch, if the screen has one.
    public var notchGap: ClosedRange<CGFloat>?

    public init(
        hasWindow: Bool, itemVisible: Bool = true, occlusionVisible: Bool = true,
        itemFrame: CGRect? = nil, screenFrame: CGRect? = nil, notchGap: ClosedRange<CGFloat>? = nil
    ) {
        self.hasWindow = hasWindow
        self.itemVisible = itemVisible
        self.occlusionVisible = occlusionVisible
        self.itemFrame = itemFrame
        self.screenFrame = screenFrame
        self.notchGap = notchGap
    }
}

public enum MenuBarIconState: Equatable, Sendable {
    case visible
    /// With the reasons (for the log).
    case hidden([String])
    /// No screen / window-server information (headless): never treated as hidden.
    case unknown

    public var isHidden: Bool { if case .hidden = self { return true } else { return false } }
}

/// Heuristics: the icon counts as hidden if any of them fires. They can misfire (see docs/DECISIONS-FOR-PP.md).
public enum MenuBarIconVisibility {
    public static func evaluate(_ o: MenuBarIconObservation) -> MenuBarIconState {
        var reasons: [String] = []
        if !o.hasWindow { reasons.append("button has no window") }
        if !o.itemVisible { reasons.append("status item is not visible") }
        if o.hasWindow {
            if !o.occlusionVisible { reasons.append("window is not visible (occlusion)") }
            if let screen = o.screenFrame {
                if let frame = o.itemFrame {
                    // A little slack for rounding.
                    if !screen.insetBy(dx: -1, dy: -1).contains(frame) || frame.minX < screen.minX - 1 {
                        reasons.append("frame is outside the screen")
                    }
                    if let gap = o.notchGap, frame.maxX > gap.lowerBound, frame.minX < gap.upperBound {
                        reasons.append("frame overlaps the notch")
                    }
                }
            } else {
                reasons.append("window is on no screen")
            }
        }
        return reasons.isEmpty ? .visible : .hidden(reasons)
    }
}

/// Texts of the "icon is hidden" notice.
public enum HiddenIconNotice {
    public static let title = "iPhone Backup Helper is running, but its menu-bar icon is hidden"
    public static let text = "Your menu bar is full, so macOS hid the icon (on MacBooks with a notch, extra icons disappear behind it). Backups and schedules keep running. To use the app without the menu bar, switch to Windows mode: the app then shows a Dock icon and a regular window instead. You can change this any time in Settings › General › App mode. Alternatively, make room in the menu bar (⌘-drag icons to reorder or remove them)."
    public static let switchButton = "Switch to Windows mode"
    public static let keepButton = "Keep menu bar mode"
    public static let suppressionButton = "Don't show this again"
    public static let notificationBody = "iPhone Backup Helper is running, but its menu-bar icon is hidden by other icons. Open the app to switch to Windows mode."
    public static let settingsWarning = "The menu-bar icon is currently hidden by other icons. Switch to Windows mode or make room in the menu bar."
    public static let windowsModeFootnote = "No menu-bar icon; the app uses a Dock icon and a regular window. Useful if your menu bar is full."
}
