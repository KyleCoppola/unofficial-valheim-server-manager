import Foundation

public struct ServerInstallation: Codable, Equatable, Sendable {
    public var steamCMDPath: String
    public var directoryPath: String
    public var executableRelativePath: String

    public init(steamCMDPath: String, directoryPath: String, executableRelativePath: String = "valheim_server/Valheim") {
        self.steamCMDPath = steamCMDPath
        self.directoryPath = directoryPath
        self.executableRelativePath = executableRelativePath
    }

    public func applying(to paths: ManagerPaths) -> ManagerPaths {
        var result = paths
        result.steamCMD = URL(fileURLWithPath: steamCMDPath)
        result.installDirectory = URL(fileURLWithPath: directoryPath)
        result.serverRelativePath = executableRelativePath
        return result
    }

    private static let layouts = ["valheim_server/Valheim", "Valheim"]

    public static func hasServer(in directory: URL, relative: String) -> Bool {
        let fm = FileManager.default
        let file = directory.appendingPathComponent(relative)
        func isType(_ url: URL, _ kind: FileAttributeType) -> Bool {
            (try? fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == kind
        }
        return layouts.contains(relative) && isType(directory, .typeDirectory) &&
            isType(file.deletingLastPathComponent(), .typeDirectory) &&
            isType(file, .typeRegular) && fm.isExecutableFile(atPath: file.path)
    }

    public static func locate(in directory: URL, steamCMD: URL) throws -> ServerInstallation {
        for relative in layouts where hasServer(in: directory, relative: relative) {
            return ServerInstallation(steamCMDPath: steamCMD.path, directoryPath: directory.path, executableRelativePath: relative)
        }
        throw InstallationError.serverNotFound
    }

    private func validatePaths() throws {
        for path in [steamCMDPath, directoryPath] {
            guard path.hasPrefix("/"), path != "/", !path.contains("\0"),
                  !path.split(separator: "/").contains("..") else { throw InstallationError.invalidRecord }
        }
        guard Self.layouts.contains(executableRelativePath),
              ["steamcmd.sh", "steamcmd"].contains(URL(fileURLWithPath: steamCMDPath).lastPathComponent) else {
            throw InstallationError.invalidRecord
        }
    }

    public static func load(from paths: ManagerPaths) throws -> ServerInstallation? {
        guard FileManager.default.fileExists(atPath: paths.installationFile.path) else { return nil }
        let record = try JSONDecoder().decode(Self.self, from: Data(contentsOf: paths.installationFile))
        try record.validatePaths()
        return record
    }

    public func save(to paths: ManagerPaths) throws {
        try validatePaths()
        try paths.ensureDirectories()
        try JSONEncoder().encode(self).write(to: paths.installationFile, options: .atomic)
    }
}

public protocol ServerInstallRunning: Sendable {
    func run(steamCMD: URL, directory: URL, output: @escaping @Sendable (String) -> Void) throws
}

public struct SteamCMDInstallRunner: ServerInstallRunning {
    public init() {}

    public func run(steamCMD: URL, directory: URL, output: @escaping @Sendable (String) -> Void) throws {
        let process = SteamCMD.updateProcess(steamCMD: steamCMD, installDirectory: directory)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        try? pipe.fileHandleForWriting.close()
        // Drain while the command runs so a full output pipe cannot block installation.
        let handle = pipe.fileHandleForReading
        var pending = Data()
        var confirmed = false
        func emit(_ line: String) {
            if line.contains("Success! App '896660'")
                && (line.contains("fully installed") || line.contains("already up to date")) {
                confirmed = true
            }
            output(line)
        }
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            pending.append(chunk)
            while let end = pending.firstIndex(of: 10) {
                emit(String(decoding: pending[..<end], as: UTF8.self))
                pending.removeSubrange(...end)
            }
            if pending.count > 65_536 {
                emit(String(decoding: pending, as: UTF8.self))
                pending.removeAll(keepingCapacity: true)
            }
        }
        if !pending.isEmpty { emit(String(decoding: pending, as: UTF8.self)) }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw InstallationError.commandFailed(process.terminationStatus)
        }
        guard confirmed else { throw InstallationError.notConfirmed }
    }
}

