import AppKit
import Foundation
import SwiftUI
import ValheimServerCore
import UserNotifications

@MainActor
@Observable
final class AppModel {
    let legalAgreement: LegalAgreement?
    var hasAcceptedLegalAgreement: Bool
    var legalAcknowledgement = false
    var showsLegalDocuments = false
    private var didBootstrap = false
    var paths: ManagerPaths
    var config: ServerConfig
    var runState: ServerRunState = .stopped
    var connect = ConnectSnapshot()
    var logLines: [String] = []
    var backups: [BackupRecord] = []
    var statusMessage: String = "Stopped"
    var importWarning: String?
    var residentMegabytes: Double?
    var lastError: String?
    var lastWarning: String?
    var nextJobDescription: String?
    var agentStatus: LaunchAgentStatus = .missing
    var usingAgent = false
    var isPresentingSetup = false
    var sidebarSection: SidebarSection = .commandCenter
    var settingsSection: SettingsSection = .server
    var showsConsole = false
    var consoleFollowsOutput = true
    var consoleSearch = ""
    var isConfirmingUpdate = false
    var worldKeySearch = ""
    var showsCustomKeys = false
    var showsAdvancedWorldKeys = false
    var settingsSaveError: String?
    private var savedConfig: ServerConfig?

    var hasUnsavedSettings: Bool { config != savedConfig }

    var customKeyName = ""
    var customKeyValue = ""
    var setupWantsNewInstallation = false
    var setupSteamCMD: URL?
    var setupTermsReviewed = false
    var setupIsInstalling = false
    var setupInstallationError: String?
    var setupInstallationOutput: [String] = []

    var setupServerReady: Bool {
        ServerInstallation.hasServer(in: paths.installDirectory, relative: paths.serverRelativePath)
            && (FileManager.default.fileExists(atPath: paths.configFile.path)
                || FileManager.default.fileExists(atPath: paths.installationFile.path))
    }

    var setupServerName = "My Valheim Server"
    var setupWorldName = "Dedicated"
    var setupPassword = ""
    var setupPort = 2456
    var setupWorldIsValid: Bool {
        (try? ServerConfig(
            identity: Identity(name: setupServerName, worldName: setupWorldName, password: setupPassword),
            network: Network(port: setupPort)
        ).validated()) != nil
    }

    var setupImportConfig: ServerConfig {
        var selected = config
        selected.identity.name = setupServerName
        selected.identity.password = setupPassword
        selected.network.port = setupPort
        return selected
    }
    var setupImportIsValid: Bool { (try? setupImportConfig.validated()) != nil }

    var pendingRestore: BackupRecord?

    func bindConfig<Value>(_ keyPath: WritableKeyPath<ServerConfig, Value>) -> Binding<Value> {
        Binding(
            get: { self.config[keyPath: keyPath] },
            set: { self.config[keyPath: keyPath] = $0 }
        )
    }

    var canStopServer: Bool {
        [.starting, .running, .draining].contains(runState)
    }

    var canUpdateServer: Bool {
        [.stopped, .running].contains(runState) && !processController.isRunning && savedConfig != nil && setupServerReady
    }

    var canChangeWorld: Bool { runState == .stopped }

    func openSettings(_ section: SettingsSection) {
        settingsSection = section
        sidebarSection = .settings
    }

    private let processController = ServerProcessController()
    private let idleThrottle = IdleCPUThrottler()
    var idleThrottleStatus = "Available after the background agent is updated while stopped"
    private var pollTimer: Timer?
    private var joinSoundTracker = PlayerJoinSoundTracker()
    private var joinSound: NSSound?
    var playsPlayerJoinSound = UserDefaults.standard.object(forKey: "playsPlayerJoinSound") as? Bool ?? true {
        didSet { UserDefaults.standard.set(playsPlayerJoinSound, forKey: "playsPlayerJoinSound") }
    }

