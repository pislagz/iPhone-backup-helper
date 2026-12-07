import Combine
import Foundation

/// The on-disk shape of `settings.json`.
struct SettingsFile: Codable, Equatable {
    var version = 1
    var devices: [String: DeviceSettings] = [:]
    var general = GeneralSettings()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        devices = (try? c.decodeIfPresent([String: DeviceSettings].self, forKey: .devices)) ?? [:]
        general = (try? c.decodeIfPresent(GeneralSettings.self, forKey: .general)) ?? GeneralSettings()
    }
}

/// Persists per-device and general settings as JSON in Application Support.
@MainActor
public final class SettingsStore: ObservableObject {
    @Published public private(set) var devices: [String: DeviceSettings]
    @Published public var general: GeneralSettings {
        didSet {
            guard general != oldValue else { return }
            save()
        }
    }

    public let fileURL: URL?
    private let clock: () -> Date

    nonisolated public static var defaultFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/iPhoneBackupHelper/settings.json")
    }

    /// `fileURL == nil` keeps everything in memory (tests, previews).
    public init(fileURL: URL? = SettingsStore.defaultFileURL, clock: @escaping () -> Date = { Date() }) {
        self.fileURL = fileURL
        self.clock = clock
        var file = fileURL.map(SettingsStore.load) ?? SettingsFile()
        // Devices already on automatic backups before `automaticSince` existed: anchor them now.
        var stamped = false
        for (udid, settings) in file.devices where settings.enabled && settings.automaticSince == nil {
            file.devices[udid]?.automaticSince = clock()
            stamped = true
        }
        devices = file.devices
        general = file.general
        if stamped { save() }
    }

    /// Settings of a device; defaults (automatic backups off) for devices never configured.
    public func settings(for udid: String) -> DeviceSettings {
        devices[udid] ?? DeviceSettings()
    }

    public func update(_ udid: String, _ settings: DeviceSettings) {
        var settings = settings
        settings.normalize()
        // Remember when automatic backups were switched on (anchor of the overdue count).
        if !settings.enabled {
            settings.automaticSince = nil
        } else if let old = devices[udid], old.enabled {
            settings.automaticSince = old.automaticSince ?? clock()
        } else {
            settings.automaticSince = clock()
        }
        guard devices[udid] != settings else { return }
        devices[udid] = settings
        save()
    }

    /// Drops the settings of a device (its backups on disk are not touched).
    public func forget(_ udid: String) {
        guard devices.removeValue(forKey: udid) != nil else { return }
        save()
    }

    // MARK: - Persistence

    static func load(_ url: URL) -> SettingsFile {
        guard let data = try? Data(contentsOf: url) else { return SettingsFile() }
        if let file = try? JSONDecoder().decode(SettingsFile.self, from: data) { return file }
        // Unreadable file: keep it for inspection instead of silently overwriting it.
        let aside = url.deletingLastPathComponent().appendingPathComponent("settings.corrupt.json")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: url, to: aside)
        return SettingsFile()
    }

    private func save() {
        guard let fileURL else { return }
        var file = SettingsFile()
        file.devices = devices
        file.general = general
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(file).write(to: fileURL, options: .atomic)
        } catch {
            AppLog.shared.log(.error, "settings", "could not save settings: \(error)")
        }
    }
}
