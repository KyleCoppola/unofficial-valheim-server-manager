import Darwin
import Foundation

/// Conservative policy driven only by this server session's complete log lines.
public struct IdleCPUThrottlePolicy: Sendable {
    private var worldReady = false
    private var networkReady = false
    private var characters: Set<String> = []
    private var reportedPlayers = 0
    private var unidentifiedCharacter = false
    private var idleSince: TimeInterval?
    private var joinUntil: TimeInterval = 0
    private var recoveryUntil: TimeInterval = 0
    private var saveUntil: TimeInterval = 0

    public init() {}

    public mutating func observe(_ line: String, now: TimeInterval) {
        let event = LogParser.parse(line)
        if event.sessionEnded { self = Self(); return }
        if line.contains("ZDOMan.LoadChunks done") || line.contains("Loading: Done. Total seconds sinze ZNet start:") {
            worldReady = true
        }
        // "Game server connected" may precede world loading. Require the
        // backend's final registration message before permitting an idle cap.
        if line.contains("is active with") || line.contains("Opened Steam server") { networkReady = true }
        if line.contains("PlayFab network error") || line.contains("Game server disconnected") {
            recoveryUntil = now + 60
            idleSince = nil
            if line.contains("Game server disconnected") { networkReady = false }
        }
        if line.contains("PlayFab listen socket child connected") || line.contains("Got handshake from client")
            || line.contains("Player joined server") || line.contains("Server: New peer connected") {
            joinUntil = now + 120
            idleSince = nil
        }
        if let count = event.playerCount {
            reportedPlayers = max(0, count)
            if count == 0 { unidentifiedCharacter = false }
        }
        if let name = event.characterName, !name.isEmpty {
            if let id = event.characterID { characters.insert(id) }
            else { unidentifiedCharacter = true }
            reportedPlayers = max(reportedPlayers, characters.count)
            if reportedPlayers <= characters.count { joinUntil = 0 }
        }
        if let id = event.departedCharacterID, characters.remove(id) != nil {
            reportedPlayers = max(characters.count, reportedPlayers - 1)
            if reportedPlayers == 0 { joinUntil = 0 }
        }
        // Never slow a world write. A missing completion stays unrestricted for
        // five minutes; the next save-start refreshes this safety interval.
        if line.contains("PrepareSave:") || line.contains("Save World Thread Started")
            || line.contains("Sending message to save player profiles") {
            saveUntil = now + 300
            idleSince = nil
        }
        if line.contains("World save (5/5) done") || event.worldSaved { saveUntil = 0 }
        if occupied || now < joinUntil || now < recoveryUntil || now < saveUntil || !worldReady || !networkReady {
            idleSince = nil
        } else if idleSince == nil { idleSince = now }
    }

    private var occupied: Bool { !characters.isEmpty || reportedPlayers > 0 || unidentifiedCharacter }

    public mutating func shouldThrottle(enabled: Bool, now: TimeInterval) -> Bool {
        guard enabled, worldReady, networkReady, !occupied,
              now >= joinUntil, now >= recoveryUntil, now >= saveUntil else { return false }
        if idleSince == nil { idleSince = now }
        return now - (idleSince ?? now) >= 15
    }
}

/// The helper owns signals and a renewable three-second lease. If this owner
/// exits, hangs, disables the setting, or loses its helper, the server resumes.
public final class IdleCPUThrottler {
    private var policy = IdleCPUThrottlePolicy()
    private var helper: Process?
    private var heartbeat: FileHandle?
    private var targetPID: Int32?
    private var targetBinary: URL?
    private var targetStartTime: UInt64?
    private var retryAfter: TimeInterval = 0
    public private(set) var status = "Not running"

    public init() {}
    deinit { stop() }

    public static func helperBinary(beside executable: URL = URL(fileURLWithPath: CommandLine.arguments[0])) -> URL {
        executable.deletingLastPathComponent().appendingPathComponent("ValheimCPUThrottle")
    }

    public func reset() {
        stop()
        policy = IdleCPUThrottlePolicy()
        targetPID = nil
        retryAfter = 0
    }

