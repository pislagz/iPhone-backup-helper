import BackupCore
import SwiftUI

/// A device row wired to the live state (backups, scheduler, status). Used by the popover / device window
/// and by the summary header of Settings › device, so both look and behave the same and act on the same
/// backup.
struct LiveDeviceRow: View {
    let device: DeviceState
    @ObservedObject var backups: BackupController
    @ObservedObject var scheduler: BackupScheduler
    @ObservedObject var statusCenter: MenuBarStatusCenter

    var body: some View {
        DeviceRowView(
            device: device,
            job: backups.jobs[device.udid],
            result: backups.results[device.udid],
            queuePosition: backups.queuePosition(device.udid),
            pending: scheduler.pending[device.udid],
            didntBackUp: scheduler.didntBackUp[device.udid],
            scheduleText: scheduler.statusText(for: device.udid),
            overdue: scheduler.overdue[device.udid],
            status: statusCenter.inputs[device.udid],
            fullDiskAccessDenied: statusCenter.fullDiskAccessDenied,
            onBackUp: { scheduler.backUpNow(udid: device.udid) },
            onCancelPending: { scheduler.cancelPending(udid: device.udid) },
            onStop: { scheduler.stopBackup(udid: device.udid) })
    }
}

struct DeviceRowView: View {
    let device: DeviceState
    let job: BackupJob?
    let result: BackupResult?
    /// 1 = next in line; nil = not queued.
    var queuePosition: Int?
    /// A manual backup waiting for this device (Back up now clicked while it was not ready).
    var pending: PendingBackup?
    /// "Didn't back up: …" after a pending backup timed out.
    var didntBackUp: PendingMessage?
    /// "Next: today 20:00–23:00" / "Waiting: battery 14% < 20%"; nil when automatic backups are off.
    var scheduleText: String?
    /// Set when automatic backups are on and scheduled windows were missed.
    var overdue: OverdueStatus?
    /// Input of the per-device icon state (from MenuBarStatusCenter); nil until the first computation.
    var status: DeviceStatusInput?
    var fullDiskAccessDenied = false
    @Environment(\.colorScheme) private var colorScheme
    let onBackUp: () -> Void
    /// Cancel on the pending line (also stops its running attempt).
    let onCancelPending: () -> Void
    /// Stops a running backup, or takes a queued one out of the queue.
    let onStop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                deviceIcon
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                        .opacity(device.isReachable ? 1 : 0.5)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                statusIcons
            }

            // Re-evaluated every 30 s so "2 h ago" stays current.
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(alignment: .leading, spacing: 2) {
                    if let overdue {
                        message(overdue.text)
                            .foregroundStyle(Color.orange)
                    }
                    oneLine(statusLine(now: context.date), help: statusHelp)
                        .foregroundStyle(statusIsProblem ? Color.orange : Color.secondary)
                    if let didntBackUp, pending == nil, job == nil {
                        message(didntBackUp.line(now: context.date), help: didntBackUp.failure.detail)
                            .foregroundStyle(Color.secondary)
                    }
                }
            }

            if let pending, (job == nil ? queuePosition == nil : job?.phase == .waitingForPasscode) {
                pendingLine(pending)
            } else if let job {
                backupProgress(job)
            } else if let queuePosition {
                HStack {
                    Text(queuePosition == 1 ? "Queued (next)" : "Queued (\(queuePosition))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    LinkButton(title: "Cancel", accessibilityLabel: "Cancel queued backup", action: onStop)
                }
            } else {
                if let result, let text = result.shortText(kind: kind), didntBackUp == nil, !finderBusy {
                    message(text, help: result.text).foregroundStyle(Color.orange)
                } else if result?.kind == .cancelled, didntBackUp == nil {
                    oneLine("Backup stopped").foregroundStyle(Color.secondary)
                }
                // Schedule on the left, Back up now on the right: one balanced row. The button is always
                // enabled: on a device that is not ready the click becomes a pending backup.
                HStack(spacing: 8) {
                    if finderBusy {
                        // Grey, never an error: a restore through Finder reboots the phone several times.
                        Label {
                            oneLine("Finder is using this \(kind)", help: Self.finderHelp)
                        } icon: {
                            Image(systemName: "arrow.triangle.2.circlepath").font(.caption)
                        }
                        .foregroundStyle(.secondary)
                    } else {
                        Label {
                            oneLine(scheduleText ?? "Automatic backups off")
                        } icon: {
                            Image(systemName: "clock").font(.caption)
                        }
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Button("Back up now", action: onBackUp)
                        .disabled(finderBusy)
                        .help(finderBusy ? Self.finderHelp : device.isReachable
                            ? "Back up this device now"
                            : "Not connected: the backup starts as soon as the device connects (for 15 minutes).")
                }
            }
        }
    }

    /// Status text, countdown of the 15-minute window and an inline Cancel, in place of the Next line.
    /// Ticks every second.
    private func pendingLine(_ pending: PendingBackup) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let phase = pending.phase(
                now: context.date, reachable: device.isReachable, needsTrust: device.issue == .needsTrust,
                jobRunning: job != nil, passcodeWaiting: job?.phase == .waitingForPasscode, finderInUse: finderBusy)
            HStack(spacing: 8) {
                oneLine(
                    PendingBackupText.status(phase: phase, kind: kind) ?? "Backing up…",
                    help: PendingBackupText.tooltip(kind: kind, deadline: pending.deadline))
                    .foregroundStyle(PendingBackupText.needsUser(phase) ? Color.orange : Color.secondary)
                Spacer(minLength: 4)
                Text(PendingBackupText.countdown(pending.remaining(now: context.date)))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                LinkButton(title: "Cancel", accessibilityLabel: "Cancel pending backup", action: onCancelPending)
            }
        }
    }

    /// Phone icon with this device's own badge. Re-evaluated every minute (midnight reset); while this
    /// device is backing up, the spinner arc is overlaid and turned by an animation timeline (nothing
    /// animates otherwise).
    private var deviceIcon: some View {
        let input = status ?? DeviceStatusInput(
            udid: device.udid, name: device.name, reachable: device.isReachable, lastBackup: device.lastBackup,
            isTablet: device.isTablet)
        let animated = input.job != nil && input.job?.phase != .waitingForPasscode
        func icon(at date: Date) -> some View {
            let state = DeviceIconState.make(input, fullDiskAccessDenied: fullDiskAccessDenied, now: date)
            return Image(nsImage: RowIconRenderer.image(
                tablet: device.isTablet, badge: state.badge, dimmed: state.dimmed, dark: colorScheme == .dark))
                .overlay { if animated && state.badge == .backingUp { SpinnerArc(color: colorScheme == .dark ? .white : .black) } }
                .frame(width: 28)
                .help(state.tooltip)
        }
        return Group {
            TimelineView(.periodic(from: .now, by: 60)) { context in icon(at: context.date) }
        }
    }

    /// A problem in a few plain words: wraps rather than being cut off. `help` adds details on hover.
    private func message(_ text: String, help: String? = nil) -> some View {
        Text(text)
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
            .help(help ?? "")
    }

    /// Every other status line is a single line; the full text is in the hover tooltip.
    private func oneLine(_ text: String, help: String? = nil) -> some View {
        Text(text)
            .font(.caption)
            .lineLimit(1)
            .truncationMode(.tail)
            .help(help ?? text)
    }

    @ViewBuilder
    private func backupProgress(_ job: BackupJob) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let fraction = job.fraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
                Button(action: onStop) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Stop backup")
                .accessibilityLabel("Stop backup")
            }
            oneLine(progressText(job))
                .foregroundStyle(job.phase == .waitingForPasscode ? Color.orange : Color.secondary)
        }
    }

    private func progressText(_ job: BackupJob) -> String {
        let text = ProgressText.text(job: job, deviceKind: kind)
        return job.phase == .transferring && job.fraction != nil ? "Backing up " + text : text
    }

    private var subtitle: String {
        var parts: [String] = []
        if let model = device.modelName { parts.append(model) }
        if let version = device.productVersion {
            parts.append((device.isTablet ? "iPadOS " : "iOS ") + version)
        }
        switch device.encryption {
        case .encrypted: parts.append("Encrypted")
        case .unencrypted: parts.append("Not encrypted")
        case .unknown: break
        }
        return parts.joined(separator: " · ")
    }

    private var statusIcons: some View {
        HStack(spacing: 8) {
            if !device.isReachable {
                Text("Not connected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(lastSeenText(now: Date()))
            }
            if let battery = device.battery {
                HStack(spacing: 2) {
                    if battery.isCharging { Image(systemName: "bolt.fill").foregroundStyle(.green) }
                    Image(systemName: Self.batterySymbol(battery.level))
                    Text("\(battery.level)%").font(.caption).monospacedDigit()
                }
                .help(battery.isCharging ? "Battery \(battery.level)%, charging" : "Battery \(battery.level)%")
            }
            if device.connections.contains(.usb) {
                Image(systemName: "cable.connector").help("Connected by USB")
            }
            if device.connections.contains(.wifi) {
                Image(systemName: "wifi").help("Reachable over Wi-Fi")
            }
        }
    }

    /// Finder (or another host) is syncing or restoring this device and the device is connected.
    private var finderBusy: Bool { device.finderInUse && device.isReachable }

    static let finderHelp = "Finder is syncing or restoring this iPhone"

    /// The device's issue as the row shows it: while Finder is using the device, a failed read (Trust, not
    /// responding: normal during a restore) is not shown.
    private var shownIssue: DeviceIssue? { finderBusy ? nil : device.issue }

    private var statusIsProblem: Bool {
        guard device.isReachable, let issue = shownIssue else { return false }
        if case .locked = issue { return false } // a locked phone can still back up
        return true
    }

    private func lastBackupLine(now: Date) -> String {
        LastBackupText.line(date: device.lastBackup, size: device.backupSize, now: now)
    }

    private func statusLine(now: Date) -> String {
        if !device.isReachable {
            return lastBackupLine(now: now)
        }
        if let issue = shownIssue {
            switch issue {
            case .needsTrust: return "Tap “Trust” on the \(kind) to allow this Mac"
            case .locked: return "Locked · \(lastBackupLine(now: now))"
            case .unreachable(let reason):
                let hint = device.connections == [.wifi] ? "Not responding over Wi-Fi (asleep?)" : "Not responding"
                return "\(hint) · \(reason)"
            }
        }
        var text = lastBackupLine(now: now)
        if device.connections == [.wifi], device.wifiSyncEnabled == false {
            text += " · Wi-Fi sync off"
        }
        return text
    }

    private var kind: String { device.isTablet ? "iPad" : "iPhone" }

    private func lastSeenText(now: Date) -> String {
        device.lastSeen.map { "Last seen " + RelativeTime.string(for: $0, now: now) } ?? "Not seen yet"
    }

    /// Longer explanation shown on hover for the one-line status.
    private var statusHelp: String? {
        guard device.isReachable, let issue = shownIssue else {
            if device.connections == [.wifi], device.wifiSyncEnabled == false {
                return "“Show this \(kind) when on Wi-Fi” is off in Finder."
            }
            return nil
        }
        switch issue {
        case .needsTrust: return "Tap “Trust” on the \(kind) and enter its passcode to allow this Mac."
        case .locked: return "The \(kind) is locked, so its status can't be read. A backup can still start; the \(kind) asks for its passcode on screen."
        case .unreachable: return nil
        }
    }

    private static func batterySymbol(_ level: Int) -> String {
        switch level {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }
}

/// Borderless, underlined text button in the normal label colour (inline "Cancel").
struct LinkButton: View {
    let title: String
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption)
                .underline()
                .foregroundStyle(.primary)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// The bright arc of the row's spinner, laid over the icon image (whose faint ring is already drawn).
/// Its angle is the wall-clock phase (`SpinnerClock`), redrawn every display frame by `TimelineView(.animation)`;
/// it exists only while the device is backing up.
struct SpinnerArc: View {
    let color: Color

    var body: some View {
        let scale = RowIconRenderer.size.width / SpinnerStyle.iconSize.width
        let radius = SpinnerStyle.radius * scale
        let height = SpinnerStyle.iconSize.height
        TimelineView(.animation) { context in
            Circle()
                .trim(from: 0, to: SpinnerStyle.arcSweep / 360)
                .stroke(color, style: StrokeStyle(lineWidth: SpinnerStyle.arcWidth * scale, lineCap: .round))
                // Circle trims start at 3 o'clock; the arc starts at 12 o'clock and turns clockwise.
                .rotationEffect(.degrees(-90 + SpinnerClock.angle(at: context.date)))
                .frame(width: radius * 2, height: radius * 2)
                .position(x: SpinnerStyle.center.x * scale, y: (height - SpinnerStyle.center.y) * scale)
        }
        .frame(width: RowIconRenderer.size.width, height: RowIconRenderer.size.height)
        .allowsHitTesting(false)
    }
}
