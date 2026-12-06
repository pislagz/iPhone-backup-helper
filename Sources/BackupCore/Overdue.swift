import Foundation

/// How far a device is behind its automatic-backup schedule.
public struct OverdueStatus: Equatable, Sendable {
    /// Scheduled backups that were missed (>= 1 for an overdue device).
    public var behind: Int
    /// Last successful backup; nil = never.
    public var since: Date?

    public init(behind: Int, since: Date?) {
        self.behind = behind
        self.since = since
    }

    /// "! No backup since 30 Nov, you are 4 scheduled backups behind".
    public func text(now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let count = behind == 1 ? "1 scheduled backup" : "\(behind) scheduled backups"
        guard let since else { return "! No backup yet, you are \(count) behind" }
        return "! No backup since \(LastBackupText.day(since, now: now, calendar: calendar, locale: locale)), you are \(count) behind"
    }
}

/// Counts the scheduled backups a device has missed. Pure; reuses the scheduler's window planning.
///
/// A scheduled backup is missed when its window has fully passed without a backup:
/// - daily / weekly: one window per (selected) day; a backup made on that day counts for it (same rule
///   as the scheduler: a backup on or after the day's start, or after the previous day's window ended
///   when the window runs past midnight);
/// - every N hours with a window: the windows that ended after the backup became due (last + N);
/// - every N hours without a window: every full N-hour period after the backup became due;
/// - windows the minimum interval kept closed (it pushes the first allowed start past the window's end)
///   were never meant to run and are not counted;
/// - no window: the "window" is the calendar day and passes at midnight, so today is never missed.
///
/// `floor` bounds the count from below (windows that ended before it don't count): when automatic
/// backups were switched on, and, for a device that was never backed up, when it was first seen.
public enum OverdueCalculator {
    /// Look at most this many days back (a device unused for a year is "behind" by at most ~366).
    static let maxDays = 366

    public static func missedWindows(
        now: Date, calendar: Calendar = .current, settings: DeviceSettings,
        lastBackup: Date?, floor: Date?
    ) -> Int {
        guard settings.enabled else { return 0 }
        let last = lastBackup.map { min($0, now) }
        guard last != nil || floor != nil else { return 0 }
        let planner = RuleEngine.Planner(now: now, calendar: calendar, settings: settings, lastBackup: last)
        let lowerBound = max(last ?? .distantPast, floor ?? .distantPast)

        // The moment a backup becomes due for the every-N-hours rule.
        var due = Date.distantPast
        if settings.frequency == .everyHours {
            let interval = TimeInterval(settings.everyHours) * 3_600
            due = max(last.map { $0.addingTimeInterval(interval) } ?? .distantPast, floor ?? .distantPast)
            if !planner.hasWindow {
                guard now > due else { return 0 }
                return min(maxDays, Int(now.timeIntervalSince(due) / interval))
            }
        }

        let today = calendar.startOfDay(for: now)
        let firstDay = calendar.startOfDay(for: lowerBound == .distantPast ? now : lowerBound)
        var day = max(
            calendar.date(byAdding: .day, value: -1, to: firstDay) ?? firstDay, // a window may run past midnight
            calendar.date(byAdding: .day, value: -maxDays, to: today) ?? today)
        var missed = 0
        while day <= today {
            defer { day = calendar.date(byAdding: .day, value: 1, to: day) ?? today.addingTimeInterval(86_400) }
            let (windowStart, windowEnd) = planner.window(on: day)
            guard windowEnd <= now, windowEnd > lowerBound else { continue }
            switch settings.frequency {
            case .daily, .weekly:
                if settings.frequency == .weekly,
                   !settings.weeklyDays.contains(calendar.component(.weekday, from: day)) { continue }
                if let last, last >= planner.coverStart(for: day) { continue }
                if max(windowStart, planner.intervalAllowed) >= windowEnd { continue }
            case .everyHours:
                if max(windowStart, due, planner.intervalAllowed) >= windowEnd { continue }
            }
            missed += 1
        }
        return missed
    }

    /// nil when the device is not behind.
    public static func status(
        now: Date, calendar: Calendar = .current, settings: DeviceSettings,
        lastBackup: Date?, firstSeen: Date?
    ) -> OverdueStatus? {
        guard settings.enabled else { return nil }
        // Never backed up: count from the later of "automatic backups switched on" and "device first seen".
        // Backed up before: only windows after automatic backups were switched on count.
        let floor = lastBackup == nil
            ? [settings.automaticSince, firstSeen].compactMap { $0 }.max()
            : settings.automaticSince
        let behind = missedWindows(now: now, calendar: calendar, settings: settings, lastBackup: lastBackup, floor: floor)
        return behind > 0 ? OverdueStatus(behind: behind, since: lastBackup) : nil
    }
}
