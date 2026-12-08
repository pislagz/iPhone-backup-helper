import AppKit
import BackupCore
import ServiceManagement
import SwiftUI

private enum SidebarItem: Hashable {
    case general
    case device(String)
}

struct SettingsView: View {
    let model: AppModel
    @ObservedObject private var monitor: DeviceMonitor
    @ObservedObject private var store: SettingsStore
    @State private var selection: SidebarItem? = .general

    init(model: AppModel) {
        self.model = model
        _monitor = ObservedObject(wrappedValue: model.monitor)
        _store = ObservedObject(wrappedValue: model.settings)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label("General", systemImage: "gearshape").tag(SidebarItem.general)
                Section("Devices") {
                    ForEach(monitor.devices) { device in
                        Label(device.name, systemImage: device.isTablet ? "ipad" : "iphone")
                            .opacity(device.isReachable ? 1 : 0.6)
                            .tag(SidebarItem.device(device.udid))
                    }
                    if monitor.devices.isEmpty {
                        Text("No devices yet").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 200)
        } detail: {
            switch selection ?? .general {
            case .general:
                GeneralSettingsView(store: store, monitor: monitor, backups: model.backups)
            case .device(let udid):
                if let device = monitor.devices.first(where: { $0.udid == udid }) {
                    DeviceSettingsView(
                        device: device,
                        backups: model.backups, scheduler: model.scheduler, statusCenter: model.statusCenter,
                        settings: Binding(
                            get: { store.settings(for: udid) },
                            set: { store.update(udid, $0) }),
                        onForget: {
                            if monitor.forget(udid: udid) {
                                store.forget(udid)
                                model.backups.forgetHistory(udid: udid)
                                model.scheduler.forgetPending(udid: udid)
                                selection = .general
                            }
                        })
                } else {
                    Text("Device not found").foregroundStyle(.secondary)
                }
            }
        }
        .frame(minWidth: 720, minHeight: 560)
    }
}

// MARK: - General

