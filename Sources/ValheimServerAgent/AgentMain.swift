import Foundation
import IOKit.pwr_mgt
import ValheimServerCore

@main
enum AgentMain {
    static func main() {
        let runtime = AgentRuntime()
        guard runtime.start() else { return }
        RunLoop.main.run()
    }
}

final class AgentRuntime: @unchecked Sendable {
    private var paths: ManagerPaths
    private let processController = ServerProcessController()
    private let idleThrottle = IdleCPUThrottler()
    private var config: ServerConfig
    private var hasValidSavedConfig = false
    private var desired = DesiredState()
    private var memory = ScheduleMemory()
    private var snapshot = AgentSnapshot()
    private var connect = ConnectSnapshot()
    private var afterStop: AfterStop = .stayDown
    private var sleepAssertion: IOPMAssertionID = 0
    private var lastMetricsAt = Date.distantPast
    private var lastStartAt = Date.distantPast

    private enum AfterStop {
        case stayDown
        case startAgain
        case update
    }

    init(paths: ManagerPaths = .default()) {
        self.paths = paths
        self.config = ServerConfig(identity: Identity(name: "My Valheim Server", worldName: "Dedicated", password: ""))
        processController.onLogLine = { [weak self] line in
            DispatchQueue.main.async {
                self?.handleLog(line)
            }
        }
        processController.onExit = { [weak self] _ in
            DispatchQueue.main.async {
                self?.idleThrottle.reset()
                self?.processController.clearIfExited()
            }
        }
    }

