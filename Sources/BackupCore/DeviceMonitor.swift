import Combine
import Foundation
import os

/// Watches usbmuxd (USB + Wi-Fi), reads device details/battery periodically and
/// publishes `DeviceState`s for the UI.
@MainActor
public final class DeviceMonitor: ObservableObject {
    @Published public private(set) var devices: [DeviceState] = []
    /// false while usbmuxd cannot be reached.
    @Published public private(set) var usbmuxAvailable = true
    @Published public private(set) var diskAccess: FullDiskAccess.Status = .unknown

    private static let log = Logger(subsystem: "io.github.pislagz.iphonebackuphelper", category: "monitor")

    private let backend: DeviceBackend
    private let store: KnownDeviceStore?
    private let backupFolder: BackupFolder
    private let clock: @Sendable () -> Date
    private let pollInterval: TimeInterval
    private let folderInterval: TimeInterval

    private var registry: DeviceRegistry
    private var finderGuard: FinderGuard
    private var loop: Task<Void, Never>?
    private var nextFolderCheck = Date.distantPast
    private var sizesStale = true
    private var sizeTask: Task<Void, Never>?
    /// Last seen top-level modification stamp of each device's backup folder.
    private var folderStamps: [String: BackupFolder.Stamp] = [:]
    private var pendingSizes: Set<String> = []

    /// Called (main actor) whenever a device's backup folder is found missing.
    public var onBackupFolderMissing: ((String) -> Void)?

    /// Whether this app is backing up the device right now (set by the app). Our own backup must never be
    /// taken for Finder: probe results of a device we are backing up don't feed the Finder guard.
    public var isBackupRunning: ((String) -> Bool)?

    public init(
        backend: DeviceBackend = NativeDeviceBackend(),
        store: KnownDeviceStore? = KnownDeviceStore(),
        backupFolder: BackupFolder = BackupFolder(),
        pollInterval: TimeInterval = 2,
        folderInterval: TimeInterval = 600,
        finderGuard: FinderGuard = FinderGuard(),
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.finderGuard = finderGuard
        self.backend = backend
        self.store = store
        self.backupFolder = backupFolder
        self.pollInterval = pollInterval
        self.folderInterval = folderInterval
        self.clock = clock
        self.registry = DeviceRegistry(known: store?.load() ?? [])
        self.devices = registry.states()
    }

