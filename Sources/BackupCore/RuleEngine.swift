import Foundation

/// What the scheduler should do for a device right now.
public enum RuleDecision: Equatable, Sendable {
    /// Start a backup now.
    case run
    /// A backup is due and allowed by the schedule, but a condition blocks it ("Waiting: battery 14% < 20%").
    case wait(String)
    /// Nothing to do now ("Next: today 20:00–23:00", "Automatic backups are off").
    case skip(String)

    /// Human-readable reason; nil for `.run`.
    public var reason: String? {
        switch self {
        case .run: return nil
        case .wait(let reason), .skip(let reason): return reason
        }
    }
}

/// Pure scheduling rules: (now, device, Mac, settings, last backup) -> decision. No clocks, files or
/// devices are touched; the caller passes everything in.
public enum RuleEngine {
    /// A condition that keeps a due backup from starting until the user does something about it.
    public enum BlockReason: String, Equatable, Sendable {
        /// The iPhone's battery is below the limit.
        case battery
        /// The Mac has less free disk space than the device's setting asks for.
        case diskSpace
    }

    public static func evaluate(
        now: Date,
        calendar: Calendar = .current,
        device: DeviceState,
        mac: MacState,
        settings: DeviceSettings,
        lastBackup: Date?,
        lastFailedAttempt: Date? = nil,
        isRunning: Bool = false
    ) -> RuleDecision {
        evaluateDetailed(
            now: now, calendar: calendar, device: device, mac: mac, settings: settings,
            lastBackup: lastBackup, lastFailedAttempt: lastFailedAttempt, isRunning: isRunning).decision
    }

    /// Like `evaluate`, plus the structured reason when a battery or disk-space condition blocks the backup.
    public static func evaluateDetailed(
        now: Date,
        calendar: Calendar = .current,
        device: DeviceState,
        mac: MacState,
        settings: DeviceSettings,
        lastBackup: Date?,
        lastFailedAttempt: Date? = nil,
        isRunning: Bool = false
    ) -> (decision: RuleDecision, block: BlockReason?) {
        let decision = decide(
            now: now, calendar: calendar, device: device, mac: mac, settings: settings,
            lastBackup: lastBackup, lastFailedAttempt: lastFailedAttempt, isRunning: isRunning)
        return (decision.0, decision.1)
    }

    private static func decide(
        now: Date, calendar: Calendar, device: DeviceState, mac: MacState, settings: DeviceSettings,
        lastBackup: Date?, lastFailedAttempt: Date?, isRunning: Bool
    ) -> (RuleDecision, BlockReason?) {
        guard settings.enabled else { return (.skip("Automatic backups are off"), nil) }
        if isRunning { return (.skip("Backup in progress"), nil) }

        // A date in the future (clock skew between phone and Mac) counts as "now".
        let last = lastBackup.map { min($0, now) }
        let planner = Planner(now: now, calendar: calendar, settings: settings, lastBackup: last)

        // Schedule: frequency + window + minimum interval.
        guard let slot = planner.nextSlot() else {
            return (.skip(settings.frequency == .weekly ? "No weekday selected" : "No upcoming backup"), nil)
        }
        if slot.start > now {
            return (.skip("Next: " + planner.describe(slot)), nil)
        }

        // Due and inside the window. A device Finder is using (or that has just reappeared) is not touched:
        // the same as "not reachable yet", no failure, no retry clock.
        if device.isReachable {
            let name = device.isTablet ? "iPad" : "iPhone"
            if device.finderInUse { return (.wait("Waiting: Finder is using this \(name)"), nil) }
            if device.settling { return (.wait("Waiting: \(name) just connected"), nil) }
        }

        // Retry gating, then device/Mac conditions.
        if let failed = lastFailedAttempt, failed > (last ?? .distantPast) {
            let retryAt = failed.addingTimeInterval(TimeInterval(settings.retryIntervalMinutes) * 60)
            if now < retryAt {
                let minutes = max(1, Int((retryAt.timeIntervalSince(now) / 60).rounded(.up)))
                return (.wait("Waiting: retry in \(minutes) min"), nil)
            }
        }

        let kind = device.isTablet ? "iPad" : "iPhone"
        guard device.isReachable else { return (.wait("Waiting: \(kind) not connected"), nil) }
        // A locked iPhone is NOT a wait condition: the backup starts anyway (with the escrow bag) and the
        // iPhone shows its passcode prompt on the lock screen. If the start really fails because the device
        // is locked, that is a failed attempt and the normal retry applies.
        if let issue = device.issue {
            switch issue {
            case .needsTrust: return (.wait("Waiting: tap Trust on the \(kind)"), nil)
            case .locked: break
            case .unreachable: return (.wait("Waiting: \(kind) not responding"), nil)
            }
        }
        if settings.connectionPolicy == .usbOnly, !device.connections.contains(.usb) {
            return (.wait("Waiting: connect by USB (Wi-Fi backups are off)"), nil)
        }
        if settings.batteryLimitEnabled {
            if let battery = device.battery {
                let exempt = battery.isCharging && settings.ignoreBatteryIfCharging
                if battery.level < settings.minBatteryPercent, !exempt {
                    return (.wait("Waiting: battery \(battery.level)% < \(settings.minBatteryPercent)%"), .battery)
                }
            } else if device.issue != .locked {
                // (A locked iPhone can't be read; its level is unknown and must not block the backup.)
                return (.wait("Waiting: battery level not known yet"), nil)
            }
        }
        if settings.requireACPower, mac.onACPower == false {
            return (.wait("Waiting: Mac is on battery power"), nil)
        }
        if settings.minFreeDiskGB > 0, let free = mac.freeDiskBytes {
            let needed = UInt64(settings.minFreeDiskGB) * 1_000_000_000
            if free < needed {
                return (.wait(String(format: "Waiting: only %.1f GB free on this Mac (needs %ld GB)", Double(free) / 1e9, settings.minFreeDiskGB)), .diskSpace)
            }
        }
        return (.run, nil)
    }

