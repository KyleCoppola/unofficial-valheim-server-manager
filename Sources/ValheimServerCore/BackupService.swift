import CryptoKit
import Foundation

public struct BackupManifest: Equatable, Sendable, Codable {
    public var createdAt: Date
    public var worldName: String
    public var sha256: String
    public var tagged: String?
    public var databaseByteCount: Int64
}

public struct BackupRecord: Equatable, Sendable, Identifiable {
    public var folder: URL
    public var manifest: BackupManifest
    public var id: String { folder.path }
}

public enum BackupService {
    public static func snapshot(
        worldName: String,
        worldsLocal: URL,
        backupsRoot: URL,
        keepUnique: Int,
        tag: String? = nil,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> BackupRecord? {
        if let tag { try WorldPairValidator.validateName(tag) }
        try fileManager.createDirectory(at: backupsRoot, withIntermediateDirectories: true)
        try requireDirectory(backupsRoot, fileManager)
        let inspection = try WorldPairValidator.inspect(worldName: worldName, in: worldsLocal, fileManager: fileManager)
        let digest = try hashPair(inspection.pair)

        if tag == nil {
            let existing = try list(in: backupsRoot, fileManager: fileManager)
            for record in existing where record.manifest.worldName == worldName &&
                record.manifest.sha256 == digest && record.manifest.tagged == nil {
                // A corrupt or incomplete copy must never suppress a new backup.
                if let saved = try? WorldPairValidator.inspect(worldName: worldName, in: record.folder, fileManager: fileManager),
                   (try? hashPair(saved.pair)) == digest { return nil }
            }
        }

        let stamp = Self.stampFormatter.string(from: now)
        let unique = UUID().uuidString.prefix(8)
        let folderName = tag.map { "\($0)-\(stamp)-\(unique)" } ?? "\(stamp)-\(unique)"
        let folder = backupsRoot.appendingPathComponent(folderName)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
        try WorldImporter.copyPair(inspection.pair, to: folder, fileManager: fileManager)

        let copied = try WorldPairValidator.inspect(worldName: worldName, in: folder, fileManager: fileManager).pair
        guard try hashPair(copied) == digest else { throw WorldCopyError.changedDuringCopy }

        let manifest = BackupManifest(
            createdAt: now,
            worldName: worldName,
            sha256: digest,
            tagged: tag,
            databaseByteCount: inspection.pair.databaseByteCount
        )
        let manifestData = try JSONEncoder().encode(manifest)
        try manifestData.write(to: folder.appendingPathComponent("manifest.json"))

        if tag == nil {
            try retireOlderCopies(in: backupsRoot, worldName: worldName, newest: folder,
                                  keepUnique: keepUnique, fileManager: fileManager)
        }
        return BackupRecord(folder: folder, manifest: manifest)
    }

    public static func restore(
        worldName: String,
        from backup: URL,
        worldsLocal: URL,
        backupsRoot: URL,
        fileManager: FileManager = .default
    ) throws {
        try requireDirectory(backupsRoot, fileManager)
        let root = backupsRoot.resolvingSymlinksInPath().standardizedFileURL
        guard backup.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent() == root else {
            throw BackupError.invalidLocation
        }
        let manifest = try readManifest(in: backup, fileManager)
        guard manifest.worldName == worldName else { throw BackupError.wrongWorld }
        let pair = try WorldPairValidator.inspect(worldName: worldName, in: backup, fileManager: fileManager).pair
        guard try hashPair(pair) == manifest.sha256 else { throw BackupError.checksumMismatch }
        _ = try snapshot(
            worldName: worldName,
            worldsLocal: worldsLocal,
            backupsRoot: backupsRoot,
            keepUnique: 14,
            tag: "pre-restore",
            fileManager: fileManager
        )
        try WorldImporter.copyPair(pair, to: worldsLocal, fileManager: fileManager, replacingExisting: true, expectedDigest: manifest.sha256)
    }

    public static func list(in backupsRoot: URL, fileManager: FileManager = .default) throws -> [BackupRecord] {
        try requireDirectory(backupsRoot, fileManager)
        let urls = try fileManager.contentsOfDirectory(at: backupsRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        return urls.compactMap { folder -> BackupRecord? in
            guard folder.lastPathComponent != "Retired",
                  let manifest = try? readManifest(in: folder, fileManager) else { return nil }
            return BackupRecord(folder: folder, manifest: manifest)
        }
        .sorted { $0.manifest.createdAt > $1.manifest.createdAt }
    }

    private static func requireDirectory(_ url: URL, _ fm: FileManager) throws {
        guard try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw BackupError.invalidLocation
        }
    }

    private static func readManifest(in folder: URL, _ fm: FileManager) throws -> BackupManifest {
        try requireDirectory(folder, fm)
        let url = folder.appendingPathComponent("manifest.json")
        guard try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeRegular else {
            throw BackupError.invalidLocation
        }
        let manifest = try JSONDecoder().decode(BackupManifest.self, from: Data(contentsOf: url))
        try WorldPairValidator.validateName(manifest.worldName)
        return manifest
    }

    // Limit the active list per world. Never recursively delete backup folders.
    private static func retireOlderCopies(
        in backupsRoot: URL, worldName: String, newest: URL, keepUnique: Int, fileManager: FileManager
    ) throws {
        let older = try list(in: backupsRoot, fileManager: fileManager).filter {
            $0.folder.lastPathComponent != newest.lastPathComponent &&
            $0.manifest.worldName == worldName && $0.manifest.tagged == nil &&
            $0.folder.lastPathComponent.range(of: #"^\d{8}-\d{6}-[A-Fa-f0-9]{8}$"#, options: .regularExpression) != nil
        }
        let excess = older.dropFirst(max(1, keepUnique) - 1)
        guard !excess.isEmpty else { return }
        let retired = backupsRoot.appendingPathComponent("Retired", isDirectory: true)
        try fileManager.createDirectory(at: retired, withIntermediateDirectories: true)
        try requireDirectory(retired, fileManager)
        for record in excess {
            try fileManager.moveItem(at: record.folder, to: retired.appendingPathComponent(record.folder.lastPathComponent))
        }
    }

    public static func hashPair(_ pair: WorldPair) throws -> String {
        var hasher = SHA256()
        switch pair.storage {
        case .classicPair:
            hasher.update(data: try Data(contentsOf: pair.databaseURL))
            hasher.update(data: try Data(contentsOf: pair.metadataURL))
        case .chunkFolder:
            for file in try WorldPairValidator.worldFiles(at: pair.databaseURL) {
                hasher.update(data: Data(file.lastPathComponent.utf8))
                hasher.update(data: try Data(contentsOf: file))
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        return formatter
    }()
}

public enum BackupError: Error, LocalizedError {
    case invalidLocation, wrongWorld, checksumMismatch
    public var errorDescription: String? {
        switch self {
        case .invalidLocation: "Restore requires a backup directly inside this manager's backup folder."
        case .wrongWorld: "This backup belongs to a different world. Select that world before restoring."
        case .checksumMismatch: "Backup verification failed. The current world was not changed. Keep the backup for inspection and choose another verified copy."
        }
    }
}
