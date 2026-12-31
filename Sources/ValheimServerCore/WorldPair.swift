import Foundation

public enum WorldStorageKind: Equatable, Sendable {
    case classicPair
    case chunkFolder
}

public struct WorldPair: Equatable, Sendable {
    public let name: String
    public let folder: URL
    public let databaseURL: URL
    public let metadataURL: URL
    public let databaseByteCount: Int64
    public let metadataByteCount: Int64
    public let storage: WorldStorageKind
}

public enum WorldPairWarning: Equatable, Sendable {
    case incompleteWrite(URL)
}

public struct WorldPairInspection: Equatable, Sendable {
    public let pair: WorldPair
    public let warnings: [WorldPairWarning]
}

public enum WorldPairError: Error, Equatable, Sendable {
    case missingDatabase(URL)
    case missingMetadata(URL)
    case emptyDatabase
    case emptyMetadata
    case unsupportedEntry(URL)
}

public enum WorldPairValidator {
    public static func inspect(
        worldName: String,
        in folder: URL,
        fileManager: FileManager = .default
    ) throws -> WorldPairInspection {
        try validateName(worldName)
        let chunkFolder = folder.appendingPathComponent(worldName)
        if isChunkWorld(chunkFolder, fileManager: fileManager) {
            return try inspectChunkWorld(worldName: worldName, folder: folder, chunkFolder: chunkFolder, fileManager: fileManager)
        }

        let databaseURL = folder.appendingPathComponent("\(worldName).db")
        let metadataURL = folder.appendingPathComponent("\(worldName).fwl")
        let newURL = folder.appendingPathComponent("\(worldName).db.new")

        guard fileManager.fileExists(atPath: databaseURL.path) else {
            throw WorldPairError.missingDatabase(databaseURL)
        }
        guard fileManager.fileExists(atPath: metadataURL.path) else {
            throw WorldPairError.missingMetadata(metadataURL)
        }

        try requireRegularFile(databaseURL, fileManager: fileManager)
        try requireRegularFile(metadataURL, fileManager: fileManager)
        let databaseByteCount = try byteCount(at: databaseURL)
        let metadataByteCount = try byteCount(at: metadataURL)
        guard databaseByteCount > 0 else { throw WorldPairError.emptyDatabase }
        guard metadataByteCount > 0 else { throw WorldPairError.emptyMetadata }

        var warnings: [WorldPairWarning] = []
        if fileManager.fileExists(atPath: newURL.path) {
            warnings.append(.incompleteWrite(newURL))
        }

        let pair = WorldPair(
            name: worldName,
            folder: folder,
            databaseURL: databaseURL,
            metadataURL: metadataURL,
            databaseByteCount: databaseByteCount,
            metadataByteCount: metadataByteCount,
            storage: .classicPair
        )
        return WorldPairInspection(pair: pair, warnings: warnings)
    }

    public static func validateName(_ name: String) throws {
        guard !name.isEmpty, ![".", ".."].contains(name), !name.contains("/"), !name.contains("\\"),
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw ServerConfigError.invalidWorldName
        }
    }

    public static func isChunkWorld(_ folder: URL, fileManager: FileManager = .default) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return false
        }
        let children = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return children.contains { $0.pathExtension == "chunk" }
    }

    public static func worldFiles(at folder: URL, fileManager: FileManager = .default) throws -> [URL] {
        let children = try fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: []
        )
        for child in children { try requireRegularFile(child, fileManager: fileManager) }
        return children.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func requireRegularFile(_ url: URL, fileManager: FileManager) throws {
        guard try fileManager.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeRegular else {
            throw WorldPairError.unsupportedEntry(url)
        }
    }

    private static func inspectChunkWorld(
        worldName: String,
        folder: URL,
        chunkFolder: URL,
        fileManager: FileManager
    ) throws -> WorldPairInspection {
        guard try fileManager.attributesOfItem(atPath: chunkFolder.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw WorldPairError.unsupportedEntry(chunkFolder)
        }
        let files = try worldFiles(at: chunkFolder, fileManager: fileManager)
        guard !files.isEmpty else { throw WorldPairError.emptyDatabase }
        let metadataURL = files.last { $0.pathExtension == "fwl2" } ?? files.last { $0.pathExtension == "fwl" }
        guard let metadataURL else {
            throw WorldPairError.missingMetadata(chunkFolder.appendingPathComponent("_main.fwl2"))
        }
        let databaseByteCount = try files.reduce(Int64(0)) { try $0 + byteCount(at: $1) }
        let metadataByteCount = try byteCount(at: metadataURL)
        guard databaseByteCount > 0 else { throw WorldPairError.emptyDatabase }
        guard metadataByteCount > 0 else { throw WorldPairError.emptyMetadata }

        let pair = WorldPair(
            name: worldName,
            folder: folder,
            databaseURL: chunkFolder,
            metadataURL: metadataURL,
            databaseByteCount: databaseByteCount,
            metadataByteCount: metadataByteCount,
            storage: .chunkFolder
        )
        return WorldPairInspection(pair: pair, warnings: [])
    }

    private static func byteCount(at url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values.fileSize ?? 0)
    }
}
