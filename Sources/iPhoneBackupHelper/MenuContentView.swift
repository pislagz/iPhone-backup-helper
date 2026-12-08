import AppKit
import BackupCore
import SwiftUI

struct MenuContentView: View {
    enum Style { case popover, window }

    @ObservedObject var monitor: DeviceMonitor
    @ObservedObject var backups: BackupController
    @ObservedObject var scheduler: BackupScheduler
    @ObservedObject var statusCenter: MenuBarStatusCenter
    var style: Style = .popover
    var openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("iPhone Backup Helper")
                        .font(.headline)
                    Spacer(minLength: 8)
                    GearButton { openSettings() }
                }
                if let summary = statusCenter.snapshot.panelSummary(deviceCount: monitor.devices.count) {
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(statusCenter.snapshot.icon == .attention ? Color.orange : Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(summary)
                }
            }

            if !monitor.usbmuxAvailable {
                Banner(
                    symbol: "exclamationmark.triangle.fill",
                    text: "Can't reach the system's device service (usbmuxd).")
            }

            if monitor.diskAccess == .denied {
                FullDiskAccessBanner()
            }

            if monitor.devices.isEmpty {
                Text("No iPhone or iPad found.\nConnect one with a cable, or turn on “Show this iPhone when on Wi-Fi” in Finder.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(monitor.devices) { device in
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
                    if device.id != monitor.devices.last?.id { Divider() }
                }
            }
        }
        .padding(12)
        .modifier(SizeModifier(style: style))
        .onAppear { monitor.recheckBackupFolders() }
    }
}

/// Borderless gear that opens Settings; tints on hover like other borderless icon buttons.
private struct GearButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "gearshape")
                .font(.system(size: 15))
                .foregroundStyle(hovering ? Color.primary : Color.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Settings…")
        .accessibilityLabel("Settings…")
    }
}

private struct SizeModifier: ViewModifier {
    let style: MenuContentView.Style

    func body(content: Content) -> some View {
        switch style {
        case .popover:
            content.frame(width: 340)
        case .window:
            ScrollView {
                content.frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(minWidth: 340, minHeight: 300)
        }
    }
}

enum LogViewer {
    /// Reveals the rolling log file in Finder (a local file, nothing is uploaded).
    static func reveal() {
        let log = AppLog.shared
        log.flush()
        if FileManager.default.fileExists(atPath: log.logFileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([log.logFileURL])
        } else {
            try? FileManager.default.createDirectory(at: log.directory, withIntermediateDirectories: true)
            NSWorkspace.shared.open(log.directory)
        }
    }
}
