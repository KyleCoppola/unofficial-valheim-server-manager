import CryptoKit
import Darwin
import Foundation

public enum LaunchAgentPlist {
    public static let label = "app.unofficial-valheim-server-manager.macos.agent"

    public static func xml(agentBinary: URL, logsDirectory: URL) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(label)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(xmlEscape(agentBinary.path))</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
            <key>ThrottleInterval</key>
            <integer>5</integer>
            <key>ProcessType</key>
            <string>Interactive</string>
            <key>StandardOutPath</key>
            <string>\(xmlEscape(logsDirectory.appendingPathComponent("agent.stdout.log").path))</string>
            <key>StandardErrorPath</key>
            <string>\(xmlEscape(logsDirectory.appendingPathComponent("agent.stderr.log").path))</string>
        </dict>
        </plist>
        """
    }

    public static func xmlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

public enum LaunchAgentStatus: String, Equatable, Sendable {
    case missing
    case installed
    case loaded
}

public enum LaunchAgentInstaller {
    public static func sourceBinary(fromExecutable executable: String = CommandLine.arguments[0]) -> URL? {
        let sibling = URL(fileURLWithPath: executable)
            .deletingLastPathComponent()
            .appendingPathComponent("ValheimServerAgent")
        let bundled = Bundle.main.bundleURL
            .appendingPathComponent("Contents/MacOS/ValheimServerAgent")
        return [sibling, bundled].first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public static func status(paths: ManagerPaths) -> LaunchAgentStatus {
        if isLoaded() { return .loaded }
        if FileManager.default.fileExists(atPath: paths.launchAgentPlist.path) { return .installed }
        return .missing
    }

    public static func isLoaded(uid: uid_t = getuid()) -> Bool {
        let process = launchctl(["print", "gui/\(uid)/\(LaunchAgentPlist.label)"])
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    public static func install(paths: ManagerPaths, sourceBinary: URL, uid: uid_t = getuid()) throws {
        try paths.ensureDirectories()
        if let previous = try registrationData(paths: paths) {
            // Preserve the registration as well as the two staged executables.
            let saved = paths.bin.appendingPathComponent("PreviousAgent-\(UUID()).plist")
            try previous.write(to: saved, options: .withoutOverwriting)
        }
        try stageBinaries(paths: paths, sourceBinary: sourceBinary)
        let fileManager = FileManager.default
        let plist = LaunchAgentPlist.xml(agentBinary: paths.agentBinary, logsDirectory: paths.logs)
        let agents = paths.launchAgentPlist.deletingLastPathComponent()
        try fileManager.createDirectory(at: agents, withIntermediateDirectories: true)
        try plist.write(to: paths.launchAgentPlist, atomically: true, encoding: .utf8)

        _ = try runLaunchctl(["bootout", "gui/\(uid)", paths.launchAgentPlist.path], ignoreFailure: true)
        try runLaunchctl(["bootstrap", "gui/\(uid)", paths.launchAgentPlist.path])
    }

    /// File-only transaction for disposable testing; never calls launchctl.
    public static func stageBinaries(paths: ManagerPaths, sourceBinary: URL, fileManager: FileManager = .default) throws {
        guard sourceBinary.lastPathComponent == "ValheimServerAgent" else { throw LaunchAgentError.agentBinaryMissing }
        let sources = [sourceBinary, IdleCPUThrottler.helperBinary(beside: sourceBinary)]
        guard fileManager.isExecutableFile(atPath: sources[0].path) else { throw LaunchAgentError.agentBinaryMissing }
        guard fileManager.isExecutableFile(atPath: sources[1].path) else { throw LaunchAgentError.throttleHelperMissing }
        for source in sources {
            guard try fileManager.attributesOfItem(atPath: source.path)[.type] as? FileAttributeType == .typeRegular else {
                throw LaunchAgentError.binaryVerificationFailed
            }
        }
        try fileManager.createDirectory(at: paths.bin, withIntermediateDirectories: true)
        let stage = paths.bin.appendingPathComponent(".agent-stage-\(UUID())")
        let recovery = paths.bin.appendingPathComponent(".agent-recovery-\(UUID())")
        try fileManager.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: stage) }
        for source in sources {
            let staged = stage.appendingPathComponent(source.lastPathComponent)
            let original = SHA256.hash(data: try Data(contentsOf: source))
            try fileManager.copyItem(at: source, to: staged)
            guard SHA256.hash(data: try Data(contentsOf: staged)) == original else { throw LaunchAgentError.binaryVerificationFailed }
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staged.path)
        }
        var moved: [URL] = []
        var installed: [URL] = []
        do {
            for source in sources {
                let target = paths.bin.appendingPathComponent(source.lastPathComponent)
                if fileManager.fileExists(atPath: target.path) {
                    try fileManager.createDirectory(at: recovery, withIntermediateDirectories: true)
                    try fileManager.moveItem(at: target, to: recovery.appendingPathComponent(target.lastPathComponent))
                    moved.append(target)
                }
                try fileManager.moveItem(at: stage.appendingPathComponent(source.lastPathComponent), to: target)
                installed.append(target)
            }
        } catch {
            for target in installed { try? fileManager.removeItem(at: target) }
            for target in moved { try? fileManager.moveItem(at: recovery.appendingPathComponent(target.lastPathComponent), to: target) }
            throw error
        }
        // Keep replaced binaries recoverable if launchctl bootstrap subsequently fails.
    }

    private static func registrationData(paths: ManagerPaths) throws -> Data? {
        let file = paths.launchAgentPlist
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else {
            if (try? fm.destinationOfSymbolicLink(atPath: file.path)) != nil { throw LaunchAgentError.unexpectedRegistration }
            return nil
        }
        guard try fm.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType == .typeRegular else {
            throw LaunchAgentError.unexpectedRegistration
        }
        let data = try Data(contentsOf: file)
        guard let values = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              values["Label"] as? String == LaunchAgentPlist.label,
              values["ProgramArguments"] as? [String] == [paths.agentBinary.path] else {
            throw LaunchAgentError.unexpectedRegistration
        }
        return data
    }

    /// The injected operation must confirm the job is unloaded before moving its registration.
    public static func retireRegistration(paths: ManagerPaths, unload: () throws -> Bool) throws {
        let previous = try registrationData(paths: paths)
        guard try unload() else { throw LaunchAgentError.stillLoaded }
        guard let previous else { return }
        guard try registrationData(paths: paths) == previous else { throw LaunchAgentError.unexpectedRegistration }
        let saved = paths.bin.appendingPathComponent("RemovedAgent-\(UUID()).plist")
        try FileManager.default.moveItem(at: paths.launchAgentPlist, to: saved)
    }

    public static func uninstall(paths: ManagerPaths, uid: uid_t = getuid()) throws {
        try paths.ensureDirectories()
        try retireRegistration(paths: paths) {
            if isLoaded(uid: uid) {
                try runLaunchctl(["bootout", "gui/\(uid)/\(LaunchAgentPlist.label)"])
            }
            return !isLoaded(uid: uid)
        }
        try AgentMailbox.writeSnapshot(AgentSnapshot(agentAlive: false), to: paths)
    }

    public static func kickstart(uid: uid_t = getuid()) throws {
        try runLaunchctl(["kickstart", "-k", "gui/\(uid)/\(LaunchAgentPlist.label)"])
    }

    private static func launchctl(_ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        return process
    }

    @discardableResult
    private static func runLaunchctl(_ arguments: [String], ignoreFailure: Bool = false) throws -> Int32 {
        let process = launchctl(arguments)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0, !ignoreFailure {
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw LaunchAgentError.launchctlFailed(arguments: arguments, output: output)
        }
        return process.terminationStatus
    }
}

public enum LaunchAgentError: LocalizedError, Equatable {
    case launchctlFailed(arguments: [String], output: String)
    case agentBinaryMissing
    case throttleHelperMissing
    case binaryVerificationFailed
    case unexpectedRegistration
    case stillLoaded

    public var errorDescription: String? {
        switch self {
        case .unexpectedRegistration: "The background registration does not match this manager or changed during the operation. Check it before retrying."
        case .stillLoaded: "The background agent is still loaded. Its registration has been preserved."
        case .binaryVerificationFailed: "The copied agent binary failed verification. The existing installation was preserved."
        case .agentBinaryMissing: "The background agent is missing from this app."
        case .throttleHelperMissing: "The CPU limiter helper is missing. Rebuild or reinstall the complete app before updating the background agent."
        case .launchctlFailed(_, let output): "Could not update the background agent: \(output)"
        }
    }
}
