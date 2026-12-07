import Foundation

/// Whether a device is part of "today's" backups and whether it is done: input of the ✓ / ✓✓ icon.
public struct DayStatus: Equatable, Sendable {
    /// Automatic backups are on and the current window has opened (devices without a window count per day;
    /// a weekly device only on its days).
    public var scheduled: Bool
    /// A backup (scheduled or manual) covers the current window.
    public var done: Bool
    /// The window has opened, so a missing backup is actually due now. False for today's
    /// not-yet-opened window: the device still counts for the ✓ (a backup made earlier today covers it).
    public var due: Bool

    public init(scheduled: Bool, done: Bool, due: Bool = true) {
        self.scheduled = scheduled
        self.done = done
        self.due = due
    }

    /// The device's state in the current window. Pure.
    ///
    /// - Current window: today's once it has opened; the one that began yesterday while it still runs
    ///   (window past midnight); otherwise today's, not opened yet (daily/weekly: scheduled but not due,
    ///   so a backup made earlier today already counts as done; every N hours: not scheduled).
    /// - Done: daily/weekly: a backup on or after the scheduler's cover start for that day (so a manual
    ///   backup earlier the same day counts, exactly like for the scheduler); every N hours: a backup
    ///   since the window opened (since midnight without a window).
    public static func evaluate(
        now: Date, calendar: Calendar = .current, settings: DeviceSettings, lastBackup: Date?
    ) -> DayStatus {
        guard settings.enabled else { return DayStatus(scheduled: false, done: false) }
        let last = lastBackup.map { min($0, now) }
        let planner = RuleEngine.Planner(now: now, calendar: calendar, settings: settings, lastBackup: last)
        let today = calendar.startOfDay(for: now)
        var day = today
        var opened = now >= planner.window(on: today).start
        if !opened, planner.hasWindow, let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
           now < planner.window(on: yesterday).end {
            day = yesterday
            opened = true
        }
        if settings.frequency == .weekly, !settings.weeklyDays.contains(calendar.component(.weekday, from: day)) {
            return DayStatus(scheduled: false, done: false)
        }
        guard opened else {
            // Today's window hasn't opened yet. "Today" is the calendar day (00:00–23:59): a daily/weekly
            // device backed up earlier today (e.g. manually in Finder) already shows ✓.
            guard settings.frequency != .everyHours else { return DayStatus(scheduled: false, done: false) }
            let done = last.map { $0 >= planner.coverStart(for: day) } ?? false
            return DayStatus(scheduled: true, done: done, due: false)
        }
        let done: Bool
        switch settings.frequency {
        case .daily, .weekly:
            done = last.map { $0 >= planner.coverStart(for: day) } ?? false
        case .everyHours:
            done = last.map { $0 >= planner.window(on: day).start } ?? false
        }
        return DayStatus(scheduled: true, done: done)
    }
}