    public func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.tick()
                let nanos = UInt64(self.pollInterval * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
            }
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
    }

    /// A backup start found the device's sync lock held by someone else (Finder, AMPDevicesAgent ...):
    /// leave the device alone for the cooldown (`FinderGuard`).
    public func reportSyncLockBusy(udid: String) {
        logGuard(finderGuard.syncLockBusy(udid, now: clock()))
        publish()
    }

    private func logGuard(_ events: [FinderGuard.Event]) {
        for event in events { AppLog.shared.log(.info, "finder-guard", event.logText) }
    }

    /// Removes a device that is not connected from the known list (its backups are not touched).
    @discardableResult
    public func forget(udid: String) -> Bool {
        guard registry.forget(udid) else { return false }
        finderGuard.forget(udid)
        save()
        publish()
        return true
    }

    /// Re-reads the device list and every present device's details now (after wake from sleep, when the
    /// list we hold is from before the sleep). Returns when the list has been refreshed; the detail
    /// reads finish a little later.
    public func refreshNow() async {
        registry.requestReprobe(now: clock())
        await tick()
    }

    /// Re-read backup dates and Full Disk Access status on the next tick, and recompute every size
    /// (after a backup finished).
    public func refreshBackupFolderSoon() {
        nextFolderCheck = .distantPast
        sizesStale = true
    }

    /// Cheap re-check of every backup folder (exists? changed?) and of Full Disk Access on the next tick.
    /// Called when the popover, the device window or Settings opens; sizes are recomputed only for folders
    /// whose modification stamp changed.
    public func recheckBackupFolders() {
        nextFolderCheck = .distantPast
    }

    // MARK: - One polling step

    func tick() async {
        let now = clock()
        var persist = false

        do {
            let present = try await backend.listDevices()
            usbmuxAvailable = true
            persist = registry.applyConnections(present, now: now)
            logGuard(finderGuard.observePresence(Set(present.map(\.udid)), now: now))
        } catch {
            if usbmuxAvailable { Self.log.error("usbmuxd unavailable: \(String(describing: error))") }
            usbmuxAvailable = false
            persist = registry.applyConnections([], now: now)
        }

        logGuard(finderGuard.expire(now: now))

        // A device Finder is using (or that has just reappeared) gets no lockdown read at all; it is
        // read as soon as the guard ends.
        for udid in registry.udidsDueForProbe(now: now) where !finderGuard.blocksContact(udid, now: now) {
            let generation = registry.markProbing(udid)
            let backend = self.backend
            Task { [weak self] in
                let result = await backend.readDetails(udid: udid)
                self?.finishProbe(udid: udid, result: result, generation: generation)
            }
        }

        if now >= nextFolderCheck {
            nextFolderCheck = now.addingTimeInterval(folderInterval)
            await refreshBackupFolder()
        }

        if persist { save() }
        publish()
    }

    private func finishProbe(udid: String, result: DeviceReadResult, generation: Int) {
        let changed = registry.applyRead(udid: udid, result: result, now: clock(), generation: generation)
        if isBackupRunning?(udid) != true {
            let outcome: FinderGuard.ProbeOutcome
            switch result {
            case .success(let details): outcome = .ok(activated: details.isActivated)
            case .failure(.needsTrust): outcome = .trustLost
            case .failure: outcome = .other
            }
            logGuard(finderGuard.observeProbe(udid, outcome, now: clock()))
        }
        if changed != nil { save() }
        publish()
    }

    private func refreshBackupFolder() async {
        let udids = registry.allUDIDs
        let folder = backupFolder
        let (access, probes) = await withCheckedContinuation { (continuation: CheckedContinuation<(FullDiskAccess.Status, [String: BackupFolder.Probe]), Never>) in
            DispatchQueue.global(qos: .utility).async {
                var probes: [String: BackupFolder.Probe] = [:]
                for udid in udids { probes[udid] = folder.probe(udid: udid) }
                continuation.resume(returning: (folder.accessStatus(), probes))
            }
        }
        diskAccess = access
        var changed = false
        for udid in udids {
            switch probes[udid] ?? .unreadable {
            case .unreadable:
                break // can't tell (no Full Disk Access ...): keep what we show
            case .missing:
                // The folder is the source of truth: deleted in Finder › Manage Backups -> "never".
                folderStamps[udid] = nil
                pendingSizes.remove(udid)
                if registry.clearBackup(udid: udid) {
                    Self.log.info("backup folder of \(udid.prefix(8), privacy: .public) is gone: cleared last backup and size")
                    changed = true
                }
                onBackupFolderMissing?(udid)
            case .present(let stamp, let lastBackup):
                if registry.applyLastBackup(udid: udid, date: lastBackup) { changed = true }
                // The (expensive) size is only recomputed when the folder's top level changed.
                if folderStamps[udid] != stamp {
                    folderStamps[udid] = stamp
                    pendingSizes.insert(udid)
                }
            }
        }
        if sizesStale {
            sizesStale = false
            pendingSizes.formUnion(probes.filter { $0.value != .missing && $0.value != .unreadable }.keys)
        }
        if changed { save(); publish() }
        if !pendingSizes.isEmpty, sizeTask == nil { startSizeRefresh() }
    }

    /// Folder sizes can take a while on big backups: compute them off the main actor, outside the poll loop.
    private func startSizeRefresh() {
        let udids = pendingSizes.sorted()
        pendingSizes = []
        let folder = backupFolder
        sizeTask = Task { [weak self] in
            let sizes = await withCheckedContinuation { (continuation: CheckedContinuation<[String: Int64], Never>) in
                DispatchQueue.global(qos: .utility).async {
                    var sizes: [String: Int64] = [:]
                    for udid in udids { if let size = folder.sizeOnDisk(udid: udid) { sizes[udid] = size } }
                    continuation.resume(returning: sizes)
                }
            }
            guard let self else { return }
            var changed = false
            for (udid, size) in sizes where self.registry.applyBackupSize(udid: udid, size: size) { changed = true }
            self.sizeTask = nil
            if changed { self.save(); self.publish() }
            if !self.pendingSizes.isEmpty { self.nextFolderCheck = .distantPast } // something changed meanwhile
        }
    }

    private func save() {
        guard let store else { return }
        do { try store.save(registry.knownDevices()) } catch {
            Self.log.error("could not save known devices: \(String(describing: error))")
        }
    }

    private func publish() {
        let now = clock()
        let states = registry.states().map { state -> DeviceState in
            var state = state
            state.finderInUse = finderGuard.isActive(state.udid, now: now)
            state.settling = state.isReachable && finderGuard.isSettling(state.udid, now: now)
            return state
        }
        if states != devices { devices = states }
    }
}
