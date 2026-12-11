import Foundation

/// "Finder is using this iPhone": a per-device hands-off state, so a restore (or backup, or sync) made by
/// Finder / AMPDevicesAgent while this app keeps running is never disturbed by our own lockdown reads,
/// service starts or backup attempts. A restore reboots the phone one or more times and continues after
/// each reboot; whoever talks to lockdownd at the wrong moment can make Finder fail.
///
/// Pure and clock-free (every method takes `now`), so it is unit-tested with a fake clock. It makes no
/// contact with a device itself; `DeviceMonitor` feeds it what the app sees anyway:
///
/// - **Sync lock held by someone else** (`syncLockBusy`): our backup start found `/com.apple.itunes.lock_sync`
///   taken. We never take that lock just to look (see `NativeBackupSession.acquireSyncLock`).
/// - **Presence** (`observePresence`): usbmuxd's device list (a local socket, no contact with the phone).
///   A guarded device that vanishes (reboot in the middle of a restore) keeps the guard while it is away
///   (up to `Timing.maxAbsence`), and the cooldown starts again when it reappears.
/// - **Probe results** (`observeProbe`): a device that read fine before and now refuses (pairing gone) or
///   reports "not activated" has most likely just been erased by a restore.
///
/// Independently of the guard, a device that reappears gets a short quiet period (`reattachSettle`) before
/// we contact it, so we never race Finder's own reconnect after a reboot.
public struct FinderGuard: Sendable {
    public struct Timing: Sendable {
        /// How long the guard lasts after the last sign of Finder activity, and after the device
        /// reappears following a disappearance while guarded (a restore reboots the phone and continues).
        /// THE one place for this value.
        public static let defaultCooldown: TimeInterval = 10 * 60

        public var cooldown: TimeInterval = Timing.defaultCooldown
        /// A guarded device that is not connected keeps the guard for at most this long (the firmware
        /// part of a restore can take a while with the phone invisible to usbmuxd).
        public var maxAbsence: TimeInterval = 60 * 60
        /// No contact for this long after a device reappears (normal replug, wake from sleep ...).
        public var reattachSettle: TimeInterval = 30
        public init() {}
    }

    public enum Reason: String, Sendable {
        case syncLockHeld = "the sync lock is held by another host"
        case restoreSuspected = "the iPhone looks erased (pairing or activation lost), probably a restore"
    }

    /// What changed; `DeviceMonitor` writes these to the log.
    public enum Event: Equatable, Sendable {
        case on(udid: String, reason: Reason)
        case extended(udid: String, why: String)
        case off(udid: String, why: String)

        public var udid: String {
            switch self {
            case .on(let udid, _), .extended(let udid, _), .off(let udid, _): return udid
            }
        }

        public var logText: String {
            switch self {
            case .on(let udid, let reason):
                return "Finder guard ON for \(udid.prefix(8)): \(reason.rawValue). No contact with it until the cooldown ends."
            case .extended(let udid, let why):
                return "Finder guard for \(udid.prefix(8)) extended: \(why)."
            case .off(let udid, let why):
                return "Finder guard OFF for \(udid.prefix(8)): \(why)."
            }
        }
    }

    /// What one lockdown read of a device showed.
    public enum ProbeOutcome: Equatable, Sendable {
        /// Read fine; `activated` false when the device reports an unactivated state.
        case ok(activated: Bool)
        /// Lockdown refused because the pairing is gone / not valid (InvalidHostID & co.).
        case trustLost
        /// Locked, unreachable ...: says nothing about Finder.
        case other
    }

    private struct Entry: Sendable {
        var until: Date
        var absent: Bool
    }

    public var timing: Timing
    private var entries: [String: Entry] = [:]
    private var present: Set<String> = []
    private var seen: Set<String> = []
    private var settleUntil: [String: Date] = [:]
    /// Last read of each device that either worked or showed lost trust (a restore wipe is the change
    /// from the first to the second, reported once, not on every later probe).
    private var lastReadOK: [String: Bool] = [:]

    public init(timing: Timing = Timing()) {
        self.timing = timing
    }

    // MARK: Queries

