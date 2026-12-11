import Foundation

/// Which glyph the menu-bar icon shows. Pure state; the AppKit layer only draws it.
public enum MenuBarIconKind: Equatable, Sendable {
    /// Plain phone, nothing to report.
    case plain
    /// Automatic backups are off for every device: whole icon dimmed, no badge.
    case off
    /// Waiting for the passcode (or Trust): phone dimmed, padlock badge.
    case passcode
    /// A backup is running: small spinner ring badge.
    case backingUp
    /// Overdue backups, or a problem that needs action (disk full, Full Disk Access missing): "!" badge.
    case attention
    /// Some of today's scheduled devices are backed up (or the only one): ✓.
    case done
    /// Two or more devices scheduled today and all backed up: ✓✓.
    case doneAll
}

/// What the status logic needs to know about one device.
public struct DeviceStatusInput: Equatable, Sendable {
    public var udid: String
    public var name: String
    /// Automatic backups are on.
    public var automatic: Bool
    public var reachable: Bool
    public var issue: DeviceIssue?
    public var job: BackupJob?
    public var overdue: OverdueStatus?
    public var day: DayStatus?
    public var block: RuleEngine.BlockReason?
    /// The scheduler's wait reason ("Waiting: battery 14% < 20%").
    public var waitReason: String?
    /// The last attempt, when it needs the user (disk full).
    public var result: BackupResult?
    public var lastBackup: Date?
    public var isTablet: Bool
    /// A manual backup is pending (waiting for this device); it counts like automatic backups for Trust.
    public var pending: Bool
    /// Finder (or another host) is syncing or restoring this device: shown grey, never as an error.
    public var finderInUse: Bool

    public init(
        udid: String, name: String, automatic: Bool = false, reachable: Bool = true,
        issue: DeviceIssue? = nil, job: BackupJob? = nil, overdue: OverdueStatus? = nil,
        day: DayStatus? = nil, block: RuleEngine.BlockReason? = nil, waitReason: String? = nil,
        result: BackupResult? = nil, lastBackup: Date? = nil, isTablet: Bool = false, pending: Bool = false,
        finderInUse: Bool = false
    ) {
        self.udid = udid
        self.name = name
        self.automatic = automatic
        self.reachable = reachable
        self.issue = issue
        self.job = job
        self.overdue = overdue
        self.day = day
        self.block = block
        self.waitReason = waitReason
        self.result = result
        self.lastBackup = lastBackup
        self.isTablet = isTablet
        self.pending = pending
        self.finderInUse = finderInUse
    }

    var isWaitingForPasscode: Bool { job?.phase == .waitingForPasscode }
    var isWaitingForTrust: Bool { (automatic || pending) && reachable && !finderInUse && issue == .needsTrust && job == nil }
    var needsDiskSpace: Bool { job == nil && result?.kind == .diskFull }
    var isBackingUp: Bool { job != nil && !isWaitingForPasscode }
    /// Trust is needed to back up (also for a manual "Back up now", so no `automatic` requirement).
    var isWaitingForTrustToBackUp: Bool { reachable && !finderInUse && issue == .needsTrust && job == nil }
    /// Overdue or a problem that needs action on this device (not counting Full Disk Access, which is global).
    var needsAttention: Bool { (automatic && overdue != nil) || needsDiskSpace }
}

/// One-line message under the menu-bar icon.
public struct Reminder: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case passcode(automatic: Bool)
        case trust
        case blocked(RuleEngine.BlockReason)
    }

    public var kind: Kind
    public var udid: String
    public var text: String
    /// Identifies one occurrence: a passcode attempt, a trust prompt, a blocked reason.
    public var key: String

    /// Passcode before Trust before blocked reasons: only the first is shown.
    public var priority: Int {
        switch kind {
        case .passcode: return 0
        case .trust: return 1
        case .blocked: return 2
        }
    }
}

public struct MenuBarSnapshot: Equatable, Sendable {
    public var icon: MenuBarIconKind
    /// Top line of the device panel; nil when there is nothing to say (no devices).
    public var summary: String?
    /// Hover text: one line per device.
    public var tooltip: [String]
    /// Candidates for the one-line popover, best first.
    public var reminders: [Reminder]
    /// The part of `summary` about problems the device rows don't show (Full Disk Access missing, disk full).
    public var globalSummary: String? = nil

    /// The line under the title of the device panel. With several devices it is the whole summary; with
    /// one device only a global problem (the row already says everything else); none without devices.
    public func panelSummary(deviceCount: Int) -> String? {
        switch deviceCount {
        case 0: return nil
        case 1: return globalSummary
        default: return summary
        }
    }

    public static let empty = MenuBarSnapshot(icon: .plain, summary: nil, tooltip: [], reminders: [])
}

