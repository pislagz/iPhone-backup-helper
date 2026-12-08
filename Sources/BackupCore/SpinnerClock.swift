import Foundation

/// The spinner of the "backing up" badge is a pure function of the wall clock, so the menu-bar icon and
/// every device row (popover, device window, Settings card) always show the same frame at the same time.
public enum SpinnerClock {
    /// Seconds between two frames (timers only run while a backup is running).
    public static let tickInterval: TimeInterval = 0.25
    /// Number of distinct frames of one turn.
    public static let frames = 8

    public static func frame(at date: Date) -> Int {
        let tick = Int((date.timeIntervalSinceReferenceDate / tickInterval).rounded(.down))
        return ((tick % frames) + frames) % frames
    }

    /// The first tick boundary strictly after `date` (for timers that must fire on the boundaries).
    public static func nextTick(after date: Date) -> Date {
        let tick = (date.timeIntervalSinceReferenceDate / tickInterval).rounded(.down) + 1
        return Date(timeIntervalSinceReferenceDate: tick * tickInterval)
    }
}