    /// Finder (or another host) is busy with this device: no contact at all.
    public func isActive(_ udid: String, now: Date) -> Bool {
        entries[udid].map { now < $0.until } ?? false
    }

    /// The device just reappeared: wait a moment before the first contact.
    public func isSettling(_ udid: String, now: Date) -> Bool {
        settleUntil[udid].map { now < $0 } ?? false
    }

    /// Whether we must not talk to the device now (lockdown reads, backup attempts).
    public func blocksContact(_ udid: String, now: Date) -> Bool {
        isActive(udid, now: now) || isSettling(udid, now: now)
    }

    public var activeUDIDs: [String] { entries.keys.sorted() }

    // MARK: Signals

    /// A backup start found the sync lock held by someone else (never our own: we do not look for it
    /// while we hold it ourselves, and a backup of the same device is never started twice).
    public mutating func syncLockBusy(_ udid: String, now: Date) -> [Event] {
        if entries[udid] != nil {
            entries[udid] = Entry(until: now.addingTimeInterval(timing.cooldown), absent: false)
            return [.extended(udid: udid, why: "the sync lock is still held by another host")]
        }
        return arm(udid, now: now, reason: .syncLockHeld)
    }

    /// The set of devices usbmuxd lists now (USB and Wi-Fi), from a successful list call.
    public mutating func observePresence(_ now_present: Set<String>, now: Date) -> [Event] {
        var events: [Event] = []
        for udid in now_present.subtracting(present).sorted() {
            if seen.contains(udid) { settleUntil[udid] = now.addingTimeInterval(timing.reattachSettle) }
            seen.insert(udid)
            if var entry = entries[udid] {
                entry.until = now.addingTimeInterval(timing.cooldown)
                entry.absent = false
                entries[udid] = entry
                events.append(.extended(udid: udid, why: "the iPhone reappeared (a restore reboots it and goes on)"))
            }
        }
        for udid in present.subtracting(now_present).sorted() {
            settleUntil[udid] = nil
            if var entry = entries[udid] {
                entry.absent = true
                entry.until = now.addingTimeInterval(timing.maxAbsence)
                entries[udid] = entry
                events.append(.extended(udid: udid, why: "the iPhone disappeared while Finder was using it; waiting for it to return"))
            }
        }
        present = now_present
        return events
    }

    /// The result of one of our own lockdown reads (never call it for a device we are backing up).
    public mutating func observeProbe(_ udid: String, _ outcome: ProbeOutcome, now: Date) -> [Event] {
        switch outcome {
        case .ok(let activated):
            let wasOK = lastReadOK[udid] == true
            lastReadOK[udid] = activated
            if !activated, wasOK { return arm(udid, now: now, reason: .restoreSuspected) }
        case .trustLost:
            let wasOK = lastReadOK[udid] == true
            lastReadOK[udid] = false
            if wasOK { return arm(udid, now: now, reason: .restoreSuspected) }
        case .other:
            break
        }
        return []
    }

    /// Ends guards whose time is up. Call on every tick.
    public mutating func expire(now: Date) -> [Event] {
        var events: [Event] = []
        for (udid, entry) in entries.sorted(by: { $0.key < $1.key }) where now >= entry.until {
            entries[udid] = nil
            events.append(.off(udid: udid, why: entry.absent
                ? "the iPhone did not come back within \(Int(timing.maxAbsence / 60)) minutes"
                : "no sign of Finder for \(Int(timing.cooldown / 60)) minutes"))
        }
        for (udid, until) in settleUntil where now >= until { settleUntil[udid] = nil }
        return events
    }

    public mutating func forget(_ udid: String) {
        entries[udid] = nil
        settleUntil[udid] = nil
        lastReadOK[udid] = nil
        seen.remove(udid)
        present.remove(udid)
    }

    private mutating func arm(_ udid: String, now: Date, reason: Reason) -> [Event] {
        guard entries[udid] == nil else {
            entries[udid]?.until = now.addingTimeInterval(timing.cooldown)
            return []
        }
        entries[udid] = Entry(until: now.addingTimeInterval(timing.cooldown), absent: false)
        return [.on(udid: udid, reason: reason)]
    }
}