/// Builds the icon state, summary line, tooltip and reminder candidates. Pure.
///
/// Priority (icon and summary): Passcode (or Trust) › Backing up › Overdue / needs action › ✓✓/✓ › plain.
public enum MenuBarStatus {
    public static func make(
        devices: [DeviceStatusInput], fullDiskAccessDenied: Bool = false, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> MenuBarSnapshot {
        let passcode = devices.filter(\.isWaitingForPasscode)
        let trust = devices.filter(\.isWaitingForTrust)
        let running = devices.filter(\.isBackingUp)
        let overdue = devices.filter { $0.automatic && $0.overdue != nil }
        let needsAction = devices.filter(\.needsDiskSpace)
        let scheduled = devices.filter { $0.day?.scheduled == true }
        let done = scheduled.filter { $0.day?.done == true }
        let allOff = !devices.isEmpty && devices.allSatisfy { !$0.automatic }

        let icon: MenuBarIconKind
        var summary: String?
        var globalSummary: String?
        if let first = passcode.first {
            icon = .passcode
            summary = "Waiting for passcode on " + names(passcode, first)
        } else if let first = trust.first {
            icon = .passcode
            summary = "Waiting for Trust on " + names(trust, first)
        } else if let first = running.first {
            icon = .backingUp
            summary = "Backing up \(first.name)"
            if let fraction = first.job?.fraction, first.job?.phase == .transferring {
                summary! += " · \(percent(fraction))%"
            }
            if running.count > 1 { summary! += " (+\(running.count - 1))" }
        } else if !overdue.isEmpty || !needsAction.isEmpty || fullDiskAccessDenied {
            icon = .attention
            var parts: [String] = []
            if fullDiskAccessDenied { parts.append("Full Disk Access needed") }
            if let first = needsAction.first { parts.append("Disk full: \(first.name)") }
            if !overdue.isEmpty { parts.append("\(overdue.count) overdue") }
            summary = parts.joined(separator: " · ")
            let global = parts.filter { !$0.hasSuffix(" overdue") }
            globalSummary = global.isEmpty ? nil : global.joined(separator: " · ")
        } else if !done.isEmpty {
            icon = (scheduled.count >= 2 && done.count == scheduled.count) ? .doneAll : .done
            summary = done.count == scheduled.count ? "All backed up" : "\(done.count) of \(scheduled.count) backed up today"
        } else if allOff {
            icon = .off
            summary = "Automatic backups are off"
        } else {
            icon = .plain
            // Only say something when a backup is actually due (window open, not done yet).
            let dueNow = scheduled.contains { $0.day?.due == true && $0.day?.done == false }
            summary = dueNow ? "Waiting for the next backup" : nil
        }

        return MenuBarSnapshot(
            icon: icon, summary: summary,
            tooltip: devices.map { tooltipLine($0, now: now, calendar: calendar, locale: locale) },
            reminders: reminders(devices), globalSummary: globalSummary)
    }

    // MARK: Reminders

    static func reminders(_ devices: [DeviceStatusInput]) -> [Reminder] {
        var result: [Reminder] = []
        for device in devices {
            if let job = device.job, job.phase == .waitingForPasscode {
                let text = job.automatic
                    ? "Enter the passcode on \(device.name) to start the scheduled backup"
                    : "Enter the passcode on \(device.name) to start the backup"
                result.append(Reminder(
                    kind: .passcode(automatic: job.automatic), udid: device.udid, text: text,
                    key: "p|\(device.udid)|\(job.startedAt.timeIntervalSince1970)"))
            } else if device.isWaitingForTrust {
                result.append(Reminder(
                    kind: .trust, udid: device.udid, text: "Tap Trust on \(device.name) to allow backups",
                    key: "t|\(device.udid)"))
            } else if device.job == nil, let block = device.block {
                let text: String
                switch block {
                case .battery: text = "Backup won't start until you charge \(device.name)"
                case .diskSpace: text = "Backup won't start until you free up disk space for \(device.name)"
                }
                result.append(Reminder(
                    kind: .blocked(block), udid: device.udid, text: text, key: "b|\(device.udid)|\(block.rawValue)"))
            }
        }
        return result.enumerated().sorted {
            ($0.element.priority, $0.offset) < ($1.element.priority, $1.offset)
        }.map(\.element)
    }

    // MARK: Text

    static func tooltipLine(_ d: DeviceStatusInput, now: Date, calendar: Calendar, locale: Locale) -> String {
        let status: String
        if let job = d.job {
            if job.phase == .waitingForPasscode {
                status = "waiting for passcode"
            } else if job.phase == .transferring, let fraction = job.fraction {
                status = "backing up \(percent(fraction))%"
            } else {
                status = "backing up…"
            }
        } else if d.finderInUse && d.reachable {
            status = "Finder is using it"
        } else if d.isWaitingForTrust {
            status = "waiting — tap Trust on the device"
        } else if d.needsDiskSpace {
            status = "backup stopped — the Mac's disk is full"
        } else if let overdue = d.overdue, d.automatic {
            status = overdue.behind == 1 ? "1 scheduled backup behind" : "\(overdue.behind) scheduled backups behind"
        } else if d.block != nil, let reason = d.waitReason {
            let text = reason.hasPrefix("Waiting: ") ? String(reason.dropFirst("Waiting: ".count)) : reason
            status = "waiting — " + text
        } else if let last = d.lastBackup {
            let when = LastBackupText.when(last, now: now, calendar: calendar, locale: locale)
            status = "backed up " + when.prefix(1).lowercased() + when.dropFirst()
        } else {
            status = "never backed up"
        }
        return "\(d.name): \(status)"
    }

    private static func names(_ list: [DeviceStatusInput], _ first: DeviceStatusInput) -> String {
        list.count > 1 ? "\(first.name) (+\(list.count - 1))" : first.name
    }

    private static func percent(_ fraction: Double) -> Int { Int((min(1, max(0, fraction)) * 100).rounded()) }
}
