import Foundation

/// Why a pending manual backup attempt did not work (shown after the pending period ran out).
public enum PendingFailure: Equatable, Sendable {
    case notConnected
    case notTrusted
    case passcodeNotEntered
    case deviceBusy
    case disconnected
    case diskFull
    case other(String)

    /// Maps the result of a failed attempt; nil for results that are not failures.
    init?(_ kind: BackupResult.Kind) {
        switch kind {
        case .success, .cancelled, .interrupted: return nil
        case .deviceBusy: self = .deviceBusy
        case .passcodeTimeout: self = .passcodeNotEntered
        case .diskFull: self = .diskFull
        case .disconnected: self = .disconnected
        case .failed(let reason): self = .other(reason)
        }
    }

    /// "Didn't back up: iPhone wasn't connected"
    public func message(kind: String) -> String {
        let reason: String
        switch self {
        case .notConnected: reason = "\(kind) wasn't connected"
        case .notTrusted: reason = "Trust wasn't tapped on the \(kind)"
        case .passcodeNotEntered: reason = "passcode not entered"
        case .deviceBusy: reason = "\(kind) was busy syncing with another app"
        case .disconnected: reason = "\(kind) was disconnected"
        case .diskFull: reason = "the Mac's disk is full"
        case .other(let text):
            var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            while trimmed.hasSuffix(".") { trimmed.removeLast() }
            reason = trimmed.isEmpty ? "backup failed" : trimmed.prefix(1).lowercased() + trimmed.dropFirst()
        }
        return "Didn't back up: " + reason
    }
}

/// What a pending backup is doing right now (drives the row's status line).
public enum PendingPhase: Equatable, Sendable {
    /// An attempt is running (the row shows the normal progress line).
    case backingUp
    case waitingForPasscode
    case waitingForTrust
    /// The last attempt failed; the next one starts in this many seconds (and the device is there).
    case retrying(TimeInterval)
    case waitingForDevice
}

/// A manual "Back up now" that could not run (yet): for `PendingBackup.duration` it starts the backup as
/// soon as the device is reachable and retries every `retryInterval` after a failed attempt.
public struct PendingBackup: Equatable, Sendable {
    public static let duration: TimeInterval = 15 * 60
    public static let retryInterval: TimeInterval = 60

    public var udid: String
    /// "iPhone" or "iPad".
    public var kind: String
    public var startedAt: Date
    public internal(set) var attemptInFlight = false
    public internal(set) var retryAt: Date?
    public internal(set) var lastFailure: PendingFailure?
    public internal(set) var sawNeedsTrust = false

    public var deadline: Date { startedAt.addingTimeInterval(Self.duration) }

    public func remaining(now: Date) -> TimeInterval { max(0, deadline.timeIntervalSince(now)) }

    public func phase(now: Date, reachable: Bool, needsTrust: Bool, jobRunning: Bool, passcodeWaiting: Bool) -> PendingPhase {
        if passcodeWaiting { return .waitingForPasscode }
        if jobRunning || attemptInFlight { return .backingUp }
        if !reachable { return .waitingForDevice }
        if needsTrust { return .waitingForTrust }
        if let retryAt, retryAt > now { return .retrying(retryAt.timeIntervalSince(now)) }
        return .waitingForDevice
    }
}

/// A grey "Didn't back up: …" line, kept until the next successful backup or Back up now click.
public struct PendingMessage: Equatable, Sendable {
    public var text: String
    public var at: Date
}

/// The pending-backup state machine for all devices. Pure and UI-free: every method takes `now`, so tests
/// drive it with a fake clock. `BackupScheduler` feeds it with what it observes and acts on its answers.
public struct PendingBackupTracker: Equatable, Sendable {
    public private(set) var entries: [String: PendingBackup] = [:]
    public private(set) var messages: [String: PendingMessage] = [:]

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    /// A click on Back up now: starts (or restarts) the 15 minutes and clears the old message.
    public mutating func begin(udid: String, kind: String, now: Date) {
        entries[udid] = PendingBackup(udid: udid, kind: kind, startedAt: now)
        messages[udid] = nil
    }

