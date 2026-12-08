import Foundation

/// The spinner of the "backing up" badge is a pure function of the wall clock, so the menu-bar icon (a Core
/// Animation layer started at the current phase) and every device row (a SwiftUI timeline) always show the
/// same angle at the same time.
public enum SpinnerClock {
    /// Seconds per full turn.
    public static let period: TimeInterval = 1

    /// Position within the turn, 0 ..< 1 (also for dates before the reference date).
    public static func phase(at date: Date) -> Double {
        let t = date.timeIntervalSinceReferenceDate / period
        return t - t.rounded(.down)
    }

    /// Clockwise rotation in degrees, 0 ..< 360.
    public static func angle(at date: Date) -> Double { phase(at: date) * 360 }
}