    private func observePlayerJoins(session: String) {
        let joined = joinSoundTracker.observe(session: session, sequence: connect.characterJoinSequence)
        guard joined, playsPlayerJoinSound else { return }
        let sound = NSSound(named: "Pop")
        sound?.volume = 0.35
        joinSound = sound
        sound?.play()
    }


    init(paths: ManagerPaths = .default()) {
        let agreement = Bundle.main.resourceURL.flatMap { try? LegalAgreement(directory: $0.appendingPathComponent("Legal")) }
        self.legalAgreement = agreement
        self.hasAcceptedLegalAgreement = agreement?.isAccepted(in: .standard) ?? false
        self.paths = paths
        self.config = ServerConfig(identity: Identity(name: "My Valheim Server", worldName: "Dedicated", password: ""))
        processController.onLogLine = { [weak self] line in
            Task { @MainActor in
                self?.handleLocalLog(line)
            }
        }
        processController.onExit = { [weak self] _ in
            Task { @MainActor in
                self?.idleThrottle.reset()
                self?.processController.clearIfExited()
                self?.runState = .stopped
                self?.connect = ConnectSnapshot(localAddresses: LocalAddresses.ipv4())
                self?.residentMegabytes = nil
                self?.statusMessage = "Stopped"
            }
        }
    }

    func acceptLegalAgreement() {
        guard legalAcknowledgement, let legalAgreement else { return }
        legalAgreement.accept(in: .standard)
        hasAcceptedLegalAgreement = true
        bootstrap()
    }

    func bootstrap() {
        guard hasAcceptedLegalAgreement, !didBootstrap else { return }
        didBootstrap = true
        do {
            try paths.ensureDirectories()
            if let installation = try ServerInstallation.load(from: paths) {
                paths = installation.applying(to: paths)
            }
            connect.localAddresses = LocalAddresses.ipv4()
            if FileManager.default.fileExists(atPath: paths.configFile.path) {
                config = try ConfigStore.load(from: paths.configFile)
                savedConfig = config
            } else {
                isPresentingSetup = true
                requestNotifications()
                startPolling()
                return
            }
            config.network.saveDirectory = paths.saves.path
            config.network.crossplay = true
            if !setupServerReady {
                setupServerName = config.identity.name
                setupWorldName = config.identity.worldName
                setupPassword = config.identity.password
                setupPort = config.network.port
                isPresentingSetup = true
            }
            backups = (try? BackupService.list(in: paths.backups)) ?? []
            requestNotifications()
            startPolling()
            refreshFromAgent()
            takeInitialSnapshotIfNeeded()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func chooseExistingServer() {
        guard !setupIsInstalling, requireStoppedServer() else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose the installed macOS dedicated-server folder. Its files will stay in place."
        panel.begin { [weak self] response in
            guard response == .OK, let folder = panel.url else { return }
            Task { @MainActor in
                guard let self else { return }
                do {
                    let record = try ServerInstallation.locate(in: folder, steamCMD: self.paths.steamCMD)
                    try self.selectInstallation(record)
                } catch {
                    self.setupInstallationError = error.localizedDescription
                }
            }
        }
    }

    func chooseSteamCMDForUpdates() {
        guard requireStoppedServer() else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose an official steamcmd.sh or steamcmd executable for server updates."
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                guard let self else { return }
                do {
                    guard self.requireStoppedServer() else { return }
                    try ServerInstaller.validateSteamCMD(url)
                    let record = ServerInstallation(steamCMDPath: url.path, directoryPath: self.paths.installDirectory.path, executableRelativePath: self.paths.serverRelativePath)
                    try record.save(to: self.paths)
                    self.paths = record.applying(to: self.paths)
                    self.lastError = nil
                    self.statusMessage = "SteamCMD location saved."
                } catch { self.lastError = error.localizedDescription }
            }
        }
    }