    /// The user cancelled (or stopped the backup): back to idle, no message.
    public mutating func cancel(udid: String) {
        entries[udid] = nil
    }

    /// A backup succeeded (by either path).
    public mutating func succeeded(udid: String) {
        entries[udid] = nil
        messages[udid] = nil
    }

    public mutating func attemptStarted(udid: String) {
        entries[udid]?.attemptInFlight = true
    }

    public mutating func attemptFailed(udid: String, failure: PendingFailure, now: Date) {
        guard entries[udid] != nil else { return }
        entries[udid]?.attemptInFlight = false
        entries[udid]?.lastFailure = failure
        entries[udid]?.retryAt = now.addingTimeInterval(PendingBackup.retryInterval)
    }

    /// An attempt ended without a verdict (Mac went to sleep, app quitting): try again right away.
    public mutating func attemptInterrupted(udid: String) {
        entries[udid]?.attemptInFlight = false
        entries[udid]?.retryAt = nil
    }

    /// Notes that the device is connected but waiting for Trust (reported if the time runs out).
    public mutating func observe(udid: String, needsTrust: Bool) {
        if needsTrust { entries[udid]?.sawNeedsTrust = true }
    }

    /// Whether an attempt should be started now: the device is reachable, nothing is in flight, the
    /// 1-minute retry pause is over and the 15 minutes are not up.
    public func shouldAttempt(udid: String, now: Date, reachable: Bool) -> Bool {
        guard let entry = entries[udid], reachable, !entry.attemptInFlight, now < entry.deadline else { return false }
        if let retryAt = entry.retryAt, now < retryAt { return false }
        return true
    }

    /// Ends the entries whose time is up (an attempt still running is left to finish). Returns their UDIDs.
    @discardableResult
    public mutating func expire(now: Date) -> [String] {
        var expired: [String] = []
        for (udid, entry) in entries.sorted(by: { $0.key < $1.key }) where !entry.attemptInFlight && now >= entry.deadline {
            let failure = entry.lastFailure ?? (entry.sawNeedsTrust ? .notTrusted : .notConnected)
            messages[udid] = PendingMessage(text: failure.message(kind: entry.kind), at: now)
            entries[udid] = nil
            expired.append(udid)
        }
        return expired
    }

    /// Drops messages that a later successful backup made obsolete.
    public mutating func clearMessages(successSince lastSuccess: (String) -> Date?) {
        for (udid, message) in messages {
            if let success = lastSuccess(udid), success >= message.at { messages[udid] = nil }
        }
    }

    public mutating func forget(udid: String) {
        entries[udid] = nil
        messages[udid] = nil
    }
}

/// Text of the pending row line and its tooltip.
public enum PendingBackupText {
    /// "14 min left", rounded up; "<1 min left" for the last minute.
    public static func minutesLeft(_ remaining: TimeInterval) -> String {
        if remaining < 60 { return "<1 min left" }
        return "\(Int((remaining / 60).rounded(.up))) min left"
    }

    /// "0:45"
    public static func countdown(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// nil for `.backingUp` (the row shows the progress line instead).
    public static func line(phase: PendingPhase, kind: String, remaining: TimeInterval) -> String? {
        let what: String
        switch phase {
        case .backingUp: return nil
        case .waitingForDevice: what = "waiting for \(kind)"
        case .waitingForTrust: what = "tap Trust on \(kind)"
        case .waitingForPasscode: what = "enter passcode on \(kind)"
        case .retrying(let seconds): what = "retrying in \(countdown(seconds))"
        }
        return "Backup pending: \(what) · \(minutesLeft(remaining))"
    }

    public static func tooltip(kind: String, deadline: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: deadline)
        let time = String(format: "%02ld:%02ld", c.hour ?? 0, c.minute ?? 0)
        return "Will back up as soon as this \(kind) connects (until \(time))."
    }
}