public enum ServerInstaller {
    public static let steamCMDDownload = URL(string: "https://steamcdn-a.akamaihd.net/client/installer/steamcmd_osx.tar.gz")!

    public static func validateSteamCMD(_ url: URL) throws {
        let fm = FileManager.default
        guard (try? fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeRegular,
              fm.isReadableFile(atPath: url.path), url.pathExtension == "sh" || fm.isExecutableFile(atPath: url.path),
              ["steamcmd.sh", "steamcmd"].contains(url.lastPathComponent) else {
            throw InstallationError.steamCMDNotFound
        }
    }

    /// Only installs into a newly allocated directory. Never reuses or deletes an existing server.
    public static func installNew(
        steamCMD: URL,
        paths: ManagerPaths,
        runner: any ServerInstallRunning = SteamCMDInstallRunner(),
        output: @escaping @Sendable (String) -> Void = { _ in }
    ) throws -> ServerInstallation {
        try validateSteamCMD(steamCMD)
        try paths.ensureDirectories()
        let parent = paths.root.appendingPathComponent("installations", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        guard try FileManager.default.attributesOfItem(atPath: parent.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw InstallationError.invalidRecord
        }
        let directory = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        output("Installing into a new folder: \(directory.path)")
        do {
            try runner.run(steamCMD: steamCMD, directory: directory, output: output)
            return try ServerInstallation.locate(in: directory, steamCMD: steamCMD)
        } catch {
            // Retain partial downloads for inspection. Never clean up by deleting user data.
            throw InstallationError.installFailed(directory: directory.path, reason: error.localizedDescription)
        }
    }
}

public enum InstallationError: Error, LocalizedError {
    case steamCMDNotFound
    case serverMustBeStopped
    case serverNotFound
    case invalidRecord
    case notConfirmed
    case commandFailed(Int32)
    case installFailed(directory: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .steamCMDNotFound: "Choose steamcmd.sh from an extracted official SteamCMD download."
        case .serverMustBeStopped: "Wait for the server to stop before changing its installation."
        case .serverNotFound: "No macOS dedicated-server executable was found. Choose the installed server folder containing valheim_server/Valheim or Valheim."
        case .invalidRecord: "The saved installation paths are invalid. Select the server installation again."
        case .notConfirmed: "SteamCMD did not confirm that the dedicated server was installed. Check the output and retry."
        case .commandFailed(let code): "SteamCMD exited with code \(code). Check the installation output; if macOS reports an incompatible architecture, install its required compatibility support before retrying."
        case .installFailed(let directory, let reason): "Installation did not complete: \(reason) Partial files were left at \(directory). Retrying uses a new folder."
        }
    }
}

/// Runs only after the caller has fully stopped its owned server. A failed backup
/// prevents the external updater from running; success requires SteamCMD confirmation.
public enum ServerUpdater {
    public static func run(
        paths: ManagerPaths,
        worldName: String,
        keepUnique: Int,
        runner: any ServerInstallRunning = SteamCMDInstallRunner(),
        output: @escaping @Sendable (String) -> Void = { _ in }
    ) throws {
        try WorldPairValidator.validateName(worldName)
        guard ServerInstallation.hasServer(in: paths.installDirectory, relative: paths.serverRelativePath) else {
            throw InstallationError.serverNotFound
        }
        let fm = FileManager.default
        let names = [worldName, "\(worldName).db", "\(worldName).fwl"]
        if names.contains(where: { fm.fileExists(atPath: paths.worldsLocal.appendingPathComponent($0).path) }) {
            _ = try BackupService.snapshot(worldName: worldName, worldsLocal: paths.worldsLocal,
                                          backupsRoot: paths.backups, keepUnique: keepUnique, tag: "pre-update")
        }
        try ServerInstaller.validateSteamCMD(paths.steamCMD)
        try runner.run(steamCMD: paths.steamCMD, directory: paths.installDirectory, output: output)
    }
}