    func chooseSetupSteamCMD() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose steamcmd.sh from the official SteamCMD archive you downloaded and extracted."
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                self?.setupSteamCMD = url
                self?.setupInstallationError = nil
            }
        }
    }

    func installNewServer() {
        guard !setupIsInstalling, requireStoppedServer() else { return }
        guard setupTermsReviewed, let steamCMD = setupSteamCMD else {
            setupInstallationError = "Choose SteamCMD and review the linked terms before installing."
            return
        }
        setupIsInstalling = true
        setupInstallationError = nil
        setupInstallationOutput = []
        let installPaths = paths
        Task {
            do {
                let record = try await Task.detached {
                    try ServerInstaller.installNew(steamCMD: steamCMD, paths: installPaths) { line in
                        Task { @MainActor in
                            self.setupInstallationOutput.append(LogPrivacy.redacted(line))
                            if self.setupInstallationOutput.count > 100 {
                                self.setupInstallationOutput.removeFirst(self.setupInstallationOutput.count - 100)
                            }
                        }
                    }
                }.value
                try selectInstallation(record)
            } catch {
                setupInstallationError = error.localizedDescription
            }
            setupIsInstalling = false
        }
    }

    private func selectInstallation(_ record: ServerInstallation) throws {
        guard requireStoppedServer() else {
            throw InstallationError.serverMustBeStopped
        }
        try record.save(to: paths)
        paths = record.applying(to: paths)
        setupWantsNewInstallation = false
        setupInstallationError = nil
        lastError = nil
        statusMessage = "Server files are ready. Configure or import a world to finish setup."
    }

    func startServer() {
        guard savedConfig != nil, FileManager.default.fileExists(atPath: paths.configFile.path), setupServerReady else {
            isPresentingSetup = true
            return
        }
        guard runState == .stopped, !processController.isRunning else { return }
        lastError = nil
        guard ServerInstallation.hasServer(in: paths.installDirectory, relative: paths.serverRelativePath) else {
            lastError = "Dedicated server binary missing at \(paths.serverBinary.path)"
            return
        }
        do {
            try paths.ensureDirectories()
            config.network.saveDirectory = paths.saves.path
            try persistConfig()
            if installAgentIfPossible() {
                try AgentMailbox.enqueue(.start, in: paths)
                runState = .starting
                statusMessage = "Starting via background agent…"
                usingAgent = true
                return
            }
            guard lastError == nil else { return }
            try startLocalProcess()
        } catch {
            runState = .stopped
            lastError = error.localizedDescription
        }
    }

    private func requestAgentCommand(_ command: AgentCommand) -> Bool {
        do {
            try AgentMailbox.enqueue(command, in: paths)
            lastError = nil
            return true
        } catch {
            lastError = "Could not send the request to the background agent. \(error.localizedDescription)"
            statusMessage = "Request failed"
            return false
        }
    }

    func stopServer() {
        statusMessage = "Stopping…"
        notify("Valheim server is shutting down.")
        if !processController.isRunning, usingAgent || agentIsLive {
            guard requestAgentCommand(.stop) else { return }
            runState = .stopping
            return
        }
        runState = .stopping
        idleThrottle.stop()
        processController.interrupt()
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            guard let self, self.runState == .stopping else { return }
            self.statusMessage = "Stop timed out — still waiting for a graceful save."
        }
    }

    func backupNow(tag: String? = nil) {
        if !processController.isRunning, agentIsLive {
            guard requestAgentCommand(.backup(tag: tag)) else { return }
            statusMessage = "Backup requested…"
            return
        }
        do {
            if let record = try BackupService.snapshot(
                worldName: config.identity.worldName,
                worldsLocal: paths.worldsLocal,
                backupsRoot: paths.backups,
                keepUnique: config.operations.backup.keepUniqueCount,
                tag: tag
            ) {
                statusMessage = "Backup saved (\(record.manifest.sha256.prefix(8))…)"
            } else {
                statusMessage = "Backup skipped — world unchanged."
            }
            lastError = nil
            backups = try BackupService.list(in: paths.backups)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func restore(_ record: BackupRecord) {
        guard requireStoppedServer() else { return }
        if agentIsLive {
            guard requestAgentCommand(.restore(folderName: record.folder.lastPathComponent)) else { return }
            statusMessage = "Restore requested…"
            return
        }
        do {
            try BackupService.restore(
                worldName: config.identity.worldName,
                from: record.folder,
                worldsLocal: paths.worldsLocal,
                backupsRoot: paths.backups
            )
            backups = try BackupService.list(in: paths.backups)
            statusMessage = "Restored \(record.manifest.worldName) from \(record.folder.lastPathComponent)"
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func persistConfig() throws {
        try ConfigStore.saveIfUnchanged(config, replacing: savedConfig, to: paths.configFile)
        savedConfig = config
        settingsSaveError = nil
    }

    func saveSettings() {
        settingsSaveError = nil
        do {
            config.network.crossplay = true
            config.network.saveDirectory = paths.saves.path
            try persistConfig()
            if processController.isRunning { updateLocalThrottle() }
            lastError = nil
            statusMessage = runState == .stopped
                ? "Settings saved. Start the server to apply launch settings and world keys."
                : "Settings saved. Launch settings and world keys apply on the next start."
        } catch {
            settingsSaveError = error.localizedDescription
        }
    }

    func createNewWorld(serverName: String, worldName: String, password: String, port: Int) {
        guard requireStoppedServer() else { return }
        guard setupServerReady else {
            setupInstallationError = "Choose or install the dedicated-server files first."
            return
        }
        lastError = nil
        do {
            config = ServerConfig(
                identity: Identity(name: serverName, worldName: worldName, password: password),
                network: Network(port: port, crossplay: true, saveDirectory: paths.saves.path)
            )
            try paths.ensureDirectories()
            try persistConfig()
            isPresentingSetup = false
            statusMessage = "New world \(worldName) will be created the first time you Start the server."
        } catch {
            lastError = error.localizedDescription
        }
    }

    func importWorld(from url: URL) {
        guard requireStoppedServer() else { return }
        lastError = nil
        do {
            try paths.ensureDirectories()
            var selected = isPresentingSetup ? setupImportConfig : config
            try WorldImporter.importUserSelected(from: url, into: paths, config: &selected)
            selected.network.saveDirectory = paths.saves.path
            selected.network.crossplay = true
            try ConfigStore.saveIfUnchanged(selected, replacing: savedConfig, to: paths.configFile)
            savedConfig = selected
            config = selected
            backups = (try? BackupService.list(in: paths.backups)) ?? []
            isPresentingSetup = false
            statusMessage = "Imported world \(config.identity.worldName)."
        } catch {
            lastError = error.localizedDescription
        }
    }

    func pickAndImportWorld() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose a dedicated-server folder, a worlds_local folder, or a world folder."
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                self?.importWorld(from: url)
            }
        }
    }

    func revealWorldFiles() {
        guard (try? WorldPairValidator.validateName(config.identity.worldName)) != nil else {
            lastError = ServerConfigError.invalidWorldName.localizedDescription
            return
        }
        reveal(liveWorldURL)
    }

    func revealBackups() {
        reveal(paths.backups)
    }

    var worldFilesExist: Bool {
        let folder = paths.worldsLocal.appendingPathComponent(config.identity.worldName)
        let db = paths.worldsLocal.appendingPathComponent("\(config.identity.worldName).db")
        return FileManager.default.fileExists(atPath: folder.path)
            || FileManager.default.fileExists(atPath: db.path)
    }

    var liveWorldURL: URL {
        let folder = paths.worldsLocal.appendingPathComponent(config.identity.worldName)
        if FileManager.default.fileExists(atPath: folder.path) {
            return folder
        }
        return paths.worldsLocal
    }

    private func reveal(_ url: URL) {
        guard (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeDirectory,
              NSWorkspace.shared.open(url) else {
            lastError = "Unable to open the managed folder. Check its location and permissions."
            return
        }
    }

    func updateServer() {
        guard !processController.isRunning else {
            lastError = "Stop the server running in this window before updating."
            return
        }
        if agentIsLive || installAgentIfPossible() {
            guard requestAgentCommand(.update) else { return }
            runState = .updating
            statusMessage = "Update requested…"
            return
        }
        lastError = "Install the background agent, or keep this window open, to run SteamCMD updates."
    }

    func installBackgroundAgent() {
        guard requireStoppedServer() else { return }
        lastError = nil
        if installAgentIfPossible() {
            statusMessage = "Background agent installed. The server can keep running after you quit."
            agentStatus = LaunchAgentInstaller.status(paths: paths)
        } else if lastError == nil {
            lastError = "Could not find ValheimServerAgent next to this app. Build with `swift build` first."
        }
    }

    func refreshBackgroundAgent() {
        guard requireStoppedServer() else { return }
        guard let source = LaunchAgentInstaller.sourceBinary() else {
            lastError = "The updated background agent is missing from this app."; return
        }
        do {
            try LaunchAgentInstaller.install(paths: paths, sourceBinary: source)
            usingAgent = true
            agentStatus = .loaded
            statusMessage = "Background agent updated. Start the server when ready."
            lastError = nil
        } catch { lastError = error.localizedDescription }
    }

    func removeBackgroundAgent() {
        guard requireStoppedServer() else { return }
        lastError = nil
        do {
            try AgentMailbox.writeDesired(DesiredState(wantRunning: false), to: paths)
            try LaunchAgentInstaller.uninstall(paths: paths)
            usingAgent = false
            agentStatus = .missing
            statusMessage = "Background agent removed. The server will stop if you quit this window."
        } catch {
            lastError = error.localizedDescription
        }
    }

    private var agentIsLive: Bool {
        guard let snapshot = try? AgentMailbox.readSnapshot(from: paths) else { return false }
        return !snapshot.isStale
    }

    @discardableResult
    private func installAgentIfPossible() -> Bool {
        guard !processController.isRunning else {
            lastError = "Stop the server running in this window before installing or using the background agent."
            return false
        }
        agentStatus = LaunchAgentInstaller.status(paths: paths)
        if agentStatus == .loaded { return true }
        guard let source = LaunchAgentInstaller.sourceBinary() else { return false }
        do {
            try LaunchAgentInstaller.install(paths: paths, sourceBinary: source)
            agentStatus = LaunchAgentInstaller.status(paths: paths)
            usingAgent = agentStatus == .loaded
            return usingAgent
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    private func startLocalProcess() throws {
        if config.world.preset.map(LaunchArguments.isLaunchPreset) == false {
            config.world.preset = nil
        }
        try SteamRuntime.linkLibraries(
            from: paths.steamCMD.deletingLastPathComponent(),
            into: paths.serverWorkingDirectory
        )
        let arguments = LaunchArguments.argv(from: try config.validated())
        runState = .starting
        statusMessage = "Starting in this window — install the background agent to survive quit."
        idleThrottle.reset()
        connect = ConnectSnapshot(localAddresses: LocalAddresses.ipv4())
        usingAgent = false
        try processController.start(
            binary: paths.serverBinary,
            workingDirectory: paths.serverWorkingDirectory,
            arguments: arguments,
            environment: SteamRuntime.environment(steamRoot: paths.steamCMD.deletingLastPathComponent())
        )
    }

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshFromAgent()
            }
        }
    }

    private func takeInitialSnapshotIfNeeded() {
        let paths = paths
        let worldName = config.identity.worldName
        let keepUnique = config.operations.backup.keepUniqueCount
        Task.detached {
            let existing = (try? BackupService.list(in: paths.backups)) ?? []
            if !existing.contains(where: { $0.manifest.worldName == worldName && $0.manifest.tagged == nil }) {
                _ = try? BackupService.snapshot(
                    worldName: worldName,
                    worldsLocal: paths.worldsLocal,
                    backupsRoot: paths.backups,
                    keepUnique: keepUnique
                )
            }
            let backups = (try? BackupService.list(in: paths.backups)) ?? []
            let status = LaunchAgentInstaller.status(paths: paths)
            await MainActor.run {
                self.backups = backups
                self.agentStatus = status
            }
        }
    }

    private func refreshFromAgent() {
        backups = (try? BackupService.list(in: paths.backups)) ?? []
        // A local process owns its logs and connection state through its callbacks.
        // An idle agent must not overwrite that session on the next poll.
        if processController.isRunning {
            updateLocalThrottle()
            usingAgent = false
            residentMegabytes = processController.processIdentifier.flatMap {
                ProcessSampler.commandCenterMegabytes(serverPID: $0)
            }
            return
        }

        let password = savedConfig?.identity.password
        logLines = AgentMailbox.readRecentLogs(from: paths).map { LogPrivacy.redacted($0, password: password) }
        guard let snapshot = try? AgentMailbox.readSnapshot(from: paths), !snapshot.isStale else {
            if usingAgent {
                statusMessage = "Background agent is not responding."
            }
            return
        }

        usingAgent = true
        agentStatus = .loaded
        runState = snapshot.runState
        residentMegabytes = snapshot.residentMegabytes
        lastError = snapshot.lastError
        lastWarning = snapshot.lastWarning
        nextJobDescription = snapshot.nextJobDescription
        statusMessage = snapshot.statusMessage
        // The agent has already parsed the current session. Replaying historical
        // logs here can resurrect old players, addresses, or a previous join code.
        idleThrottleStatus = snapshot.idleThrottleStatus ?? "Update the background agent while stopped to use idle throttling"
        connect = snapshot.connect
        observePlayerJoins(session: "agent-\(snapshot.pid ?? 0)")
        if connect.localAddresses.isEmpty {
            connect.localAddresses = LocalAddresses.ipv4()
        }
    }

    private func requireStoppedServer() -> Bool {
        guard runState == .stopped, !processController.isRunning else {
            lastError = "Wait until the server is stopped before changing world files or removing the background agent."
            return false
        }
        if usingAgent || LaunchAgentInstaller.status(paths: paths) == .loaded {
            guard let snapshot = try? AgentMailbox.readSnapshot(from: paths),
                  !snapshot.isStale, snapshot.runState == .stopped, !snapshot.wantRunning else {
                lastError = "Wait for the background agent to confirm the server is stopped."
                return false
            }
        }
        return true
    }

    private func updateLocalThrottle() {
        idleThrottle.update(pid: processController.processIdentifier, binary: paths.serverBinary,
                            enabled: (savedConfig ?? config).operations.idleCPUThrottlingEnabled,
                            allow: runState == .running)
        idleThrottleStatus = idleThrottle.status
    }

    private func handleLocalLog(_ line: String) {
        idleThrottle.observe(line)
        logLines.append(line)
        if logLines.count > 600 {
            logLines.removeFirst(logLines.count - 400)
        }
        let soundSession = "local-\(processController.processIdentifier ?? 0)"
        observePlayerJoins(session: soundSession)
        LogParser.apply(line, to: &connect)
        observePlayerJoins(session: soundSession)
        if connect.isConnected, runState == .starting || runState == .running {
            runState = .running
            statusMessage = "Running"
        }
        if line.localizedCaseInsensitiveContains("world saved"), runState == .stopping {
            statusMessage = "World saved, waiting for exit…"
        }
    }

    private func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notify(_ body: String) {
        let content = UNMutableNotificationContent()
        content.title = "Unofficial Valheim Server Manager"
        content.body = body
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
        DesktopNotifier.post(title: "Unofficial Valheim Server Manager", body: body)
    }

}
