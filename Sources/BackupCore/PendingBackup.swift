import Foundation

/// Why a pending manual backup attempt did not work (shown after the pending period ran out).
public enum PendingFailure: Equatable, Sendable {
    case notConnected
    case notTrusted
    case passcodeNotEntered
    case locked(String)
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
        case .deviceLocked(let detail): self = .locked(detail)
        case .diskFull: self = .diskFull
        case .disconnected: self = .disconnected
        case .failed(let reason): self = .other(reason)
        }
    }

    /// "Didn't back up: iPhone wasn't connected"
    public func message(kind: String) -> String { "Didn't back up: " + reason(kind: kind) }

    /// "iPhone wasn't connected". Always a few plain words: an engine error with codes in it is only
    /// "backup failed" here (see `detail`).
    public func reason(kind: String) -> String {
        switch self {
        case .notConnected: return "\(kind) wasn't connected"
        case .notTrusted: return "Trust wasn't tapped"
        case .passcodeNotEntered: return "passcode not entered"
        case .locked: return "\(kind) was locked"
        case .deviceBusy: return "\(kind) was busy syncing"
        case .disconnected: return "\(kind) was disconnected"
        case .diskFull: return "the Mac's disk is full"
        case .other: return "backup failed"
        }
    }

    /// The engine's own error text, for the tooltip and the log; nil when `reason` says it all.
    public var detail: String? {
        switch self {
        case .locked(let text), .other(let text): return text.isEmpty ? nil : text
        default: return nil
        }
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
    /// Finder is syncing or restoring the device: we wait without touching it.
    case waitingForFinder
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
    /// Finder was using the device while this was pending: running out of time is then not our "miss".
    public internal(set) var sawFinder = false

    public var deadline: Date { startedAt.addingTimeInterval(Self.duration) }

    public func remaining(now: Date) -> TimeInterval { max(0, deadline.timeIntervalSince(now)) }

    public func phase(
        now: Date, reachable: Bool, needsTrust: Bool, jobRunning: Bool, passcodeWaiting: Bool, finderInUse: Bool = false
    ) -> PendingPhase {
        if passcodeWaiting { return .waitingForPasscode }
        if jobRunning || attemptInFlight { return .backingUp }
        if !reachable { return .waitingForDevice }
        if finderInUse { return .waitingForFinder }
        if needsTrust { return .waitingForTrust }
        if let retryAt, retryAt > now { return .retrying(retryAt.timeIntervalSince(now)) }
        return .waitingForDevice
    }
}

/// A grey "Missed …" line about a pending backup that gave up, kept until the next successful backup or
/// Back up now click, or until its reason is gone (see `isObsolete`).
public struct PendingMessage: Equatable, Sendable {
    public var failure: PendingFailure
    /// "iPhone" or "iPad".
    public var kind: String
    /// When the pending backup gave up.
    public var at: Date
    /// The device was seen locked since (so "unlocked again" can be recognised later).
    public internal(set) var sawLocked = false

    public init(failure: PendingFailure, kind: String, at: Date, sawLocked: Bool = false) {
        self.failure = failure
        self.kind = kind
        self.at = at
        self.sawLocked = sawLocked
    }

    /// "Didn't back up: iPhone wasn't connected" (log text, with the engine's error if there is one).
    public var text: String { failure.message(kind: kind) + (failure.detail.map { " (\($0))" } ?? "") }

    /// "Missed at 23:00: iPhone wasn't connected" / "Missed yesterday at 23:00: …" / "Missed on 7 Dec at 23:00: …"
    public func line(now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let when = LastBackupText.when(at, now: now, calendar: calendar, locale: locale)
        let phrase: String
        if when.hasPrefix("Today at ") { phrase = "at " + when.dropFirst("Today at ".count) }
        else if when.hasPrefix("Yesterday at ") { phrase = "yesterday at " + when.dropFirst("Yesterday at ".count) }
        else { phrase = "on " + when }
        return "Missed \(phrase): " + failure.reason(kind: kind)
    }

    /// Whether the line should go (for good): a backup was made on the day of the failed attempt or
    /// later, a backup is running, or the reason no longer applies to the device. Called on every
    /// scheduler pass, and the line is removed then, so it can't come back for the same failure.
    public func isObsolete(
        lastBackup: Date?, reachable: Bool, issue: DeviceIssue?, backingUp: Bool, calendar: Calendar = .current
    ) -> Bool {
        if let lastBackup, lastBackup >= at || calendar.isDate(lastBackup, inSameDayAs: at) { return true }
        if backingUp { return true }
        switch failure {
        case .notConnected, .disconnected:
            return reachable
        case .notTrusted:
            return reachable && issue != .needsTrust
        case .passcodeNotEntered, .locked, .deviceBusy, .other:
            return reachable && issue == nil && sawLocked
        case .diskFull:
            return false
        }
    }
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

    /// Notes that Finder is using the device (the pending backup then ends silently if time runs out).
    public mutating func observeFinder(udid: String) {
        entries[udid]?.sawFinder = true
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
            // No "Missed …" line when Finder was busy with the device: that is not a miss of ours.
            if !entry.sawFinder { messages[udid] = PendingMessage(failure: failure, kind: entry.kind, at: now) }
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

    /// Notes that the device is locked now (for the "unlocked again" rule of a message).
    public mutating func observeMessage(udid: String, locked: Bool) {
        if locked { messages[udid]?.sawLocked = true }
    }

    public mutating func dismissMessage(udid: String) {
        messages[udid] = nil
    }

    public mutating func forget(udid: String) {
        entries[udid] = nil
        messages[udid] = nil
    }
}

/// Text of the pending row line and its tooltip.
public enum PendingBackupText {
    /// "14:55": the time left, rounded up to whole seconds.
    public static func countdown(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// "Waiting for iPhone…"; nil for `.backingUp` (the row shows the progress line instead).
    public static func status(phase: PendingPhase, kind: String) -> String? {
        switch phase {
        case .backingUp: return nil
        case .waitingForDevice: return "Waiting for \(kind)…"
        case .waitingForTrust: return "Tap Trust on \(kind)"
        case .waitingForPasscode: return "Enter passcode on \(kind)…"
        case .retrying: return "Retrying…"
        case .waitingForFinder: return "Finder is using this \(kind)"
        }
    }

    /// Whether the user has to do something (the status is shown in orange).
    public static func needsUser(_ phase: PendingPhase) -> Bool {
        phase == .waitingForPasscode || phase == .waitingForTrust
    }

    public static func tooltip(kind: String, deadline: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: deadline)
        let time = String(format: "%02ld:%02ld", c.hour ?? 0, c.minute ?? 0)
        return "Will back up as soon as this \(kind) connects (until \(time))."
    }
}
