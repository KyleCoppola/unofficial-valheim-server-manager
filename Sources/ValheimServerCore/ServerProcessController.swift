import Darwin
import Foundation

public enum ServerRunState: String, Equatable, Sendable, Codable {
    case stopped
    case starting
    case running
    case draining
    case stopping
    case updating
}

public struct ProcessMetrics: Equatable, Sendable {
    public var pid: Int32
    public var residentMegabytes: Double
}

public final class ServerProcessController: @unchecked Sendable {
    public var onLogLine: (@Sendable (String) -> Void)?
    public var onExit: (@Sendable (Int32) -> Void)?

    private let lock = NSLock()
    private var process: Process?
    private var outputPipe: Pipe?

    public init() {}

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return process?.isRunning == true
    }

    public var processIdentifier: Int32? {
        lock.lock()
        defer { lock.unlock() }
        guard let process, process.isRunning else { return nil }
        return process.processIdentifier
    }

    public func start(
        binary: URL,
        workingDirectory: URL,
        arguments: [String],
        environment: [String: String]? = nil
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        if process?.isRunning == true {
            throw ServerProcessError.alreadyRunning
        }

        let pipe = Pipe()
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        process.environment = environment ?? ProcessInfo.processInfo.environment.merging(
            ["SteamAppId": "892970"],
            uniquingKeysWith: { _, new in new }
        )
        process.standardOutput = pipe
        process.standardError = pipe

        // Use the launched password even if settings change during the session.
        let password = arguments.lastIndex(of: "-password").flatMap { index in
            arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
        }
        let callback = onLogLine
        let handler: @Sendable (String) -> Void = { line in
            callback?(LogPrivacy.redacted(line, password: password))
        }
        let exitHandler = onExit
        let drained = DispatchGroup()
        drained.enter()
        process.terminationHandler = { finished in
            let code = finished.terminationStatus
            drained.notify(queue: .global()) { exitHandler?(code) }
        }
        do { try process.run() } catch {
            try? pipe.fileHandleForReading.close()
            try? pipe.fileHandleForWriting.close()
            drained.leave()
            throw error
        }
        try? pipe.fileHandleForWriting.close()
        DispatchQueue.global(qos: .utility).async {
            defer {
                try? pipe.fileHandleForReading.close()
                drained.leave()
            }
            var buffer = ServerLogBuffer()
            var bytes = [UInt8](repeating: 0, count: 4096)
            while true {
                // FileHandle.read(upToCount:) can wait to fill its requested
                // count. One POSIX read delivers short connection lines now.
                let count = Darwin.read(pipe.fileHandleForReading.fileDescriptor, &bytes, bytes.count)
                if count > 0 {
                    for line in buffer.append(Data(bytes.prefix(count))) { handler(line) }
                } else if count < 0 && errno == EINTR {
                    continue
                } else { break }
            }
            for line in buffer.finish() { handler(line) }
        }
        self.process = process
        self.outputPipe = pipe
    }

    public func interrupt() {
        lock.lock()
        let running = process
        lock.unlock()
        running?.interrupt()
    }

    public func waitUntilExit() {
        lock.lock()
        let running = process
        lock.unlock()
        running?.waitUntilExit()
    }

    public func clearIfExited() {
        lock.lock()
        defer { lock.unlock() }
        if process?.isRunning == false {
            process = nil
            outputPipe = nil
        }
    }
}

public enum ServerProcessError: Error, Equatable, Sendable {
    case alreadyRunning
    case binaryMissing(URL)
}

public enum WarningNotifier {
    public static func message(minutesRemaining: Int, action: String) -> String {
        if action == "backup" {
            if minutesRemaining <= 1 {
                return "Valheim backup in 1 minute. The server stays online."
            }
            return "Valheim backup in \(minutesRemaining) minutes. The server stays online."
        }
        if minutesRemaining <= 1 {
            return "Valheim \(action) in 1 minute. Please find a safe place."
        }
        return "Valheim \(action) in \(minutesRemaining) minutes."
    }
}
