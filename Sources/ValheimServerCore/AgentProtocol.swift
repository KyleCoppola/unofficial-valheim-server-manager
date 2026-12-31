import Foundation

public enum AgentCommand: Equatable, Sendable, Codable {
    case start
    case stop
    case backup(tag: String?)
    case restore(folderName: String)
    case update
}

public struct DesiredState: Equatable, Sendable, Codable {
    public var wantRunning: Bool

    public init(wantRunning: Bool = false) {
        self.wantRunning = wantRunning
    }
}

public struct AgentSnapshot: Equatable, Sendable, Codable {
    public var runState: ServerRunState
    public var pid: Int32?
    public var connect: ConnectSnapshot
    public var residentMegabytes: Double?
    public var statusMessage: String
    public var lastError: String?
    public var lastWarning: String?
    public var nextJobDescription: String?
    public var wantRunning: Bool
    public var agentAlive: Bool
    public var idleThrottleStatus: String? = nil
    public var updatedAt: Date

    public init(
        runState: ServerRunState = .stopped,
        pid: Int32? = nil,
        connect: ConnectSnapshot = ConnectSnapshot(),
        residentMegabytes: Double? = nil,
        statusMessage: String = "Stopped",
        lastError: String? = nil,
        lastWarning: String? = nil,
        nextJobDescription: String? = nil,
        wantRunning: Bool = false,
        agentAlive: Bool = true,
        updatedAt: Date = Date()
    ) {
        self.runState = runState
        self.pid = pid
        self.connect = connect
        self.residentMegabytes = residentMegabytes
        self.statusMessage = statusMessage
        self.lastError = lastError
        self.lastWarning = lastWarning
        self.nextJobDescription = nextJobDescription
        self.wantRunning = wantRunning
        self.agentAlive = agentAlive
        self.updatedAt = updatedAt
    }

    public var isStale: Bool {
        !agentAlive || abs(Date().timeIntervalSince(updatedAt)) > 15
    }
}

public enum JSONFiles {
    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

public enum AgentMailbox {
    public static func enqueue(_ command: AgentCommand, in paths: ManagerPaths) throws {
        try FileManager.default.createDirectory(at: paths.commands, withIntermediateDirectories: true)
        let micros = Int64((Date().timeIntervalSince1970 * 1_000_000).rounded())
        let name = "\(micros)-\(UUID().uuidString).json"
        let url = paths.commands.appendingPathComponent(name)
        try JSONFiles.encoder.encode(command).write(to: url, options: .atomic)
    }

    public static func drain(in paths: ManagerPaths) throws -> [AgentCommand] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: paths.commands.path) else { return [] }
        let urls = try fileManager.contentsOfDirectory(
            at: paths.commands,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }

        var commands: [AgentCommand] = []
        for url in urls {
            do {
                let data = try Data(contentsOf: url)
                let command: AgentCommand
                do {
                    command = try JSONFiles.decoder.decode(AgentCommand.self, from: data)
                } catch {
                    // Keep the rejected payload for diagnosis without blocking later commands.
                    try fileManager.moveItem(at: url, to: url.appendingPathExtension("rejected"))
                    appendLog("[manager] Rejected invalid command \(url.lastPathComponent): \(error.localizedDescription)", to: paths)
                    continue
                }
                try fileManager.removeItem(at: url)
                commands.append(command)
            } catch {
                // A file access failure must not discard commands already consumed.
                // Leave this file in place for a later retry and continue the batch.
                appendLog("[manager] Could not consume command \(url.lastPathComponent): \(error.localizedDescription)", to: paths)
            }
        }
        return commands
    }

    public static func writeSnapshot(_ snapshot: AgentSnapshot, to paths: ManagerPaths) throws {
        try JSONFiles.encoder.encode(snapshot).write(to: paths.stateFile, options: .atomic)
    }

    public static func readSnapshot(from paths: ManagerPaths) throws -> AgentSnapshot? {
        guard FileManager.default.fileExists(atPath: paths.stateFile.path) else { return nil }
        return try JSONFiles.decoder.decode(AgentSnapshot.self, from: Data(contentsOf: paths.stateFile))
    }

    public static func writeDesired(_ desired: DesiredState, to paths: ManagerPaths) throws {
        try JSONFiles.encoder.encode(desired).write(to: paths.desiredFile, options: .atomic)
    }

    public static func readDesired(from paths: ManagerPaths) throws -> DesiredState {
        guard FileManager.default.fileExists(atPath: paths.desiredFile.path) else {
            return DesiredState()
        }
        return try JSONFiles.decoder.decode(DesiredState.self, from: Data(contentsOf: paths.desiredFile))
    }

    public static func writeSchedule(_ memory: ScheduleMemory, to paths: ManagerPaths) throws {
        try JSONFiles.encoder.encode(memory).write(to: paths.scheduleFile, options: .atomic)
    }

    public static func readSchedule(from paths: ManagerPaths) throws -> ScheduleMemory {
        guard FileManager.default.fileExists(atPath: paths.scheduleFile.path) else {
            return ScheduleMemory()
        }
        return try JSONFiles.decoder.decode(ScheduleMemory.self, from: Data(contentsOf: paths.scheduleFile))
    }

    public static func appendLog(_ line: String, to paths: ManagerPaths) {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: paths.logs, withIntermediateDirectories: true)
        rotateIfNeeded(paths.serverLog)
        let payload = Data((line + "\n").utf8)
        if !fileManager.fileExists(atPath: paths.serverLog.path) {
            try? payload.write(to: paths.serverLog)
            return
        }
        guard let handle = try? FileHandle(forWritingTo: paths.serverLog) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: payload)
    }

    public static func readRecentLogs(from paths: ManagerPaths, maxLines: Int = 400) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: paths.serverLog) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > 262_144 ? size - 262_144 : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd(), let text = String(data: data, encoding: .utf8) else {
            return []
        }
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        return Array(lines.suffix(maxLines))
    }

    private static func rotateIfNeeded(_ url: URL) {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = attributes?[.size] as? NSNumber
        guard let size, size.intValue > 5_000_000 else { return }
        let rotated = url.deletingLastPathComponent().appendingPathComponent("server.log.1")
        try? FileManager.default.removeItem(at: rotated)
        try? FileManager.default.moveItem(at: url, to: rotated)
    }
}

public enum DesktopNotifier {
    public static func post(title: String, body: String) {
        let escapedTitle = escapeAppleScript(title)
        let escapedBody = escapeAppleScript(body)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e",
            "display notification \"\(escapedBody)\" with title \"\(escapedTitle)\"",
        ]
        try? process.run()
    }

    private static func escapeAppleScript(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
