import Foundation

/// Badge in the bottom-right corner of a device row's phone icon. Same glyphs and priority as the
/// menu-bar icon (without ✓✓, which means "all devices" and stays menu-bar only).
public enum DeviceBadge: Hashable, Sendable {
    /// Waiting for the passcode or for Trust.
    case passcode
    /// A backup is running.
    case backingUp
    /// Overdue, or a problem that needs action (disk full, Full Disk Access missing).
    case attention
    /// Backed up today (00:00–23:59 local time), by any means.
    case done
}

/// What the row icon of one device shows. Pure; the UI only renders it.
///
/// Priority: Padlock › Backing up › "!" › ✓ › none. The phone glyph is dimmed only when the device is not
/// reachable (automatic backups on/off has no effect here); the badge is never dimmed.
public struct DeviceIconState: Equatable, Sendable {
    public var badge: DeviceBadge?
    public var dimmed: Bool
    /// One line for the icon's hover tooltip.
    public var tooltip: String

    public static func make(
        _ d: DeviceStatusInput, fullDiskAccessDenied: Bool = false, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> DeviceIconState {
        let backedUpToday = d.lastBackup.map { calendar.isDate($0, inSameDayAs: now) } ?? false
        let badge: DeviceBadge?
        if d.isWaitingForPasscode || d.isWaitingForTrustToBackUp {
            badge = .passcode
        } else if d.isBackingUp {
            badge = .backingUp
        } else if d.needsAttention || fullDiskAccessDenied {
            badge = .attention
        } else if backedUpToday {
            badge = .done
        } else {
            badge = nil
        }
        return DeviceIconState(
            badge: badge, dimmed: !d.reachable,
            tooltip: tooltip(d, fullDiskAccessDenied: fullDiskAccessDenied, now: now, calendar: calendar, locale: locale))
    }

    static func tooltip(
        _ d: DeviceStatusInput, fullDiskAccessDenied: Bool, now: Date, calendar: Calendar, locale: Locale
    ) -> String {
        var status: String
        if let job = d.job {
            if job.phase == .waitingForPasscode {
                status = "Waiting for passcode"
            } else if job.phase == .transferring, let fraction = job.fraction {
                status = "Backing up \(Int((min(1, max(0, fraction)) * 100).rounded()))%"
            } else {
                status = "Backing up…"
            }
        } else if d.finderInUse && d.reachable {
            status = "Finder is using this \(d.isTablet ? "iPad" : "iPhone")"
        } else if d.isWaitingForTrustToBackUp {
            status = "Tap Trust on the \(d.isTablet ? "iPad" : "iPhone")"
        } else if d.needsDiskSpace {
            status = "Backup stopped — the Mac's disk is full"
        } else if fullDiskAccessDenied {
            status = "Full Disk Access needed"
        } else if let overdue = d.overdue, d.automatic {
            status = overdue.behind == 1 ? "1 scheduled backup behind" : "\(overdue.behind) scheduled backups behind"
        } else if let last = d.lastBackup {
            status = "Backed up " + lowercasedFirst(LastBackupText.when(last, now: now, calendar: calendar, locale: locale))
        } else {
            status = "Never backed up"
        }
        if !d.reachable, d.job == nil {
            status = "Not connected · " + lowercasedFirst(status)
        }
        return status
    }

    private static func lowercasedFirst(_ text: String) -> String {
        text.prefix(1).lowercased() + text.dropFirst()
    }
}
