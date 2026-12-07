import Foundation

/// Remembers, per device and reason, on which day a "backup won't start" reminder was shown, so it is
/// shown at most once per day per device even across app restarts.
public final class DailyReminderLedger {
    private var days: [String: String]
    private let fileURL: URL?

    public static var defaultFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/iPhoneBackupHelper/reminders.json")
    }

    /// `fileURL == nil`: in memory only (tests).
    public init(fileURL: URL? = DailyReminderLedger.defaultFileURL) {
        self.fileURL = fileURL
        days = fileURL.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    static func dayString(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public func wasShownToday(_ key: String, now: Date, calendar: Calendar = .current) -> Bool {
        days[key] == Self.dayString(now, calendar: calendar)
    }

    public func markShown(_ key: String, now: Date, calendar: Calendar = .current) {
        let today = Self.dayString(now, calendar: calendar)
        days = days.filter { $0.value == today } // older days are irrelevant
        days[key] = today
        guard let fileURL else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(days) { try? data.write(to: fileURL, options: .atomic) }
    }
}

/// Decides when the one-line popover under the menu-bar icon appears and disappears. Pure apart from the
/// ledger; the AppKit layer calls `update` whenever something changes and when `hideDeadline` passes.
///
/// - Only one message at a time: passcode › Trust › blocked reasons.
/// - A passcode message belongs to one attempt (each retry is a new attempt, so it comes back every
///   retry); it stays `displayDuration` (30 s) and closes at once when the attempt ends.
/// - Trust repeats every `repeatInterval` (3 min) while it is needed.
/// - A blocked reason is shown at most once per day per device and reason (ledger).
/// - While `suppressed` (setting off, panel open, Mac locked, icon hidden) nothing is shown and nothing
///   is used up. Suppression never touches the backups themselves.
public struct ReminderPlanner {
    public enum Action: Equatable, Sendable {
        case show(text: String, udid: String)
        case hide
    }

    struct Shown {
        var reminder: Reminder
        var hideAt: Date
    }

    public var displayDuration: TimeInterval = 30
    public var repeatInterval: TimeInterval = 180
    private var current: Shown?
    private var lastShown: [String: Date] = [:]
    private let ledger: DailyReminderLedger
    private let calendar: Calendar

    public init(ledger: DailyReminderLedger, calendar: Calendar = .current) {
        self.ledger = ledger
        self.calendar = calendar
    }

    public var isShowing: Bool { current != nil }
    public var showingUDID: String? { current?.reminder.udid }
    /// When the visible message should be hidden (call `update` then).
    public var hideDeadline: Date? { current?.hideAt }

    /// The user clicked the message (it opens the panel): it is gone and not shown again for this occurrence.
    public mutating func dismiss() { current = nil }

    public mutating func update(now: Date, reminders: [Reminder], suppressed: Bool) -> Action? {
        let hadCurrent = current != nil
        if suppressed {
            current = nil
            return hadCurrent ? .hide : nil
        }
        let ordered = reminders.enumerated().sorted {
            ($0.element.priority, $0.offset) < ($1.element.priority, $1.offset)
        }.map(\.element)

        if let shown = current {
            let stillNeeded = ordered.contains { $0.key == shown.reminder.key }
            if !stillNeeded || now >= shown.hideAt { current = nil }
        }
        let best = ordered.first { isEligible($0, now: now) }
        if let shown = current {
            guard let best, best.priority < shown.reminder.priority else { return nil }
        }
        guard let best else { return hadCurrent && current == nil ? .hide : nil }
        lastShown[best.key] = now
        if case .blocked = best.kind { ledger.markShown(ledgerKey(best), now: now, calendar: calendar) }
        current = Shown(reminder: best, hideAt: now.addingTimeInterval(displayDuration))
        return .show(text: best.text, udid: best.udid)
    }

    private func ledgerKey(_ r: Reminder) -> String { r.key }

    private func isEligible(_ r: Reminder, now: Date) -> Bool {
        if current?.reminder.key == r.key { return false }
        switch r.kind {
        case .passcode:
            return lastShown[r.key] == nil
        case .trust:
            guard let last = lastShown[r.key] else { return true }
            return now.timeIntervalSince(last) >= repeatInterval
        case .blocked:
            return !ledger.wasShownToday(ledgerKey(r), now: now, calendar: calendar)
        }
    }
}
