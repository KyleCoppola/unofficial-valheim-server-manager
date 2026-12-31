import Foundation

public struct ImportResult: Equatable, Sendable {
    public var config: ServerConfig
    public var inspection: WorldPairInspection
    public var metadata: WorldMetadata
    public var permissions: PermissionLists
    public var archivedPre10: Bool
}

public enum WorldImporter {
    public static func importLegacyServer(
        from serverFolder: URL,
        into paths: ManagerPaths,
        fileManager: FileManager = .default
    ) throws -> ImportResult {
        try paths.ensureDirectories()

        let scriptURL = serverFolder.appendingPathComponent("start_headless_server.bat")
        let script = try String(contentsOf: scriptURL, encoding: .utf8)
        var config = try LaunchArguments.parseStartScript(script)

        let worldsFolder = serverFolder.appendingPathComponent("worlds_local")
        let inspection = try WorldPairValidator.inspect(
            worldName: config.identity.worldName,
            in: worldsFolder
        )
        let metadata = try WorldMetadataReader.read(from: inspection.pair.metadataURL)
        if config.world.keys.isEmpty {
            config.world.keys = metadata.keys
        }

        let permissions = (try? PermissionLists.load(from: serverFolder)) ?? PermissionLists()

        let archivedPre10 = try archiveIfNeeded(
            pair: inspection.pair,
            destination: paths.pre10Archive,
            fileManager: fileManager
        )
        try copyPair(inspection.pair, to: paths.worldsLocal, fileManager: fileManager)

        config.network.saveDirectory = paths.saves.path
        config.network.crossplay = true
        _ = try config.validated()

        return ImportResult(
            config: config,
            inspection: inspection,
            metadata: metadata,
            permissions: permissions,
            archivedPre10: archivedPre10
        )
    }

    public static func archiveIfNeeded(
        pair: WorldPair,
        destination: URL,
        fileManager: FileManager = .default
    ) throws -> Bool {
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        let destDB = destination.appendingPathComponent("\(pair.name).db")
        let destFWL = destination.appendingPathComponent("\(pair.name).fwl")
        if fileManager.fileExists(atPath: destDB.path), fileManager.fileExists(atPath: destFWL.path) {
            return false
        }
        try copyPair(pair, to: destination, fileManager: fileManager)
        return true
    }

