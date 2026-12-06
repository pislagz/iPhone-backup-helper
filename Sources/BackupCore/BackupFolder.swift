import Foundation

/// Reads Finder/iTunes-style backups from `~/Library/Application Support/MobileSync/Backup`.
public struct BackupFolder: Sendable {
    public let root: URL

    public init(root: URL = BackupFolder.defaultRoot) {
        self.root = root
    }

    public static var defaultRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MobileSync/Backup", isDirectory: true)
    }

    public func directory(for udid: String) -> URL {
        root.appendingPathComponent(udid, isDirectory: true)
    }

    /// Last successful backup of `udid`, whoever made it (so Finder backups count).
    public func lastBackupDate(udid: String) -> Date? {
        let dir = directory(for: udid)
        let info = try? Data(contentsOf: dir.appendingPathComponent("Info.plist"))
        let status = try? Data(contentsOf: dir.appendingPathComponent("Status.plist"))
        return BackupMetadata.lastBackupDate(infoPlist: info, statusPlist: status)
    }

    /// What a device's backup folder looks like right now (cheap: a few stats and one small plist read).
    public enum Probe: Equatable, Sendable {
        /// The folder does not exist (never backed up, or deleted in Finder › Manage Backups).
        case missing
        /// Cannot tell (no Full Disk Access, I/O error): keep whatever is cached.
        case unreadable
        /// `stamp` changes whenever the folder's top level changes (a backup wrote Status.plist ...);
        /// `lastBackup` comes from Status.plist/Info.plist.
        case present(stamp: Stamp, lastBackup: Date?)
    }

    /// Modification times of the folder and of the plists a backup rewrites.
    public struct Stamp: Equatable, Sendable {
        var folder: Date?
        var status: Date?
        var info: Date?
    }

    public func probe(udid: String) -> Probe {
        let dir = directory(for: udid)
        let fm = FileManager.default
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try fm.attributesOfItem(atPath: dir.path)
        } catch {
            return FullDiskAccess.classify(error as NSError) == .missing ? .missing : .unreadable
        }
        guard attributes[.type] as? FileAttributeType == .typeDirectory else { return .missing }
        func modified(_ name: String) -> Date? {
            (try? fm.attributesOfItem(atPath: dir.appendingPathComponent(name).path))?[.modificationDate] as? Date
        }
        let stamp = Stamp(
            folder: attributes[.modificationDate] as? Date, status: modified("Status.plist"), info: modified("Info.plist"))
        return .present(stamp: stamp, lastBackup: lastBackupDate(udid: udid))
    }

    /// Space the backup of `udid` occupies on disk (allocated size, so it matches Finder), or nil when the
    /// folder is missing or unreadable (e.g. no Full Disk Access). Symlinks are counted as themselves and
    /// never followed. Blocking: call from a background queue.
    public func sizeOnDisk(udid: String) -> Int64? {
        Self.allocatedSize(of: directory(for: udid))
    }

    static func allocatedSize(of directory: URL) -> Int64? {
        let fm = FileManager.default
        guard (try? fm.contentsOfDirectory(atPath: directory.path)) != nil else { return nil }
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isSymbolicLinkKey, .isRegularFileKey]
        guard let walker = fm.enumerator(
            at: directory, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
        else { return nil }
        var total: Int64 = 0
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true { continue }
            guard values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }

    public func accessStatus() -> FullDiskAccess.Status {
        FullDiskAccess.status(backupRoot: root)
    }
}

public enum BackupMetadata {
    /// Date of the last *successful* backup.
    ///
    /// `Status.plist` is the source of truth: the device writes `SnapshotState` = "finished" and
    /// "Date" only when a backup completed. `Info.plist` ("Last Backup Date") is written by
    /// Finder/idevicebackup2 at the *start* of a backup, so it must not count as success.
    /// - Status.plist readable and finished (with a date) → that date.
    /// - Status.plist readable but not finished (failed/in-progress backup) → nil.
    /// - Status.plist missing/unreadable (or finished without a date) → Info.plist's date, if any.
    public static func lastBackupDate(infoPlist: Data?, statusPlist: Data?) -> Date? {
        if let status = dictionary(statusPlist) {
            if status["SnapshotState"] as? String == "finished" {
                if let date = status["Date"] as? Date { return date }
            } else {
                return nil
            }
        }
        return dictionary(infoPlist)?["Last Backup Date"] as? Date
    }

    /// True when Status.plist says the snapshot is complete.
    public static func isFinished(statusPlist: Data?) -> Bool {
        dictionary(statusPlist)?["SnapshotState"] as? String == "finished"
    }

    static func dictionary(_ data: Data?) -> [String: Any]? {
        guard let data else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }
}

/// Detects whether the app may read the TCC-protected MobileSync folder.
public enum FullDiskAccess {
    public enum Status: Equatable, Sendable {
        case granted
        case denied
        /// Cannot tell (no backup folder yet and no other protected folder to probe).
        case unknown
    }

    public enum ProbeOutcome: Equatable, Sendable {
        case readable
        case denied
        case missing
        case other
    }

    /// Lists a directory and classifies the result.
    public typealias DirectoryProbe = @Sendable (URL) -> ProbeOutcome

    public static func status(
        backupRoot: URL,
        probe: DirectoryProbe = liveProbe,
        fallbackProbeURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Safari", isDirectory: true)
    ) -> Status {
        switch probe(backupRoot) {
        case .readable: return .granted
        case .denied: return .denied
        case .missing, .other:
            // No backups yet: use another TCC-protected folder that always exists as an indicator.
            switch probe(fallbackProbeURL) {
            case .readable: return .granted
            case .denied: return .denied
            case .missing, .other: return .unknown
            }
        }
    }

    public static let liveProbe: DirectoryProbe = { url in
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: url.path)
            return .readable
        } catch {
            return classify(error as NSError)
        }
    }

    public static func classify(_ error: NSError) -> ProbeOutcome {
        let posix: Int32? = {
            if error.domain == NSPOSIXErrorDomain { return Int32(error.code) }
            if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain {
                return Int32(underlying.code)
            }
            return nil
        }()
        if error.domain == NSCocoaErrorDomain {
            switch error.code {
            case NSFileReadNoPermissionError: return .denied
            case NSFileReadNoSuchFileError, NSFileNoSuchFileError: return .missing
            default: break
            }
        }
        guard let code = posix else { return .other }
        if code == EPERM || code == EACCES { return .denied }
        if code == ENOENT { return .missing }
        return .other
    }
}
