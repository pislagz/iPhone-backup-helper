import Foundation

/// Estimates the time left of a transfer from (time, fraction) samples. Pure: time is passed in.
///
/// - No estimate during the first `warmUp` seconds of transfer (default 30 s) and while nothing moved.
/// - The speed is measured over the last `window` seconds and smoothed (exponential average), so the
///   estimate does not jump around when the device sends in bursts.
public struct ProgressEstimator: Equatable, Sendable {
    public var warmUp: TimeInterval
    public var window: TimeInterval
    /// Weight of the newest speed measurement (0...1).
    public var smoothing: Double

    private var startedAt: Date?
    private var samples: [(time: Date, fraction: Double)] = []
    private var rate: Double? // fraction per second, smoothed
    private var lastSampleAt: Date?
    public private(set) var fraction: Double = 0

    public init(warmUp: TimeInterval = 30, window: TimeInterval = 60, smoothing: Double = 0.2) {
        self.warmUp = warmUp
        self.window = window
        self.smoothing = smoothing
    }

    public static func == (lhs: ProgressEstimator, rhs: ProgressEstimator) -> Bool {
        lhs.startedAt == rhs.startedAt && lhs.fraction == rhs.fraction && lhs.rate == rhs.rate
    }

    /// Feeds one progress report. Samples closer than a second to the previous one are ignored for the
    /// speed (progress still updates).
    public mutating func add(fraction new: Double, at now: Date) {
        let value = max(fraction, min(1, max(0, new))) // never goes backwards
        fraction = value
        if startedAt == nil { startedAt = now }
        if let last = lastSampleAt, now.timeIntervalSince(last) < 1 { return }
        lastSampleAt = now
        samples.append((now, value))
        samples.removeAll { now.timeIntervalSince($0.time) > window }
        guard let oldest = samples.first, now.timeIntervalSince(oldest.time) >= 5 else { return }
        let measured = (value - oldest.fraction) / now.timeIntervalSince(oldest.time)
        guard measured > 0 else { return }
        rate = rate.map { $0 + smoothing * (measured - $0) } ?? measured
    }

    /// Seconds left, nil while it is too early or unknown.
    public func remaining(at now: Date) -> TimeInterval? {
        guard let startedAt, now.timeIntervalSince(startedAt) >= warmUp, let rate, rate > 0, fraction < 1 else {
            return nil
        }
        return (1 - fraction) / rate
    }

    /// "less than a minute left", "about 6 min left", "about 1 h 35 min left" (rounded to whole minutes
    /// so the text does not flicker).
    public static func text(remaining seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if seconds < 60 || minutes < 1 { return "less than a minute left" }
        if minutes < 60 { return "about \(minutes) min left" }
        let rounded = minutes >= 120 ? (minutes + 2) / 5 * 5 : minutes // 5-minute steps for long ones
        return "about \(rounded / 60) h \(rounded % 60) min left"
    }
}

/// Texts for a running backup in the device row.
public enum ProgressText {
    /// "42% · about 6 min left" while transferring; before the estimate is ready just "42%".
    /// While waiting for the passcode: "Enter the passcode on your iPhone…". Otherwise the engine's message.
    public static func text(job: BackupJob, deviceKind: String = "iPhone") -> String {
        if job.phase == .waitingForPasscode { return "Enter the passcode on your \(deviceKind)…" }
        guard job.phase == .transferring, let fraction = job.fraction else { return job.message }
        var text = "\(Int((fraction * 100).rounded()))%"
        if let remaining = job.remaining { text += " · " + ProgressEstimator.text(remaining: remaining) }
        return text
    }
}