    public func observe(_ line: String) {
        let now = ProcessInfo.processInfo.systemUptime
        policy.observe(line, now: now)
        // Connection and save events release the cap without waiting for a tick.
        if !policy.shouldThrottle(enabled: true, now: now) { stop() }
    }

    public func update(pid: Int32?, binary: URL, enabled: Bool, allow: Bool,
                       helperBinary: URL = IdleCPUThrottler.helperBinary()) {
        let now = ProcessInfo.processInfo.systemUptime
        if targetPID != pid {
            // Owners reset before launch so already-observed startup events are
            // retained when the PID first becomes available.
            if targetPID != nil { policy = IdleCPUThrottlePolicy() }
            stop(); targetPID = pid
            targetBinary = binary
            targetStartTime = pid.flatMap(Self.startTime)
        }
        guard let pid, enabled, allow else {
            stop(); status = pid == nil ? "Not running" : enabled ? "Full speed during maintenance" : "Disabled — full speed"
            return
        }
        if let helper, !helper.isRunning {
            resumeVerifiedTarget()
            self.helper = nil
            try? heartbeat?.close(); heartbeat = nil
            retryAfter = now + 60
            status = "Full speed — CPU limiter unavailable"
        }
        guard policy.shouldThrottle(enabled: true, now: now) else {
            stop(); status = "Full speed — active, starting, or waiting for idle grace"
            return
        }
        guard now >= retryAfter else { return }
        if helper == nil {
            guard targetStartTime != nil else {
                status = "Full speed — could not verify server process"; retryAfter = now + 60; return
            }
            guard FileManager.default.isExecutableFile(atPath: helperBinary.path) else {
                status = "Full speed — CPU limiter helper missing"; retryAfter = now + 60; return
            }
            do {
                let process = Process()
                var descriptors: [Int32] = [0, 0]
                guard socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) == 0 else { throw POSIXError(.ENOBUFS) }
                let reader = FileHandle(fileDescriptor: descriptors[0], closeOnDealloc: true)
                let writer = FileHandle(fileDescriptor: descriptors[1], closeOnDealloc: true)
                guard fcntl(descriptors[0], F_SETFD, FD_CLOEXEC) == 0,
                      fcntl(descriptors[1], F_SETFD, FD_CLOEXEC) == 0 else { throw POSIXError(.EINVAL) }
                var suppress: Int32 = 1
                guard setsockopt(descriptors[1], SOL_SOCKET, SO_NOSIGPIPE, &suppress, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
                    throw POSIXError(.EINVAL)
                }
                process.executableURL = helperBinary
                process.arguments = [String(pid), binary.path, "5"]
                process.standardInput = reader
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                try process.run()
                try? reader.close()
                helper = process
                heartbeat = writer
            } catch {
                stop(); status = "Full speed — could not start CPU limiter"; retryAfter = now + 60; return
            }
        }
        do {
            try heartbeat?.write(contentsOf: Data([1]))
            status = "Idle CPU cap active — 5% of one core"
        } catch {
            stop(); retryAfter = now + 60; status = "Full speed — CPU limiter lease ended"
        }
    }

    private static func startTime(_ pid: Int32) -> UInt64? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: MemoryLayout<rusage_info_v4>.stride / MemoryLayout<rusage_info_t?>.stride) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return result == 0 ? info.ri_proc_start_abstime : nil
    }

    private func resumeVerifiedTarget() {
        guard let pid = targetPID, let binary = targetBinary, let started = targetStartTime,
              Self.startTime(pid) == started else { return }
        var bytes = [UInt8](repeating: 0, count: 4096 /* PROC_PIDPATHINFO_MAXSIZE: 4 * MAXPATHLEN */)
        let length = proc_pidpath(pid, &bytes, UInt32(bytes.count))
        guard length > 0 else { return }
        let path = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        guard URL(fileURLWithPath: path).resolvingSymlinksInPath().path == binary.resolvingSymlinksInPath().path else { return }
        kill(pid, SIGCONT)
    }

    public func stop() {
        // Terminate/resume before closing stdin, avoiding a write to a closed pipe.
        if let helper, helper.isRunning {
            helper.terminate()
            helper.waitUntilExit()
        }
        if helper != nil { resumeVerifiedTarget() }
        helper = nil
        try? heartbeat?.close(); heartbeat = nil
    }
}
