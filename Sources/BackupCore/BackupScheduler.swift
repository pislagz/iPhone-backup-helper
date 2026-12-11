import Combine
import Foundation

/// Starts automatic backups. Every minute, and whenever something changes (device attached, battery
/// changed, wake from sleep ...), it asks the `RuleEngine` about each device and starts a backup through
/// the `BackupController` when the answer is `.run`. The controller runs one backup at a time and queues
/// the rest; whatever it refuses (or holds back) is shown in the menu as a waiting reason.
@MainActor
public final class BackupScheduler: ObservableObject {
    /// Latest decision per device (shown in the menu).
    @Published public private(set) var decisions: [String: RuleDecision] = [:]
    /// Devices that are behind their schedule (see `OverdueCalculator`); absent = on track.
    @Published public private(set) var overdue: [String: OverdueStatus] = [:]
    /// Per device with automatic backups: part of today's set, and done (drives the ✓ / ✓✓ icon).
    @Published public private(set) var dayStatus: [String: DayStatus] = [:]
    /// Devices whose due backup is held back by the battery limit or too little disk space.
    @Published public private(set) var blocks: [String: RuleEngine.BlockReason] = [:]
    /// Counts passes of `evaluate()`; lets the status text refresh with the clock.
    @Published public private(set) var evaluations = 0
    /// Manual backups waiting for their device (see `PendingBackupTracker`), per device.
    @Published public private(set) var pending: [String: PendingBackup] = [:]
    /// "Didn't back up: …" after a pending backup ran out; cleared by the next success or click.
    @Published public private(set) var didntBackUp: [String: PendingMessage] = [:]

    private let controller: BackupController
    private let devices: () -> [DeviceState]
    private let settings: (String) -> DeviceSettings
    private let lastBackup: (String) -> Date?
    private let macState: () -> MacState
    private let clock: () -> Date
    private let calendar: () -> Calendar
    private let awakeKeeper: WindowAwakeKeeper?
    private let pendingAwakeKeeper: WindowAwakeKeeper?
    private let keepAwakeEnabled: () -> Bool
    private let tickInterval: TimeInterval
    private var loop: Task<Void, Never>?
    private var holdUntil: Date?
    private var tracker = PendingBackupTracker()

    private static let log = AppLog.shared.logger(category: "scheduler")

    public init(
        controller: BackupController,
        devices: @escaping () -> [DeviceState],
        settings: @escaping (String) -> DeviceSettings,
        lastBackup: @escaping (String) -> Date?,
        macState: @escaping () -> MacState = { MacState.current() },
        clock: @escaping () -> Date = { Date() },
        calendar: @escaping () -> Calendar = { Calendar.current },
        awakeKeeper: WindowAwakeKeeper? = nil,
        pendingAwakeKeeper: WindowAwakeKeeper? = nil,
        keepAwakeEnabled: @escaping () -> Bool = { true },
        tickInterval: TimeInterval = 30
    ) {
        self.awakeKeeper = awakeKeeper
        self.pendingAwakeKeeper = pendingAwakeKeeper
        self.keepAwakeEnabled = keepAwakeEnabled
        self.controller = controller
        self.devices = devices
        self.settings = settings
        self.lastBackup = lastBackup
        self.macState = macState
        self.clock = clock
        self.calendar = calendar
        self.tickInterval = tickInterval
    }