    /// True when automatic backups are on and the device is due right now: inside its window (or the
    /// whole day when it has none) and not yet backed up for it. Ignores conditions (battery, power, ...),
    /// connection and retry gating. Used to keep the Mac awake.
    public static func isDue(
        now: Date, calendar: Calendar = .current, settings: DeviceSettings, lastBackup: Date?
    ) -> Bool {
        guard settings.enabled else { return false }
        let planner = Planner(now: now, calendar: calendar, settings: settings, lastBackup: lastBackup.map { min($0, now) })
        guard let slot = planner.nextSlot() else { return false }
        return slot.start <= now
    }

    // MARK: - Schedule planning

    /// A period in which a backup may start: `start` is the first allowed moment, `end` the end of the window.
    struct Slot: Equatable {
        var start: Date
        var end: Date
        var windowStart: Date
        var hasWindow: Bool
    }

    struct Planner {
        let now: Date
        let calendar: Calendar
        let settings: DeviceSettings
        let lastBackup: Date?

        var hasWindow: Bool {
            settings.windowEnabled && settings.windowStartMinute != settings.windowEndMinute
        }

        /// Wall-clock time `minute` on the calendar day of `day`; times skipped by a DST jump move forward.
        func moment(_ minute: Int, on day: Date) -> Date {
            let start = calendar.startOfDay(for: day)
            let hour = minute / 60
            let minutes = minute % 60
            return calendar.date(
                bySettingHour: hour, minute: minutes, second: 0, of: start,
                matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward) ?? start
        }

        /// The window that begins on `day` (whole day when no window is set).
        func window(on day: Date) -> (start: Date, end: Date) {
            let dayStart = calendar.startOfDay(for: day)
            guard hasWindow else {
                return (dayStart, calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400))
            }
            let start = moment(settings.windowStartMinute, on: dayStart)
            let endDay = settings.windowEndMinute > settings.windowStartMinute
                ? dayStart : (calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400))
            return (start, moment(settings.windowEndMinute, on: endDay))
        }

        /// Earliest moment the minimum interval since the last backup allows.
        var intervalAllowed: Date {
            guard let last = lastBackup, settings.minIntervalHours > 0 else { return .distantPast }
            return last.addingTimeInterval(TimeInterval(settings.minIntervalHours) * 3_600)
        }

        /// Earliest moment a backup counts for `day` under the daily/weekly rules: the start of the day or,
        /// with a window that runs past midnight, the end of the previous day's window.
        func coverStart(for day: Date) -> Date {
            var lower = calendar.startOfDay(for: day)
            if hasWindow, let previous = calendar.date(byAdding: .day, value: -1, to: lower) {
                lower = max(lower, window(on: previous).end)
            }
            return lower
        }

        /// First moment (>= window start) at which the frequency rule makes a backup due for the window of `day`.
        func dueMoment(for day: Date) -> Date? {
            switch settings.frequency {
            case .daily, .weekly:
                if settings.frequency == .weekly, !settings.weeklyDays.contains(calendar.component(.weekday, from: day)) {
                    return nil
                }
                // Once per calendar day: a backup made on or after this day's start counts. With a window
                // that runs past midnight, a backup in its after-midnight part belongs to the previous day.
                if let last = lastBackup, last >= coverStart(for: day) { return nil }
                return .distantPast
            case .everyHours:
                guard let last = lastBackup else { return .distantPast }
                return last.addingTimeInterval(TimeInterval(settings.everyHours) * 3_600)
            }
        }

        /// The current or next moment/period in which a backup should start.
        func nextSlot() -> Slot? {
            let today = calendar.startOfDay(for: now)
            for offset in -1...14 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
                let (windowStart, windowEnd) = window(on: day)
                if windowEnd <= now { continue }
                guard let due = dueMoment(for: day) else { continue }
                let start = max(windowStart, due, intervalAllowed)
                if start >= windowEnd { continue }
                return Slot(start: start, end: windowEnd, windowStart: windowStart, hasWindow: hasWindow)
            }
            return nil
        }

        // MARK: Text (English, locale independent)

        static let weekdayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        static let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

        func clock(_ date: Date) -> String {
            let c = calendar.dateComponents([.hour, .minute], from: date)
            return String(format: "%02ld:%02ld", c.hour ?? 0, c.minute ?? 0)
        }

        func dayWord(_ date: Date) -> String {
            let today = calendar.startOfDay(for: now)
            let target = calendar.startOfDay(for: date)
            let days = calendar.dateComponents([.day], from: today, to: target).day ?? 0
            switch days {
            case ...0: return "today"
            case 1: return "tomorrow"
            case 2...6: return Self.weekdayNames[calendar.component(.weekday, from: date) - 1]
            default:
                let c = calendar.dateComponents([.weekday, .day, .month], from: date)
                return "\(Self.weekdayNames[(c.weekday ?? 1) - 1]) \(c.day ?? 1) \(Self.monthNames[(c.month ?? 1) - 1])"
            }
        }

        func describe(_ slot: Slot) -> String {
            let day = dayWord(slot.start)
            if slot.hasWindow {
                return "\(day) \(clock(slot.start))–\(clock(slot.end))"
            }
            // No window: only mention a time when something (interval, every-N-hours) pushes it past midnight.
            return slot.start > slot.windowStart ? "\(day) \(clock(slot.start))" : day
        }
    }
}
