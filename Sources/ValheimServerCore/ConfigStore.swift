import Foundation

public enum ConfigStore {
    public enum Conflict: Error, LocalizedError {
        case changed
        public var errorDescription: String? {
            "The saved settings changed or cannot be read. Reopen the manager and check the file before saving again."
        }
    }

    /// Refuse to overwrite a changed, damaged or newly created configuration.
    public static func saveIfUnchanged(_ config: ServerConfig, replacing expected: ServerConfig?, to url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            guard let expected, (try? load(from: url)) == expected else { throw Conflict.changed }
        } else if expected != nil {
            throw Conflict.changed
        }
        try save(config, to: url)
    }

    public static func load(from url: URL) throws -> ServerConfig {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(ServerConfig.self, from: data).validated()
    }

    public static func save(_ config: ServerConfig, to url: URL) throws {
        let validated = try config.validated()
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(validated)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

public enum SteamCMD {
    public static func updateProcess(
        steamCMD: URL,
        installDirectory: URL
    ) -> Process {
        let process = Process()
        process.executableURL = steamCMD.pathExtension == "sh" ? URL(fileURLWithPath: "/bin/bash") : steamCMD
        process.arguments = (steamCMD.pathExtension == "sh" ? [steamCMD.path] : []) + [
            "+@sSteamCmdForcePlatformType", "macos",
            "+force_install_dir", installDirectory.path,
            "+login", "anonymous",
            "+app_update", "896660", "validate",
            "+quit",
        ]
        process.standardInput = FileHandle.nullDevice
        process.currentDirectoryURL = steamCMD.deletingLastPathComponent()
        return process
    }
}

public enum SleepAssertion {
    public static func preventIdleSleep(_ enabled: Bool) {
        // IOKit assertion is taken in the app target to keep this module testable on all hosts.
        _ = enabled
    }
}
