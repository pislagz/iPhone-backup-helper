import AppKit
import BackupCore
import SwiftUI

struct MenuContentView: View {
    enum Style { case popover, window }

    @ObservedObject var monitor: DeviceMonitor
    @ObservedObject var backups: BackupController
    @ObservedObject var scheduler: BackupScheduler
    var style: Style = .popover
    /// Overrides how Settings opens (the AppKit fallback window has no SwiftUI `openWindow`).
    var openSettings: (() -> Void)?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("iPhone Backup Helper")
                .font(.headline)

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
                        canStart: backups.canStart(device),
                        scheduleText: scheduler.statusText(for: device.udid),
                        onBackUp: { backups.start(device) },
                        onCancel: { backups.cancel(udid: device.udid) })
                    if device.id != monitor.devices.last?.id { Divider() }
                }
            }

            Divider()
            if style == .window {
                Text("Tip: this window also opens when you open the app again from Applications.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Settings…") {
                    if let openSettings { openSettings(); return }
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: SettingsWindow.id)
                }
                Button("Show Log") { LogViewer.reveal() }
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
                    .help(backups.isBusy ? "A backup is running: it will be cancelled cleanly first." : "Quit")
            }
        }
        .padding(12)
        .modifier(SizeModifier(style: style))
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

private struct Banner: View {
    let symbol: String
    let text: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct FullDiskAccessBanner: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Banner(
                symbol: "lock.shield.fill",
                text: "Full Disk Access is needed to read and write backups in the MobileSync folder.")
            Button("Open Privacy Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
            }
            Text("After enabling it, quit and reopen this app.")
                .font(.caption)
                .foregroundStyle(.secondary)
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