    public static func copyPair(
        _ pair: WorldPair,
        to folder: URL,
        fileManager: FileManager = .default,
        replacingExisting: Bool = false,
        expectedDigest: String? = nil
    ) throws {
        try WorldPairValidator.validateName(pair.name)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let names = pair.storage == .chunkFolder ? [pair.name] : ["\(pair.name).db", "\(pair.name).fwl"]
        let sources = pair.storage == .chunkFolder ? [pair.databaseURL] : [pair.databaseURL, pair.metadataURL]
        let destinations = names.map { folder.appendingPathComponent($0) }
        let otherNames = pair.storage == .chunkFolder ? ["\(pair.name).db", "\(pair.name).fwl"] : [pair.name]
        guard !otherNames.contains(where: { fileManager.fileExists(atPath: folder.appendingPathComponent($0).path) }) else {
            throw WorldCopyError.incompatibleStorage
        }
        if zip(sources, destinations).allSatisfy({
            $0.resolvingSymlinksInPath().standardizedFileURL == $1.resolvingSymlinksInPath().standardizedFileURL
        }) { return }
        if !replacingExisting, destinations.contains(where: { fileManager.fileExists(atPath: $0.path) }) {
            if let existing = try? WorldPairValidator.inspect(worldName: pair.name, in: folder, fileManager: fileManager).pair,
               try BackupService.hashPair(existing) == BackupService.hashPair(pair) { return }
            throw WorldCopyError.destinationExists
        }
        // Stage and verify all bytes before moving any existing world aside.
        let stage = folder.appendingPathComponent(".uvsm-stage-\(UUID())")
        try fileManager.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: stage) }
        let digest = try BackupService.hashPair(pair)
        if let expectedDigest, digest != expectedDigest { throw BackupError.checksumMismatch }
        for (source, name) in zip(sources, names) {
            try fileManager.copyItem(at: source, to: stage.appendingPathComponent(name))
        }
        let staged = try WorldPairValidator.inspect(worldName: pair.name, in: stage, fileManager: fileManager).pair
        guard try BackupService.hashPair(staged) == digest,
              try BackupService.hashPair(pair) == digest else { throw WorldCopyError.changedDuringCopy }
        let recovery = folder.appendingPathComponent(".uvsm-recovery-\(UUID())")
        var moved: [URL] = []
        var installed: [URL] = []
        do {
            for destination in destinations where fileManager.fileExists(atPath: destination.path) {
                guard replacingExisting else { throw WorldCopyError.destinationExists }
                try fileManager.createDirectory(at: recovery, withIntermediateDirectories: true)
                try fileManager.moveItem(at: destination, to: recovery.appendingPathComponent(destination.lastPathComponent))
                moved.append(destination)
            }
            for (name, destination) in zip(names, destinations) {
                try fileManager.moveItem(at: stage.appendingPathComponent(name), to: destination)
                installed.append(destination)
            }
        } catch {
            // Remove only this transaction's new files. Retain originals even if rollback fails.
            for destination in installed { try? fileManager.removeItem(at: destination) }
            for destination in moved {
                try? fileManager.moveItem(at: recovery.appendingPathComponent(destination.lastPathComponent), to: destination)
            }
            throw error
        }
        // Keep replaced originals in the hidden recovery directory; never silently delete them.
    }

    public static func importUserSelected(
        from url: URL,
        into paths: ManagerPaths,
        config: inout ServerConfig,
        fileManager: FileManager = .default
    ) throws {
        _ = try config.validated()
        try paths.ensureDirectories()
        let bat = url.appendingPathComponent("start_headless_server.bat")
        if fileManager.fileExists(atPath: bat.path) {
            let result = try importLegacyServer(from: url, into: paths, fileManager: fileManager)
            // Import the world only. A selected script cannot change the destination
            // server password, public listing, port, or automation preferences.
            config.identity.worldName = result.config.identity.worldName
            config.world = result.config.world
            return
        }

        var folder = url
        let nestedWorlds = url.appendingPathComponent("worlds_local")
        if directoryExists(nestedWorlds, fileManager: fileManager) {
            folder = nestedWorlds
        }

        if WorldPairValidator.isChunkWorld(folder, fileManager: fileManager) {
            let name = folder.lastPathComponent
            let pair = try WorldPairValidator.inspect(worldName: name, in: folder.deletingLastPathComponent(), fileManager: fileManager).pair
            try copyPair(pair, to: paths.worldsLocal, fileManager: fileManager)
            config.identity.worldName = name
            return
        }

        let contents = try fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        let chunkWorlds = contents.filter { WorldPairValidator.isChunkWorld($0, fileManager: fileManager) }
        let classicWorlds = contents.filter { $0.pathExtension == "fwl" && !$0.lastPathComponent.contains("_backup_") }
        guard chunkWorlds.count + classicWorlds.count <= 1 else { throw WorldCopyError.ambiguousSelection }
        if let chunkWorld = chunkWorlds.first {
            try importUserSelected(from: chunkWorld, into: paths, config: &config, fileManager: fileManager)
            return
        }

        let fwlFiles = contents.filter {
            $0.pathExtension == "fwl" && !$0.lastPathComponent.contains("_backup_")
        }
        guard let fwl = fwlFiles.first else {
            throw WorldPairError.missingMetadata(folder.appendingPathComponent("world.fwl"))
        }
        let worldName = fwl.deletingPathExtension().lastPathComponent
        let inspection = try WorldPairValidator.inspect(worldName: worldName, in: folder)
        try copyPair(inspection.pair, to: paths.worldsLocal, fileManager: fileManager)
        config.identity.worldName = worldName
        if let metadata = try? WorldMetadataReader.read(from: inspection.pair.metadataURL),
           config.world.keys.isEmpty {
            config.world.keys = metadata.keys
        }
    }

    private static func directoryExists(_ url: URL, fileManager: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

}

public enum WorldCopyError: Error, LocalizedError {
    case destinationExists, changedDuringCopy, ambiguousSelection, incompatibleStorage
    public var errorDescription: String? {
        switch self {
        case .incompatibleStorage: "A world with this name already uses a different storage format. No files were replaced. Preserve both copies and select a separate world destination."
        case .destinationExists: "A world with this name already exists. Import was cancelled without replacing it. Choose a different world name or use verified backup restore."
        case .changedDuringCopy: "The world changed during copying. No existing world was replaced. Retry after a completed save or stop the server."
        case .ambiguousSelection: "This folder contains multiple worlds. Select the individual world folder or a folder containing only the intended classic world pair."
        }
    }
}
