import Foundation

/// Holds an idle-sleep assertion (via `SleepBlocking`, PreventUserIdleSystemSleep: no admin rights) while
/// a device's backup window is open and the Mac is on AC power, so the Mac does not idle-sleep with the
/// screen off or locked. Separate from the assertion `BackupController` holds while a backup runs.
/// Lid-closed sleep is not prevented by this (only an external display keeps a MacBook awake).
@MainActor
public final class WindowAwakeKeeper {
    private let blocker: SleepBlocking
    private let log: BackupLogger
    public private(set) var isHolding = false

    public init(
        blocker: SleepBlocking = IOKitSleepBlocker(),
        log: @escaping BackupLogger = AppLog.shared.logger(category: "awake")
    ) {
        self.blocker = blocker
        self.log = log
    }

    /// Takes or releases the assertion when the wish changed; logs each change.
    public func update(shouldHold: Bool) {
        guard shouldHold != isHolding else { return }
        isHolding = shouldHold
        if shouldHold {
            blocker.begin(reason: "iPhone backup window is open")
            log(.info, "keeping the Mac awake: a backup window is open and the Mac is on power (assertion taken)")
        } else {
            blocker.end()
            log(.info, "no longer keeping the Mac awake (assertion released)")
        }
    }
}