    public func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.evaluate()
                // A pending manual backup retries every minute: look more often than the normal tick.
                let interval = self.pending.isEmpty ? self.tickInterval : min(self.tickInterval, 5)
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
        awakeKeeper?.update(shouldHold: false)
        pendingAwakeKeeper?.update(shouldHold: false)
    }

    public func isOverdue(_ udid: String) -> Bool { overdue[udid] != nil }

    /// Text for the menu: "Next: today 20:00–23:00", "Waiting: battery 14% < 20%". nil when automatic
    /// backups are off or nothing is worth showing.
    public func statusText(for udid: String) -> String? {
        guard settings(udid).enabled else { return nil }
        guard let decision = decisions[udid] else { return nil }
        switch decision {
        case .run: return "Starting…"
        case .wait(let reason), .skip(let reason): return reason
        }
    }

    /// Doesn't start any backup for `seconds` (a safety limit; `releaseStarts()` ends it earlier). Used
    /// after wake from sleep, until the device list has been refreshed: right after wake it still shows
    /// pre-sleep devices as reachable. Decisions and the menu text keep updating meanwhile.
    public func holdStarts(for seconds: TimeInterval) {
        holdUntil = clock().addingTimeInterval(seconds)
        evaluate()
    }

    public func releaseStarts() {
        holdUntil = nil
        evaluate()
    }

    public var startsAreHeld: Bool {
        guard let holdUntil else { return false }
        return clock() < holdUntil
    }

    // MARK: - Pending manual backup

    /// "Back up now". Starts the backup when the device is reachable; otherwise (or when the attempt
    /// fails) the click becomes a pending backup that lasts 15 minutes (see `PendingBackupTracker`).
    public func backUpNow(udid: String) {
        guard !controller.isRunning(udid), !controller.isQueued(udid) else { return }
        let device = devices().first { $0.udid == udid }
        tracker.begin(udid: udid, kind: (device?.isTablet ?? false) ? "iPad" : "iPhone", now: clock())
        Self.log(.info, "manual backup requested for \(udid.prefix(8)); pending for 15 min")
        evaluate()
    }

    /// Ends a pending backup without a message; an attempt of it that is running (waiting for the
    /// passcode) is cancelled too.
    public func cancelPending(udid: String) {
        let attempting = tracker.entries[udid] != nil && (controller.isRunning(udid) || controller.isQueued(udid))
        tracker.cancel(udid: udid)
        if attempting { controller.cancel(udid: udid) }
        evaluate()
    }

    /// Stops a running (or queued) backup; a pending backup behind it ends too.
    public func stopBackup(udid: String) {
        tracker.cancel(udid: udid)
        controller.cancel(udid: udid)
        evaluate()
    }

    public func forgetPending(udid: String) {
        tracker.forget(udid: udid)
        evaluate()
    }

    /// Starts attempts, follows their outcome and ends pending backups (success, time out). Runs first
    /// in every `evaluate()`; a device with a pending backup gets no scheduled start in the same pass
    /// (so only one backup runs), see the check after the rule decision.
    private func reconcilePending(devices: [DeviceState], now: Date) {
        for udid in tracker.entries.keys.sorted() {
            guard let entry = tracker.entries[udid] else { continue }
            let device = devices.first { $0.udid == udid }
            if device?.finderInUse == true { tracker.observeFinder(udid: udid) }
            // A success after the click ends it, whichever path made the backup.
            if let ours = controller.lastSuccess(for: udid), ours >= entry.startedAt {
                tracker.succeeded(udid: udid)
                continue
            }
            if controller.isRunning(udid) || controller.isQueued(udid) {
                tracker.attemptStarted(udid: udid) // also adopts a backup the scheduler started
                continue
            }
            if entry.attemptInFlight {
                let ended = controller.results[udid]?.kind
                switch ended {
                case .success?: tracker.succeeded(udid: udid)
                case .cancelled?: tracker.cancel(udid: udid) // the user stopped it
                case let ended?:
                    if let failure = PendingFailure(ended) {
                        tracker.attemptFailed(udid: udid, failure: failure, now: now)
                        Self.log(.info, "pending backup of \(udid.prefix(8)): attempt failed, retry in 1 min")
                    } else {
                        tracker.attemptInterrupted(udid: udid)
                    }
                case nil: tracker.attemptInterrupted(udid: udid)
                }
                continue // the next attempt waits for the next pass (a failure has its pause anyway)
            }
            if let device { tracker.observe(udid: udid, needsTrust: device.isReachable && device.issue == .needsTrust) }
            if tracker.shouldAttempt(udid: udid, now: now, reachable: (device?.isReachable ?? false) && device?.isHeldOff != true),
               let device, controller.refusal(for: device) == nil, controller.start(device, automatic: false) {
                tracker.attemptStarted(udid: udid)
                Self.log(.info, "pending backup of \(udid.prefix(8)): attempt started")
            }
        }
        let expired = tracker.expire(now: now)
        for udid in expired { Self.log(.info, "pending backup of \(udid.prefix(8)) timed out: \(tracker.messages[udid]?.text ?? "")") }
        tracker.clearMessages { [controller] in controller.lastSuccess(for: $0) }
        // A "Missed …" line goes for good once a later backup or the end of its reason makes it moot.
        let calendar = self.calendar()
        for udid in tracker.messages.keys.sorted() {
            guard let message = tracker.messages[udid] else { continue }
            let device = devices.first { $0.udid == udid }
            tracker.observeMessage(udid: udid, locked: device?.issue == .locked)
            var last = lastBackup(udid)
            if let ours = controller.lastSuccess(for: udid) { last = max(last ?? .distantPast, ours) }
            let message2 = tracker.messages[udid] ?? message
            if message2.isObsolete(
                lastBackup: last, reachable: device?.isReachable ?? false, issue: device?.issue,
                backingUp: controller.isRunning(udid) || controller.isQueued(udid), calendar: calendar) {
                tracker.dismissMessage(udid: udid)
            }
        }
    }

    /// One pass over all devices. Safe to call as often as you like.
    public func evaluate() {
        let now = clock()
        let calendar = self.calendar()
        let mac = macState()
        let held = startsAreHeld
        var updated: [String: RuleDecision] = [:]
        var updatedOverdue: [String: OverdueStatus] = [:]
        var updatedDay: [String: DayStatus] = [:]
        var updatedBlocks: [String: RuleEngine.BlockReason] = [:]
        var windowOpen = false

        let deviceList = devices()
        reconcilePending(devices: deviceList, now: now)

        for device in deviceList {
            let udid = device.udid
            let deviceSettings = settings(udid)

            if controller.isQueued(udid) {
                updated[udid] = .skip(Self.queuedText(controller.queuePosition(udid)))
                continue
            }

            // Our own persisted result is merged in: Status.plist may not be readable (no Full Disk
            // Access) or not refreshed yet, and we must not start the same backup again right after it
            // succeeded (also not after an app restart), nor retry a failed attempt too early.
            var last = lastBackup(udid)
            if let ours = controller.lastSuccess(for: udid) { last = max(last ?? .distantPast, ours) }

            if deviceSettings.enabled {
                updatedDay[udid] = DayStatus.evaluate(now: now, calendar: calendar, settings: deviceSettings, lastBackup: last)
                if let status = OverdueCalculator.status(
                    now: now, calendar: calendar, settings: deviceSettings, lastBackup: last, firstSeen: device.firstSeen) {
                    updatedOverdue[udid] = status
                }
                // Keep the Mac awake while a backup is due and the window is open (a device that is not
                // here is still waited for, but only within an explicit window: without one "due" would
                // mean "all day, every day" for a phone that may never come back).
                let due = RuleEngine.isDue(now: now, calendar: calendar, settings: deviceSettings, lastBackup: last)
                if due, device.isReachable || deviceSettings.windowEnabled { windowOpen = true }
            }

            let (decision, block) = RuleEngine.evaluateDetailed(
                now: now, calendar: calendar, device: device, mac: mac, settings: deviceSettings,
                lastBackup: last, lastFailedAttempt: controller.lastFailedAttempt(for: udid),
                isRunning: controller.isRunning(udid))
            if let block { updatedBlocks[udid] = block }

            guard decision == .run else {
                updated[udid] = decision
                continue
            }
            if tracker.entries[udid] != nil {
                updated[udid] = .skip("Backup pending") // the pending backup covers this one
            } else if held {
                updated[udid] = .wait("Waiting: checking devices after wake-up")
            } else if let refusal = controller.refusal(for: device) {
                updated[udid] = .wait(refusal)
            } else if controller.start(device, automatic: true) {
                Self.log(.info, "automatic backup \(controller.isRunning(udid) ? "started" : "queued") for \(udid.prefix(8))")
                updated[udid] = .skip(controller.isRunning(udid)
                    ? "Backup in progress" : Self.queuedText(controller.queuePosition(udid)))
            } else {
                updated[udid] = .wait("Waiting: iPhone not ready")
            }
        }
        if updated != decisions { decisions = updated }
        if updatedOverdue != overdue { overdue = updatedOverdue }
        if updatedDay != dayStatus { dayStatus = updatedDay }
        if updatedBlocks != blocks { blocks = updatedBlocks }
        if tracker.entries != pending { pending = tracker.entries }
        if tracker.messages != didntBackUp { didntBackUp = tracker.messages }
        evaluations &+= 1
        // A pending manual backup keeps the Mac awake (the user asked for it, so no AC-power condition).
        pendingAwakeKeeper?.update(shouldHold: !tracker.isEmpty && keepAwakeEnabled())
        awakeKeeper?.update(shouldHold: windowOpen && keepAwakeEnabled() && mac.onACPower == true)
    }

    static func queuedText(_ position: Int?) -> String {
        guard let position, position > 1 else { return "Queued: waiting for the running backup to finish" }
        return "Queued: number \(position) in line"
    }
}
