import Foundation

public struct ManagerPaths: Equatable, Sendable {
    public var root: URL
    public var steamCMD: URL
    public var installDirectory: URL
    public var serverRelativePath: String
    public var home: URL

    public init(
        root: URL,
        steamCMD: URL,
        installDirectory: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        serverRelativePath: String = "valheim_server/Valheim"
    ) {
        self.root = root
        self.steamCMD = steamCMD
        self.installDirectory = installDirectory
        self.home = home
        self.serverRelativePath = serverRelativePath
    }

    public static let supportFolderName = "Unofficial Valheim Server Manager"

    public static func `default`(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ManagerPaths {
        let support = home
            .appendingPathComponent("Library")
            .appendingPathComponent("Application Support")
            .appendingPathComponent(supportFolderName)
        let legacy = ManagerPaths(
            root: support,
            steamCMD: home.appendingPathComponent("Steam/steamcmd.sh"),
            installDirectory: home.appendingPathComponent("valheim_server"),
            home: home
        )
        return (try? ServerInstallation.load(from: legacy))?.applying(to: legacy) ?? legacy
    }

    public var saves: URL { root.appendingPathComponent("saves") }
    public var worldsLocal: URL { saves.appendingPathComponent("worlds_local") }
    public var archives: URL { root.appendingPathComponent("archives") }
    public var pre10Archive: URL { archives.appendingPathComponent("pre-1.0") }
    public var backups: URL { root.appendingPathComponent("backups") }
    public var logs: URL { root.appendingPathComponent("logs") }
    public var commands: URL { root.appendingPathComponent("commands") }
    public var bin: URL { root.appendingPathComponent("bin") }
    public var installationFile: URL { root.appendingPathComponent("installation.json") }
    public var configFile: URL { root.appendingPathComponent("config.json") }
    public var stateFile: URL { root.appendingPathComponent("state.json") }
    public var scheduleFile: URL { root.appendingPathComponent("schedule.json") }
    public var desiredFile: URL { root.appendingPathComponent("desired.json") }
    public var serverLog: URL { logs.appendingPathComponent("server.log") }
    public var agentBinary: URL { bin.appendingPathComponent("ValheimServerAgent") }
    public var launchAgentPlist: URL {
        home.appendingPathComponent("Library/LaunchAgents/\(LaunchAgentPlist.label).plist")
    }
    public var serverBinary: URL {
        installDirectory.appendingPathComponent(serverRelativePath)
    }
    public var serverWorkingDirectory: URL {
        serverBinary.deletingLastPathComponent()
    }

    public func ensureDirectories() throws {
        let fileManager = FileManager.default
        for directory in [root, saves, worldsLocal, archives, pre10Archive, backups, logs, commands, bin] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard try fileManager.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory else {
                throw CocoaError(.fileWriteNoPermission)
            }
            if directory == root {
                // Restrict existing installations as well as new saves, logs and mailbox files.
                try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            }
        }
    }
}