private struct GeneralSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var monitor: DeviceMonitor
    @ObservedObject var backups: BackupController
    @State private var showAdvanced = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @ObservedObject private var iconStatus = MenuBarIconStatus.shared

    var body: some View {
        Form {
            if monitor.diskAccess == .denied {
                Section { FullDiskAccessBanner() }
            }
            Section("Startup") {
                Toggle("Launch at login", isOn: Binding(
                    get: { launchAtLogin },
                    set: { setLaunchAtLogin($0) }))
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.orange)
                }
                if SMAppService.mainApp.status == .requiresApproval {
                    Text("Approve “iPhone Backup Helper” in System Settings › General › Login Items.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Appearance") {
                Picker("App mode", selection: $store.general.appMode) {
                    Text("Menu bar (default)").tag(AppMode.menuBar)
                    Text("Windows (no menu-bar icon)").tag(AppMode.windows)
                }
                if store.general.appMode == .menuBar && iconStatus.hidden {
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(HiddenIconNotice.settingsWarning).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(HiddenIconNotice.switchButton) { store.general.appMode = .windows }
                    }
                }
                Text(HiddenIconNotice.windowsModeFootnote)
                    .font(.caption).foregroundStyle(.secondary)
                Text(store.general.appMode == .menuBar
                    ? "Click the menu-bar icon for the device list; right-click it for Settings and Quit. Opening the app from Applications shows Settings. If the notch hides the icon, use Windows mode."
                    : "No menu-bar icon. The Dock icon stays; opening the app or clicking the Dock icon shows the device window. Closing windows keeps the app (and its backups) running; quit with Settings › General › Quit, ⌘Q or the Dock menu.")
                    .font(.caption).foregroundStyle(.secondary)
                // Windows mode always has a Dock icon: show the switch as on and locked; the stored
                // menu-bar preference (off by default) is kept for when the user switches back.
                Toggle("Show icon in Dock", isOn: Binding(
                    get: { store.general.appMode == .windows || store.general.showDockIcon },
                    set: { if store.general.appMode != .windows { store.general.showDockIcon = $0 } }))
                    .disabled(store.general.appMode == .windows)
                Text(store.general.appMode == .windows
                    ? "Always on in Windows mode."
                    : "Off: the Dock icon only appears while the Settings window is open.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Backup windows") {
                Toggle("Keep the Mac awake during backup windows (when on power)", isOn: $store.general.keepAwakeDuringWindows)
                Text("While a device with automatic backups is inside its time window and not yet backed up, and the Mac is on AC power, the Mac won't go to sleep by itself, so the backup can run with the screen off or locked (you stay logged in). Closing the lid of a MacBook still puts it to sleep unless an external display is connected; that can't be prevented. On battery power the Mac sleeps as usual.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Reminders and notifications") {
                Toggle(
                    "Show a reminder under the menu-bar icon when your iPhone needs its passcode to start a backup",
                    isOn: $store.general.showPasscodeReminder)
                Text("A one-line message under the icon, for example “Enter the passcode on your iPhone to start the scheduled backup”. It also covers “Tap Trust” and “Backup won't start until you charge your iPhone”. Click it to open the device list.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("You only get a macOS notification when something needs your action: the Mac's disk is full, or Full Disk Access is missing.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                // A plain button instead of DisclosureGroup: inside a grouped Form on macOS the
                // DisclosureGroup header did not react to clicks.
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { showAdvanced.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(showAdvanced ? 90 : 0))
                        Text("Advanced")
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showAdvanced { AdvancedInfoView() }
            }
            Section {
                Button("Quit iPhone Backup Helper") { NSApplication.shared.terminate(nil) }
                    .help(backups.isBusy ? "A backup is running: it will be cancelled cleanly first." : "Quit")
                Text("Stops the app and its schedules. A running backup is cancelled cleanly first (partial files removed), which can take a few seconds.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            monitor.recheckBackupFolders()
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        loginError = nil
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = "Could not change the login item: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

// MARK: - Device

private struct DeviceSettingsView: View {
    let device: DeviceState
    @ObservedObject var backups: BackupController
    @ObservedObject var scheduler: BackupScheduler
    @ObservedObject var statusCenter: MenuBarStatusCenter
    @Binding var settings: DeviceSettings
    let onForget: () -> Void
    @State private var confirmForget = false

    private static let weekdays: [(number: Int, name: String)] = [
        (2, "Mon"), (3, "Tue"), (4, "Wed"), (5, "Thu"), (6, "Fri"), (7, "Sat"), (1, "Sun"),
    ]

    var body: some View {
        Form {
            // Summary card: the popover's device row (same view, same state, same backup).
            Section {
                LiveDeviceRow(device: device, backups: backups, scheduler: scheduler, statusCenter: statusCenter)
                    .padding(.vertical, 4)
            }

            Section {
                Toggle("Back up automatically", isOn: $settings.enabled)
                Text("The iPhone will ask for its passcode on its screen when the backup starts.")
                    .font(.caption).foregroundStyle(.secondary)
                if !settings.enabled {
                    Text("Automatic backups are off, so the schedule and conditions below don't apply. You can still use Back up now.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("Schedule") {
                Picker("Frequency", selection: $settings.frequency) {
                    Text("Daily").tag(DeviceSettings.FrequencyKind.daily)
                    Text("Every N hours").tag(DeviceSettings.FrequencyKind.everyHours)
                    Text("Weekly, on selected days").tag(DeviceSettings.FrequencyKind.weekly)
                }
                if settings.frequency == .everyHours {
                    Stepper("Every \(settings.everyHours) h", value: $settings.everyHours, in: 1...168)
                }
                if settings.frequency == .weekly {
                    HStack {
                        ForEach(Self.weekdays, id: \.number) { day in
                            Toggle(day.name, isOn: dayBinding(day.number)).toggleStyle(.button)
                        }
                    }
                }
                Toggle("Only start inside a time window", isOn: $settings.windowEnabled)
                if settings.windowEnabled {
                    DatePicker("From", selection: minuteBinding($settings.windowStartMinute), displayedComponents: .hourAndMinute)
                    DatePicker("To", selection: minuteBinding($settings.windowEndMinute), displayedComponents: .hourAndMinute)
                    if settings.windowEndMinute <= settings.windowStartMinute {
                        Text(settings.windowEndMinute == settings.windowStartMinute
                             ? "Same start and end: the whole day."
                             : "The window runs past midnight into the next day.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Stepper(
                    settings.minIntervalHours == 0 ? "Minimum time since last backup: none"
                        : "Minimum time since last backup: \(settings.minIntervalHours) h",
                    value: $settings.minIntervalHours, in: 0...720)
                Text("Backups made in Finder count too.").font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!settings.enabled)

            Section("Conditions") {
                Picker("Connection", selection: $settings.connectionPolicy) {
                    Text("USB only").tag(DeviceSettings.ConnectionPolicy.usbOnly)
                    Text("USB or Wi-Fi").tag(DeviceSettings.ConnectionPolicy.usbOrWiFi)
                }
                HStack {
                    Toggle("Don't start a backup when the iPhone's battery is below", isOn: $settings.batteryLimitEnabled)
                    Picker("Battery limit", selection: $settings.minBatteryPercent) {
                        ForEach(DeviceSettings.batteryLimitOptions, id: \.self) { Text("\($0)%").tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!settings.batteryLimitEnabled)
                }
                Toggle("Ignore the battery level while charging", isOn: $settings.ignoreBatteryIfCharging)
                    .disabled(!settings.batteryLimitEnabled)
                Toggle("Only when this Mac is on AC power", isOn: $settings.requireACPower)
                Stepper(
                    settings.minFreeDiskGB == 0 ? "Free space on this Mac: no minimum" : "Free space on this Mac: at least \(settings.minFreeDiskGB) GB",
                    value: $settings.minFreeDiskGB, in: 0...2_000, step: 5)
                    .help("Backups wait while the Mac's backup disk has less free space than this.")
                Text("Backups wait while the Mac's backup disk has less free space than this.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!settings.enabled)

            Section("Passcode and retries") {
                Stepper(
                    "Wait for the passcode: \(Int(settings.passcodeWaitSeconds / 60)) min",
                    value: passcodeMinutes, in: 1...60)
                Stepper(
                    "Retry after a failed attempt: \(settings.retryIntervalMinutes) min",
                    value: $settings.retryIntervalMinutes, in: 1...DeviceSettings.maxRetryIntervalMinutes)
                    .disabled(!settings.enabled)
                Text("Retries continue while the backup is still due: inside the time window, until one succeeds.").font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Button("Forget this device…", role: .destructive) { confirmForget = true }
                    .disabled(device.isReachable)
                    .help(device.isReachable ? "Disconnect the device first." : "Removes the device and its settings from this app.")
                Text("Existing backups in the MobileSync folder are not deleted.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Forget “\(device.name)”?", isPresented: $confirmForget) {
            Button("Forget", role: .destructive, action: onForget)
        } message: {
            Text("Its settings are removed. Backups on disk stay where they are.")
        }
    }

    private var passcodeMinutes: Binding<Int> {
        Binding(
            get: { max(1, Int((settings.passcodeWaitSeconds / 60).rounded())) },
            set: { settings.passcodeWaitSeconds = TimeInterval($0 * 60) })
    }

    private func dayBinding(_ weekday: Int) -> Binding<Bool> {
        Binding(
            get: { settings.weeklyDays.contains(weekday) },
            set: { on in
                if on { settings.weeklyDays.insert(weekday) } else { settings.weeklyDays.remove(weekday) }
            })
    }

    /// Minute-of-day <-> a Date on a fixed reference day (only hour and minute are shown).
    private func minuteBinding(_ minute: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                var c = DateComponents(year: 2001, month: 1, day: 1)
                c.hour = minute.wrappedValue / 60
                c.minute = minute.wrappedValue % 60
                return Calendar.current.date(from: c) ?? Date()
            },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                minute.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            })
    }
}

// MARK: - Advanced

private struct AdvancedInfoView: View {
    private var settingsFolder: URL { SettingsStore.defaultFileURL.deletingLastPathComponent() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Log").font(.headline)
            HStack {
                Button("Show Log") { LogViewer.reveal() }
                Text("Reveals the log file in Finder (~/Library/Logs/iPhoneBackupHelper/). It contains no passwords.")
                    .foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.tail)
            }
            Text("Uninstall").font(.headline).padding(.top, 4)
            VStack(alignment: .leading, spacing: 4) {
                Text("1. Quit the app: Settings › General › Quit iPhone Backup Helper (or right-click the menu-bar icon › Quit; ⌘Q in Windows mode).")
                Text("2. Remove it from Login Items: System Settings › General › Login Items (or turn off “Launch at login” above before quitting).")
                Text("3. Delete “iPhone Backup Helper.app” from /Applications.")
                Text("4. Optional, delete its settings and logs:")
                Text("• ~/Library/Application Support/iPhoneBackupHelper/ (settings.json, devices.json, state.json)")
                    .padding(.leading, 12).textSelection(.enabled)
                Text("• ~/Library/Logs/iPhoneBackupHelper/")
                    .padding(.leading, 12).textSelection(.enabled)
                Text("5. Remove it from System Settings › Privacy & Security › Full Disk Access (select it, press −).")
            }
            .fixedSize(horizontal: false, vertical: true)
            Text("Your backups are Finder's and stay in ~/Library/Application Support/MobileSync/Backup. Uninstalling this app does not delete them — manage them in Finder › Manage Backups.")
                .fontWeight(.semibold)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Show settings folder in Finder") {
                    try? FileManager.default.createDirectory(at: settingsFolder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(settingsFolder)
                }
                Button("Show backups folder in Finder") {
                    let root = BackupFolder.defaultRoot
                    // Missing folder (no backup yet): open the nearest parent instead of failing silently.
                    NSWorkspace.shared.open(FileManager.default.fileExists(atPath: root.path)
                        ? root : root.deletingLastPathComponent())
                }
            }
        }
        .font(.callout)
        .padding(.top, 4)
    }
}