    func start() -> Bool {
        do { try paths.ensureDirectories() } catch { return false }
        reloadConfig()
        desired = (try? AgentMailbox.readDesired(from: paths)) ?? DesiredState()
        memory = (try? AgentMailbox.readSchedule(from: paths)) ?? ScheduleMemory()
        if memory.lastBackupAt == nil,
           let latest = try? BackupService.list(in: paths.backups).first(where: { $0.manifest.tagged == nil && $0.manifest.worldName == config.identity.worldName }) {
            memory.lastBackupAt = latest.manifest.createdAt
        }
        connect.localAddresses = LocalAddresses.ipv4()
        snapshot.statusMessage = desired.wantRunning ? "Agent ready" : "Stopped"
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.tick()
        }
        tick()
        return true
    }

    private func tick() {
        reloadConfig()
        handleCommands()
        finishStopIfNeeded()
        reconcileProcess()
        sampleMetricsIfNeeded()
        applySchedule()
        idleThrottle.update(pid: processController.processIdentifier, binary: paths.serverBinary,
                            enabled: config.operations.idleCPUThrottlingEnabled, allow: snapshot.runState == .running)
        snapshot.idleThrottleStatus = idleThrottle.status
        publish()
    }

    private func reloadConfig() {
        hasValidSavedConfig = false
        do {
            if !processController.isRunning, let record = try ServerInstallation.load(from: paths) {
                paths = record.applying(to: paths)
            }
            config = try ConfigStore.load(from: paths.configFile)
            config.network.saveDirectory = paths.saves.path
            config.network.crossplay = true
            hasValidSavedConfig = true
        } catch {
            snapshot.lastError = "Check the saved installation and server settings before starting or scheduling tasks."
        }
    }

    private func handleCommands() {
        let commands = (try? AgentMailbox.drain(in: paths)) ?? []
        for command in commands {
            guard hasValidSavedConfig || command == .stop else { continue }
            switch command {
            case .start:
                desired.wantRunning = true
                afterStop = .startAgain
                persistDesired()
                snapshot.statusMessage = "Starting…"
            case .stop:
                desired.wantRunning = false
                afterStop = .stayDown
                persistDesired()
                if processController.isRunning {
                    snapshot.runState = .stopping
                    snapshot.statusMessage = "Stopping…"
                    interruptServer()
                    notify("Valheim server is shutting down.")
                } else {
                    snapshot.runState = .stopped
                    snapshot.statusMessage = "Stopped"
                }
            case .backup(let tag):
                backup(tag: tag)
            case .restore(let folderName):
                guard !processController.isRunning, !desired.wantRunning,
                      snapshot.runState == .stopped else {
                    snapshot.lastError = "Restore cancelled. Stop the server and select the backup again."
                    continue
                }
                restore(folderName)
            case .update:
                beginUpdate()
            }
        }
    }

    private func finishStopIfNeeded() {
        guard !processController.isRunning else { return }
        processController.clearIfExited()
        setSleepAssertion(false)

        switch afterStop {
        case .stayDown:
            if snapshot.runState == .stopping || snapshot.runState == .draining {
                snapshot.runState = .stopped
                snapshot.statusMessage = "Stopped"
                snapshot.pid = nil
            }
        case .startAgain:
            if desired.wantRunning {
                startServer()
            }
            afterStop = .stayDown
        case .update:
            guard runSteamCMD() else { afterStop = .stayDown; return }
            afterStop = desired.wantRunning ? .startAgain : .stayDown
            if case .startAgain = afterStop {
                startServer()
                afterStop = .stayDown
            } else {
                snapshot.runState = .stopped
            }
        }
    }

    private func reconcileProcess() {
        if desired.wantRunning,
           !processController.isRunning,
           snapshot.runState != .updating,
           snapshot.runState != .stopping,
           case .stayDown = afterStop {
            if Date().timeIntervalSince(lastStartAt) < 20 {
                snapshot.statusMessage = "Startup failed, waiting before retry…"
                return
            }
            startServer()
        }
    }

    private func startServer() {
        guard hasValidSavedConfig else { snapshot.runState = .stopped; return }
        guard ServerInstallation.hasServer(in: paths.installDirectory, relative: paths.serverRelativePath) else {
            snapshot.lastError = "Dedicated server binary missing at \(paths.serverBinary.path)"
            snapshot.runState = .stopped
            return
        }
        do {
            try paths.ensureDirectories()
            config.network.saveDirectory = paths.saves.path
            if config.world.preset.map(LaunchArguments.isLaunchPreset) == false {
                config.world.preset = nil
            }
            try SteamRuntime.linkLibraries(
                from: paths.steamCMD.deletingLastPathComponent(),
                into: paths.serverWorkingDirectory
            )
            let arguments = LaunchArguments.argv(from: try config.validated())
            snapshot.runState = .starting
            snapshot.statusMessage = "Starting…"
            snapshot.lastError = nil
            idleThrottle.reset()
            connect = ConnectSnapshot(localAddresses: connect.localAddresses)
            lastStartAt = Date()
            try processController.start(
                binary: paths.serverBinary,
                workingDirectory: paths.serverWorkingDirectory,
                arguments: arguments,
                environment: SteamRuntime.environment(steamRoot: paths.steamCMD.deletingLastPathComponent())
            )
            snapshot.pid = processController.processIdentifier
            setSleepAssertion(true)
        } catch ServerProcessError.alreadyRunning {
            snapshot.runState = .running
            snapshot.pid = processController.processIdentifier
        } catch {
            snapshot.runState = .stopped
            snapshot.lastError = error.localizedDescription
        }
    }

    private func beginUpdate() {
        guard hasValidSavedConfig else { return }
        notify(WarningNotifier.message(minutesRemaining: 1, action: "update"))
        snapshot.runState = .updating
        snapshot.statusMessage = "Updating dedicated server…"
        if processController.isRunning {
            afterStop = .update
            interruptServer()
        } else {
            guard runSteamCMD() else { return }
            if desired.wantRunning {
                startServer()
            } else {
                snapshot.runState = .stopped
            }
        }
    }

    @discardableResult
    private func runSteamCMD() -> Bool {
        do {
            guard hasValidSavedConfig else { throw InstallationError.invalidRecord }
            try ServerUpdater.run(paths: paths, worldName: config.identity.worldName,
                                  keepUnique: config.operations.backup.keepUniqueCount) { [weak self] line in
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    AgentMailbox.appendLog(LogPrivacy.redacted(line), to: self.paths)
                }
            }
            snapshot.statusMessage = "Update finished."
            snapshot.lastError = nil
            SchedulePlanner.markFired(.update, in: &memory, at: Date())
            persistSchedule()
            return true
        } catch {
            // Suppress reconciliation/restart after any backup or updater failure.
            desired.wantRunning = false
            afterStop = .stayDown
            persistDesired()
            snapshot.runState = .stopped
            snapshot.statusMessage = "Update failed; server left stopped."
            snapshot.lastError = error.localizedDescription
            SchedulePlanner.markFired(.update, in: &memory, at: Date())
            persistSchedule()
            return false
        }
    }

    private func backup(tag: String?) {
        snapshot.lastWarning = nil
        do {
            if let record = try BackupService.snapshot(
                worldName: config.identity.worldName,
                worldsLocal: paths.worldsLocal,
                backupsRoot: paths.backups,
                keepUnique: config.operations.backup.keepUniqueCount,
                tag: tag
            ) {
                snapshot.statusMessage = "Backup saved (\(record.manifest.sha256.prefix(8))…)"
            } else {
                snapshot.statusMessage = "Backup skipped — world unchanged."
            }
            snapshot.lastError = nil
            SchedulePlanner.markFired(.backup, in: &memory, at: Date())
            persistSchedule()
        } catch {
            snapshot.lastError = error.localizedDescription
            SchedulePlanner.markFired(.backup, in: &memory, at: Date())
            persistSchedule()
        }
    }

    private func restore(_ folderName: String) {
        let folder = paths.backups.appendingPathComponent(folderName)
        do {
            try WorldPairValidator.validateName(folderName)
            try BackupService.restore(
                worldName: config.identity.worldName,
                from: folder,
                worldsLocal: paths.worldsLocal,
                backupsRoot: paths.backups
            )
            snapshot.statusMessage = "Restored \(config.identity.worldName) from \(folderName)"
        } catch {
            snapshot.lastError = error.localizedDescription
        }
    }

    private func applySchedule() {
        guard hasValidSavedConfig else { return }
        guard snapshot.runState == .running, processController.isRunning else { return }
        let decision = SchedulePlanner.decide(
            now: Date(),
            operations: config.operations,
            memory: memory,
            playerCount: connect.playerCount
        )
        memory = decision.memory
        snapshot.nextJobDescription = decision.nextDescription
        for warning in decision.warnings {
            let message = WarningNotifier.message(minutesRemaining: warning.minutes, action: warning.action.rawValue)
            snapshot.lastWarning = message
            snapshot.statusMessage = message
            notify(message)
        }
        persistSchedule()
        guard let fire = decision.fire else { return }
        switch fire {
        case .backup:
            backup(tag: nil)
        case .restart:
            snapshot.runState = .draining
            snapshot.statusMessage = "Scheduled restart…"
            SchedulePlanner.markFired(.restart, in: &memory, at: Date())
            persistSchedule()
            if processController.isRunning {
                afterStop = desired.wantRunning ? .startAgain : .stayDown
                interruptServer()
            }
        case .update:
            beginUpdate()
        }
    }

    private func sampleMetricsIfNeeded() {
        guard let pid = processController.processIdentifier else {
            snapshot.pid = nil
            snapshot.residentMegabytes = nil
            return
        }
        snapshot.pid = pid
        guard Date().timeIntervalSince(lastMetricsAt) >= 10 else { return }
        lastMetricsAt = Date()
        snapshot.residentMegabytes = ProcessSampler.commandCenterMegabytes(serverPID: pid)
        if let used = snapshot.residentMegabytes, used > Double(config.operations.ramBudgetMegabytes) {
            snapshot.statusMessage = String(
                format: "RAM %.0f MB is over the %d MB budget",
                used,
                config.operations.ramBudgetMegabytes
            )
        }
    }

    private func interruptServer() {
        idleThrottle.stop()
        processController.interrupt()
    }

    private func handleLog(_ line: String) {
        idleThrottle.observe(line)
        AgentMailbox.appendLog(line, to: paths)
        LogParser.apply(line, to: &connect)
        if connect.isConnected, snapshot.runState == .starting || snapshot.runState == .running {
            snapshot.runState = .running
            snapshot.statusMessage = "Running"
        }
        if line.localizedCaseInsensitiveContains("world saved"), snapshot.runState == .stopping {
            snapshot.statusMessage = "World saved, waiting for exit…"
        }
    }

    private func publish() {
        if !processController.isRunning {
            connect = ConnectSnapshot(localAddresses: connect.localAddresses)
        }
        snapshot.connect = connect
        snapshot.wantRunning = desired.wantRunning
        snapshot.agentAlive = true
        snapshot.updatedAt = Date()
        if !processController.isRunning, snapshot.runState == .running {
            snapshot.runState = .stopped
        }
        try? AgentMailbox.writeSnapshot(snapshot, to: paths)
    }

    private func persistDesired() {
        try? AgentMailbox.writeDesired(desired, to: paths)
    }

    private func persistSchedule() {
        try? AgentMailbox.writeSchedule(memory, to: paths)
    }

    private func notify(_ body: String) {
        AgentMailbox.appendLog("[manager] \(body)", to: paths)
        DesktopNotifier.post(title: "Unofficial Valheim Server Manager", body: body)
    }

    private func setSleepAssertion(_ enabled: Bool) {
        if enabled, sleepAssertion == 0 {
            IOPMAssertionCreateWithName(
                kIOPMAssertionTypeNoIdleSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Valheim dedicated server" as CFString,
                &sleepAssertion
            )
        } else if !enabled, sleepAssertion != 0 {
            IOPMAssertionRelease(sleepAssertion)
            sleepAssertion = 0
        }
    }
}
