import Combine
import Foundation

/// Gathers the live state (devices, running backups, scheduler, settings) into a `MenuBarSnapshot`
/// whenever something changes. All decisions are in `MenuBarStatus`; this only wires inputs.
@MainActor
public final class MenuBarStatusCenter: ObservableObject {
    @Published public private(set) var snapshot = MenuBarSnapshot.empty
    /// Per-device inputs of the last computation (the device rows derive their own icon from these).
    @Published public private(set) var inputs: [String: DeviceStatusInput] = [:]
    @Published public private(set) var fullDiskAccessDenied = false

    private let monitor: DeviceMonitor
    private let backups: BackupController
    private let scheduler: BackupScheduler
    private let settings: SettingsStore
    private let clock: () -> Date
    private var cancellables: Set<AnyCancellable> = []
    private var pending = false

    public init(
        monitor: DeviceMonitor, backups: BackupController, scheduler: BackupScheduler,
        settings: SettingsStore, clock: @escaping () -> Date = { Date() }
    ) {
        self.monitor = monitor
        self.backups = backups
        self.scheduler = scheduler
        self.settings = settings
        self.clock = clock
        let triggers: [AnyPublisher<Void, Never>] = [
            monitor.$devices.map { _ in }.eraseToAnyPublisher(),
            monitor.$diskAccess.map { _ in }.eraseToAnyPublisher(),
            backups.$jobs.map { _ in }.eraseToAnyPublisher(),
            backups.$results.map { _ in }.eraseToAnyPublisher(),
            scheduler.$decisions.map { _ in }.eraseToAnyPublisher(),
            scheduler.$overdue.map { _ in }.eraseToAnyPublisher(),
            scheduler.$dayStatus.map { _ in }.eraseToAnyPublisher(),
            scheduler.$pending.map { _ in }.eraseToAnyPublisher(),
            scheduler.$blocks.map { _ in }.eraseToAnyPublisher(),
            scheduler.$evaluations.map { _ in }.eraseToAnyPublisher(),
            settings.$devices.map { _ in }.eraseToAnyPublisher(),
        ]
        for trigger in triggers {
            // @Published fires before the value is stored: recompute one turn later (and coalesce).
            trigger.sink { [weak self] in self?.scheduleRecompute() }.store(in: &cancellables)
        }
    }

    private func scheduleRecompute() {
        guard !pending else { return }
        pending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pending = false
            self.recompute()
        }
    }

    public func recompute() {
        let now = clock()
        let inputs = monitor.devices.map { device -> DeviceStatusInput in
            let deviceSettings = self.settings.settings(for: device.udid)
            var last = device.lastBackup
            if let ours = backups.lastSuccess(for: device.udid) { last = max(last ?? .distantPast, ours) }
            return DeviceStatusInput(
                udid: device.udid, name: device.name, automatic: deviceSettings.enabled,
                reachable: device.isReachable, issue: device.issue, job: backups.jobs[device.udid],
                overdue: scheduler.overdue[device.udid], day: scheduler.dayStatus[device.udid],
                block: scheduler.blocks[device.udid], waitReason: scheduler.decisions[device.udid]?.reason,
                result: backups.results[device.udid], lastBackup: last, isTablet: device.isTablet,
                pending: scheduler.pending[device.udid] != nil, finderInUse: device.finderInUse)
        }
        let new = MenuBarStatus.make(
            devices: inputs, fullDiskAccessDenied: monitor.diskAccess == .denied, now: now)
        if new != snapshot { snapshot = new }
        let byUDID = Dictionary(inputs.map { ($0.udid, $0) }, uniquingKeysWith: { $1 })
        if byUDID != self.inputs { self.inputs = byUDID }
        let denied = monitor.diskAccess == .denied
        if denied != fullDiskAccessDenied { fullDiskAccessDenied = denied }
    }
}
