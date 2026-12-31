import SwiftUI
import ValheimServerCore

enum SettingsSection: String, CaseIterable, Identifiable {
    case server, gameplay, automation, app
    var id: String { rawValue }
    var title: String {
        switch self {
        case .server: "Server"
        case .gameplay: "World Keys"
        case .automation: "Automation"
        case .app: "App"
        }
    }
    var subtitle: String {
        switch self {
        case .server: "Name, password, and how players find your server."
        case .gameplay: "Tune portals, building, combat, and survival for this world."
        case .automation: "Automatic restarts, updates, and world protection. Times use this Mac’s local time."
        case .app: "Background operation, memory budget, and Mac notifications."
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Settings category", selection: Binding(
                    get: { model.settingsSection },
                    set: { model.settingsSection = $0 }
                )) {
                    ForEach(SettingsSection.allCases) { section in
                        Text(section.title).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(model.settingsSection.subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            Form {
                switch model.settingsSection {
                case .server: ServerSettings()
                case .gameplay:
                    Section("World keys") {
                        if model.canChangeWorld {
                            Label("Save your changes, then start the server to apply them.", systemImage: "info.circle")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        } else {
                            Label {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Stop the server to edit world keys.")
                                        .fontWeight(.semibold)
                                    Text("Use Stop server above. Editing unlocks when shutdown finishes and the status reads Stopped.")
                                }
                            } icon: {
                                Image(systemName: "lock.fill")
                            }
                            .font(.callout)
                            .padding(.vertical, 4)
                        }
                        WorldKeysEditor()
                            .disabled(!model.canChangeWorld)
                            .help(model.canChangeWorld ? "Saved world keys apply on the next start." : "World keys are locked. Stop the server and wait for shutdown to finish before editing.")
                    }
                case .automation: AutomationSettings()
                case .app: AppSettings()
                }
            }
            .formStyle(.grouped)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SettingsSaveBar()
        }
    }
}

struct ServerSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section("Identity & access") {
            TextField("Server name", text: model.bindConfig(\.identity.name))
            SecureField("Server join password", text: model.bindConfig(\.identity.password))
            Text("Use at least 5 characters. The password cannot be part of the server name.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Section("Network") {
            TextField("Game port", value: model.bindConfig(\.network.port), format: .number)
            Toggle("List in community browser", isOn: model.bindConfig(\.network.isPublic))
            LabeledContent("Crossplay", value: "Enabled")
            Text("Steam, Xbox, and App Store players can join. Share the join code from Overview; LAN connections are unavailable with crossplay.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Section("Current world") {
            LabeledContent("World", value: model.config.identity.worldName)
            Button("Manage world & backups") { model.sidebarSection = .backups }
                .buttonStyle(.link)
        }
    }
}

struct SettingsSaveBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Label(
                        model.hasUnsavedSettings ? "Unsaved changes" : "All changes saved",
                        systemImage: model.hasUnsavedSettings ? "pencil.circle" : "checkmark.circle"
                    )
                    .font(.headline)
                    Text("Server and world keys apply on next start. Automation and app settings update after saving.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Save settings") { model.saveSettings() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.hasUnsavedSettings)
                    .keyboardShortcut("s", modifiers: .command)
            }
            if model.hasUnsavedSettings, let error = model.settingsSaveError {
                Label(error, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
        .padding(16)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

struct ConsolePane: View {
    @Environment(AppModel.self) private var model

    private var visibleLines: [String] {
        let query = model.consoleSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? model.logLines : model.logLines.filter { $0.localizedStandardContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Label("Console", systemImage: "terminal")
                    .font(.headline)
                TextField("Filter log output", text: Binding(
                    get: { model.consoleSearch },
                    set: { model.consoleSearch = $0 }
                ))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 280)
                Spacer()
                Toggle("Follow output", isOn: Binding(
                    get: { model.consoleFollowsOutput },
                    set: { model.consoleFollowsOutput = $0 }
                ))
                .toggleStyle(.checkbox)
                Button { model.showsConsole = false } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help("Hide console")
                .accessibilityLabel("Hide console")
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if visibleLines.isEmpty {
                            Text(model.consoleSearch.isEmpty ? "Server output will appear here." : "No log lines match this filter.")
                                .foregroundStyle(.secondary)
                                .padding(8)
                        }
                        ForEach(Array(visibleLines.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                        }
                        Color.clear.frame(height: 1).id("console-bottom")
                    }
                    .padding(8)
                }
                .onChange(of: model.logLines) { follow(proxy) }
                .onChange(of: model.consoleFollowsOutput) { follow(proxy) }
                .onChange(of: model.consoleSearch) { follow(proxy) }
                .onAppear { follow(proxy) }
            }
            .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 6))
        }
        .padding(16)
    }

    private func follow(_ proxy: ScrollViewProxy) {
        if model.consoleFollowsOutput { proxy.scrollTo("console-bottom", anchor: .bottom) }
    }
}

enum WorldKeyCategory: String, CaseIterable, Identifiable {
    case travel = "Portals & exploration"
    case building = "Building & resources"
    case survival = "Stamina & survival"
    case progression = "Death & progression"
    case combat = "Combat & raids"
    case advanced = "Advanced: world level"
    var id: String { rawValue }

    func contains(_ name: String) -> Bool {
        switch self {
        case .travel: ["teleportall", "nomap", "noportals", "nobossportals"].contains(name)
        case .building: ["noworkbench", "dungeonbuild", "nobuildcost", "nocraftcost", "allpiecesunlocked", "allrecipesunlocked", "resourcerate", "nopseudodrops", "nobuildingfall", "noheavysnow", "allheavysnow"].contains(name)
        case .survival: ["fire", "staminarate", "movestaminarate", "staminaregenrate", "eitrrate", "durabilityrate", "foodrate", "adrenalinerate", "carryweightrate"].contains(name)
        case .progression: ["deathkeepinventory", "deathkeepequip", "deathdeleteunequipped", "deathdeleteitems", "deathskillsreset", "skillreductionrate", "skillgainrate"].contains(name)
        case .combat: ["passivemobs", "playerevents", "playerdamage", "enemydamage", "enemyleveluprate", "enemyspeedsize", "eventrate"].contains(name)
        case .advanced: ["worldlevel", "worldlevellockedtools"].contains(name)
        }
    }
}

struct WorldKeysEditor: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Find a world key (stamina, portals, death…)", text: Binding(
                    get: { model.worldKeySearch },
                    set: { model.worldKeySearch = $0 }
                ))
                .textFieldStyle(.plain)
                .labelsHidden()
                .accessibilityLabel("Search world keys")
                if !model.worldKeySearch.isEmpty {
                    Button {
                        model.worldKeySearch = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .help("Clear search")
                    .accessibilityLabel("Clear world key search")
                }
            }
            .padding(8)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))

            ForEach(WorldKeyCategory.allCases.filter { $0 != .advanced }) { category in
                let definitions = matchingDefinitions.filter { category.contains($0.name) }
                if !definitions.isEmpty {
                    GroupBox(category.rawValue) {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(definitions.filter { !SnowRule.keyNames.contains($0.name) }) { definition in
                                keyRow(definition)
                            }
                            if definitions.contains(where: { SnowRule.keyNames.contains($0.name) }) {
                                snowRuleRow
                            }
                        }
                        .padding(8)
                    }
                }
            }

            if !advancedDefinitions.isEmpty {
                DisclosureGroup(isExpanded: Binding(
                    get: { model.showsAdvancedWorldKeys || isSearching },
                    set: { model.showsAdvancedWorldKeys = $0 }
                )) {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(advancedDefinitions) { definition in keyRow(definition) }
                    }
                    .padding(.top, 10)
                } label: {
                    Text("Advanced: world level")
                        .font(.subheadline.weight(.semibold))
                }
            }

            if matchingDefinitions.isEmpty {
                Text("No built-in world keys match this search. Try a name or effect, such as stamina or portals.")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            }

            Divider()
            DisclosureGroup(isExpanded: Binding(
                get: { model.showsCustomKeys },
                set: { model.showsCustomKeys = $0 }
            )) {
                customKeysEditor
                    .padding(.top, 8)
            } label: {
                Text(unknownKeys.isEmpty ? "Advanced: custom keys" : "Advanced: custom keys (\(unknownKeys.count))")
                    .font(.subheadline.weight(.semibold))
            }
        }
    }

    private var matchingDefinitions: [WorldKeyDefinition] {
        let query = model.worldKeySearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return WorldKeyCatalog.all }
        return WorldKeyCatalog.all.filter {
            [$0.title, $0.name, $0.summary].contains { $0.localizedStandardContains(query) }
        }
    }

    private var isSearching: Bool {
        !model.worldKeySearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var advancedDefinitions: [WorldKeyDefinition] {
        matchingDefinitions.filter { WorldKeyCategory.advanced.contains($0.name) }
    }

    @ViewBuilder
    private func keyRow(_ definition: WorldKeyDefinition) -> some View {
        switch definition.kind {
        case .toggle:
            Toggle(isOn: flagBinding(definition.name)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(definition.title)
                    Text(definition.summary).font(.caption).foregroundStyle(.secondary)
                }
            }
            .help(definition.name)
            .accessibilityLabel(definition.title)
        case .percent(let defaultValue):
            numericRow(definition, defaultValue: defaultValue, percent: true).help(definition.name)
        case .integer(_, _, let defaultValue):
            numericRow(definition, defaultValue: defaultValue, percent: false).help(definition.name)
        }
    }

    private var snowRuleRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("Heavy-snow damage", selection: Binding(
                get: { model.config.world.snowRule },
                set: { rule in
                    guard model.canChangeWorld else { return }
                    model.config.world.setSnowRule(rule)
                }
            )) {
                Text("Normal").tag(SnowRule.normal)
                Text("Disabled").tag(SnowRule.disabled)
                Text("All building pieces").tag(SnowRule.allPieces)
            }
            Text("Normal uses each piece's snow resistance. All building pieces includes normally immune pieces. Protect buildings from wear overrides snow damage.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .help("NoHeavySnow / AllHeavySnow")
    }

    private var customKeysEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Custom keys are sent as entered on the next server start. Leave the value empty for a toggle.")
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(unknownKeys, id: \.name) { key in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(key.name)
                            .font(.body.monospaced())
                        TextField("Value", text: unknownValueBinding(name: key.name))
                            .accessibilityLabel("Value for \(key.name)")
                        Button("Remove", role: .destructive) { removeKey(named: key.name) }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove \(key.name)")
                    }
                    if key.name.lowercased() == "damagetaken" {
                        Label("DamageTaken is a player-only key and does not set world damage. Remove it here; Enemy damage controls world enemy damage.", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            HStack {
                TextField("Custom key", text: Binding(
                    get: { model.customKeyName },
                    set: { model.customKeyName = $0 }
                ))
                TextField("Value (optional)", text: Binding(
                    get: { model.customKeyValue },
                    set: { model.customKeyValue = $0 }
                ))
                Button("Add") { addCustom() }
                    .disabled(model.customKeyName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var keys: [GlobalKey] {
        get { model.config.world.keys }
        nonmutating set {
            guard model.canChangeWorld else { return }
            model.config.world.keys = newValue
        }
    }

    private var unknownKeys: [GlobalKey] {
        keys.filter { WorldKeyCatalog.definition(for: $0.name) == nil }
    }

    private func flagBinding(_ name: String) -> Binding<Bool> {
        Binding(
            get: { keys.contains { $0.name.compare(name, options: .caseInsensitive) == .orderedSame } },
            set: { enabled in
                if enabled {
                    upsert(GlobalKey(name: name, value: nil))
                } else {
                    removeKey(named: name)
                }
            }
        )
    }

    private func numericRow(_ definition: WorldKeyDefinition, defaultValue: Int, percent: Bool) -> some View {
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(definition.title)
                Text(definition.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(definition.rangeLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            TextField("\(defaultValue)", text: numericTextBinding(definition, defaultValue: defaultValue))
                .frame(width: 88)
                .multilineTextAlignment(.trailing)
                .labelsHidden()
                .accessibilityLabel(percent ? "\(definition.title), percent" : "\(definition.title), whole number")
            if percent {
                Text("%")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func numericTextBinding(_ definition: WorldKeyDefinition, defaultValue: Int) -> Binding<String> {
        Binding(
            get: {
                keys.first(where: { $0.name.compare(definition.name, options: .caseInsensitive) == .orderedSame })?.value
                    ?? String(defaultValue)
            },
            set: { raw in
                upsert(GlobalKey(name: definition.name, value: raw))
            }
        )
    }

    private func unknownValueBinding(name: String) -> Binding<String> {
        Binding(
            get: { keys.first(where: { $0.name == name })?.value ?? "" },
            set: { upsert(GlobalKey(name: name, value: $0.isEmpty ? nil : $0)) }
        )
    }

    private func addCustom() {
        let name = model.customKeyName.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = model.customKeyValue.trimmingCharacters(in: .whitespacesAndNewlines)
        upsert(GlobalKey(name: name, value: value.isEmpty ? nil : value))
        model.customKeyName = ""
        model.customKeyValue = ""
    }

    private func upsert(_ key: GlobalKey) {
        if SnowRule.keyNames.contains(key.name.lowercased()) {
            guard model.canChangeWorld else { return }
            model.config.world.setSnowRule(key.name.lowercased() == "noheavysnow" ? .disabled : .allPieces)
            return
        }
        if let index = keys.firstIndex(where: { $0.name.compare(key.name, options: .caseInsensitive) == .orderedSame }) {
            keys[index] = key
        } else {
            keys.append(key)
        }
    }

    private func removeKey(named name: String) {
        keys.removeAll { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
    }
}

struct SetupView: View {
    @Environment(AppModel.self) private var model
    @State private var showingSetupHelp = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Button("Setup help", systemImage: "questionmark.circle") { showingSetupHelp = true }
                    .sheet(isPresented: $showingSetupHelp) { HelpView() }
                PageHeading(
                    title: model.setupServerReady ? "Set up your world" : "Set up your server",
                    subtitle: model.setupServerReady
                        ? "Server files are ready. Create a world or import a copy of one you already have."
                        : "Connect an existing macOS dedicated server, or let SteamCMD install a new one."
                )

                if model.setupServerReady {
                    worldSetup
                } else if model.setupWantsNewInstallation {
                    newInstallation
                } else {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("Already have a server?", systemImage: "folder")
                                .font(.headline)
                            Text("Choose a trusted installation. Starting may add links to local Steam libraries in that folder. Worlds are imported separately.")
                                .foregroundStyle(.secondary)
                            Button("Use an existing server…") { model.chooseExistingServer() }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                    }
                    GroupBox {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("Starting from scratch?", systemImage: "arrow.down.circle")
                                .font(.headline)
                            Text("Get SteamCMD from Valve, then use it to download a fresh dedicated server from Steam. No game or Steam binaries are bundled with this app.")
                                .foregroundStyle(.secondary)
                            Button("Help me set up a new server") { model.setupWantsNewInstallation = true }
                                .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                    }
                }

                if let error = model.setupInstallationError ?? model.lastError {
                    Label(error, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                if !model.setupIsInstalling, FileManager.default.fileExists(atPath: model.paths.configFile.path) {
                    Button("Close setup") { model.isPresentingSetup = false }
                }
            }
            .padding(24)
        }
    }

    private var newInstallation: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !model.setupIsInstalling {
                Button("Back") { model.setupWantsNewInstallation = false }
                    .buttonStyle(.link)
            }
            GroupBox("1. Get SteamCMD") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Download the official macOS archive and extract it. Then select steamcmd.sh. You can also choose a copy you already installed.")
                    Link("Download SteamCMD for macOS", destination: ServerInstaller.steamCMDDownload)
                    Button("Choose steamcmd.sh…") { model.chooseSetupSteamCMD() }
                        .disabled(model.setupIsInstalling)
                    if let selected = model.setupSteamCMD {
                        Label(selected.path, systemImage: "checkmark.circle")
                            .font(.caption)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            }
            GroupBox("2. Install the dedicated server") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("SteamCMD uses anonymous server access. It does not need your Steam password. The download goes into a new app-managed folder; existing servers and saves are left alone.")
                    HStack {
                        Link("Steam terms", destination: URL(string: "https://store.steampowered.com/subscriber_agreement/")!)
                        Link("Valheim terms", destination: URL(string: "https://www.valheimgame.com/eula/")!)
                    }
                    Toggle("I've reviewed the linked Steam and Valheim terms", isOn: Binding(
                        get: { model.setupTermsReviewed }, set: { model.setupTermsReviewed = $0 }
                    ))
                    .disabled(model.setupIsInstalling)
                    if model.setupIsInstalling {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("SteamCMD is installing the server…")
                        }
                        Text("Keep the app open until installation finishes. This may take several minutes.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Button(model.setupInstallationOutput.isEmpty ? "Install server" : "Retry in a new folder") {
                            model.installNewServer()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.setupSteamCMD == nil || !model.setupTermsReviewed)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            }
            if !model.setupInstallationOutput.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(model.setupInstallationOutput.joined(separator: "\n"))
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id("installation-output")
                    }
                    .onChange(of: model.setupInstallationOutput.last) {
                        proxy.scrollTo("installation-output", anchor: .bottom)
                    }
                }
                .frame(height: 140)
                .padding(8)
                .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    private var worldSetup: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Server installation linked", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(model.paths.installDirectory.path)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Button("Choose another server folder…") { model.chooseExistingServer() }
                .buttonStyle(.link)
            Form {
                TextField("Server name", text: Binding(get: { model.setupServerName }, set: { model.setupServerName = $0 }))
                TextField("World name", text: Binding(get: { model.setupWorldName }, set: { model.setupWorldName = $0 }))
                SecureField("Server join password", text: Binding(get: { model.setupPassword }, set: { model.setupPassword = $0 }))
                TextField("Port", value: Binding(get: { model.setupPort }, set: { model.setupPort = $0 }), format: .number)
            }
            .formStyle(.grouped)
            .frame(height: 210)
            Text("Use a unique server password of at least 5 characters, separate from your Steam password and server name. Import keeps the server name, password and port above and uses the selected world’s name.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button("Import a world copy…") { model.pickAndImportWorld() }
                    .disabled(!model.setupImportIsValid)
                Spacer()
                Button("Create new world") {
                    model.createNewWorld(serverName: model.setupServerName, worldName: model.setupWorldName, password: model.setupPassword, port: model.setupPort)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.setupWorldIsValid)
                .help("Enter server/world names without path separators, a password of at least 5 characters that is not part of the server name, and a valid port.")
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}

struct BackupsView: View {
    @Environment(AppModel.self) private var model

    private var worldBackups: [BackupRecord] {
        model.backups.filter { $0.manifest.worldName == model.config.identity.worldName }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeading(title: "World & Backups", subtitle: "Manage the world your server loads and recover a previous snapshot.")
            GroupBox {
                HStack(alignment: .center, spacing: 16) {
                    Image(systemName: "globe.europe.africa")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.config.identity.worldName).font(.title3.weight(.semibold))
                        Text(model.worldFilesExist ? "Current world" : "World files are created on first start.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("World files") { model.revealWorldFiles() }
                    Menu("Switch world") {
                        Button("Import a world folder…") { model.pickAndImportWorld() }
                        Button("Create a new world…") { model.isPresentingSetup = true }
                    }
                    .disabled(!model.canChangeWorld)
                    .help(model.canChangeWorld ? "Import or create a world" : "Stop the server before switching worlds.")
                }
                .padding(10)
            }
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Backup history").font(.headline)
                    Text("\(worldBackups.count) snapshots for this world. Backups keep players online.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Show folder") { model.revealBackups() }
                Button("Back up now") { model.backupNow() }
                    .buttonStyle(.borderedProminent)
            }
            if worldBackups.isEmpty {
                ContentUnavailableView {
                    Label("No backups yet", systemImage: "externaldrive")
                } description: {
                    Text("Create a snapshot of this world to have a recovery point. Identical snapshots are skipped.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(worldBackups) {
                    TableColumn("Created") { record in
                        Text(record.manifest.createdAt.formatted(date: .abbreviated, time: .shortened))
                            .help(record.folder.lastPathComponent)
                    }
                    TableColumn("Type") { record in
                        Text(backupLabel(record.manifest.tagged))
                    }
                    TableColumn("World size") { record in
                        Text(ByteCountFormatter.string(fromByteCount: record.manifest.databaseByteCount, countStyle: .file))
                            .monospacedDigit()
                    }
                    TableColumn("Restore") { record in
                        Button("Restore…") { model.pendingRestore = record }
                            .disabled(!model.canChangeWorld)
                            .help(model.canChangeWorld ? "Restore this snapshot" : "Stop the server before restoring.")
                    }
                    .width(90)
                }
            }
            HStack(alignment: .top) {
                Text(model.canChangeWorld
                     ? "Restoring first saves a protected copy of the current world. Tagged snapshots stay in the list. Older automatic copies move to backups/Retired."
                     : "Stop the server before switching worlds or restoring a snapshot. You can back up while it runs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Backup settings") { model.openSettings(.automation) }
                    .buttonStyle(.link)
            }
        }
        .padding(24)
        .confirmationDialog("Restore this snapshot?", isPresented: Binding(
            get: { model.pendingRestore != nil },
            set: { if !$0 { model.pendingRestore = nil } }
        )) {
            Button("Restore snapshot", role: .destructive) {
                if let pending = model.pendingRestore { model.restore(pending) }
                model.pendingRestore = nil
            }
            Button("Cancel", role: .cancel) { model.pendingRestore = nil }
        } message: {
            if let pending = model.pendingRestore {
                Text("Replace \(pending.manifest.worldName) with the snapshot from \(pending.manifest.createdAt.formatted(date: .abbreviated, time: .shortened)). The current world is backed up first. Verified files replace one world at \(model.paths.worldsLocal.path). Previous files are retained in a hidden .uvsm-recovery-* folder.")
            }
        }
    }

    private func backupLabel(_ tag: String?) -> String {
        switch tag {
        case nil: "Automatic / manual"
        case "pre-update": "Before update"
        case "pre-restore": "Before restore"
        case "pre-1.0": "Before 1.0"
        default: tag ?? "Snapshot"
        }
    }
}

struct AutomationSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section("Idle CPU use") {
            Toggle("Reduce CPU use when the server is empty", isOn: model.bindConfig(\.operations.idleCPUThrottlingEnabled))
            Text("Enabled by default. Limits the server to about 5% of one CPU core after it is confirmed empty for 15 seconds. Memory stays allocated. The cap is released when a connection event is detected, and during startup, saving, and shutdown.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Connection detection uses server logs. A first join attempt can take longer or time out; disable this option if joining is unreliable. Save settings to apply without restarting the server.")
                .font(.caption).foregroundStyle(.secondary)
            LabeledContent("Current state", value: model.idleThrottleStatus)
                .font(.caption)
        }
        Section("Scheduled restarts") {
            Picker("Restart", selection: model.bindConfig(\.operations.restart)) {
                Text("Off").tag(RestartSchedule.off)
                Text("Daily").tag(dailyRestart)
                Text("Every 6 hours").tag(RestartSchedule.everyHours(6))
                if case .everyHours(let hours) = model.config.operations.restart, hours != 6 {
                    Text("Every \(hours) hours").tag(model.config.operations.restart)
                }
            }
            if case .daily(let hour, let minute) = model.config.operations.restart {
                DatePicker("Restart time", selection: timeBinding(hour: hour, minute: minute) {
                    model.config.operations.restart = .daily(hour: $0, minute: $1)
                }, displayedComponents: .hourAndMinute)
            }
            Text("Restarts disconnect players. Mac notifications warn before scheduled maintenance.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Section("Server updates") {
            Picker("Update schedule", selection: model.bindConfig(\.operations.update)) {
                Text("Manual only").tag(UpdateSchedule.manual)
                Text("Daily").tag(dailyUpdate)
                Text("Every 6 hours, if empty").tag(UpdateSchedule.whenAvailableIfEmpty)
                Text("Every 6 hours, with countdown").tag(UpdateSchedule.whenAvailableWithCountdown)
            }
            if case .maintenanceWindow(let hour, let minute) = model.config.operations.update {
                DatePicker("Update time", selection: timeBinding(hour: hour, minute: minute) {
                    model.config.operations.update = .maintenanceWindow(hour: $0, minute: $1)
                }, displayedComponents: .hourAndMinute)
            }
            Button("Update server now…") { model.isConfirmingUpdate = true }
                .disabled(!model.canUpdateServer)
            Text("Updates stop the server, back up the selected world if present, then run SteamCMD. A schedule authorizes repeated updates while running. SteamCMD can replace server files. Failure leaves the server stopped.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Section("Backup snapshots") {
            TextField("Back up every (hours)", value: model.bindConfig(\.operations.backup.frequencyHours), format: .number)
            TextField("Active snapshots per world", value: model.bindConfig(\.operations.backup.keepUniqueCount), format: .number)
            Text("Older automatic copies move to backups/Retired. Tagged copies stay active. Both use disk space until you remove them.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Section("World autosaves") {
            TextField("Save every (seconds)", value: model.bindConfig(\.persistence.saveIntervalSeconds), format: .number)
            TextField("Keep rolling copies", value: model.bindConfig(\.persistence.rollingBackupCount), format: .number)
            Text("Valheim’s own saves and rolling copies. These settings apply on the next server start.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var dailyRestart: RestartSchedule {
        if case .daily = model.config.operations.restart { return model.config.operations.restart }
        return .daily(hour: 4, minute: 0)
    }

    private var dailyUpdate: UpdateSchedule {
        if case .maintenanceWindow = model.config.operations.update { return model.config.operations.update }
        return .maintenanceWindow(hour: 6, minute: 0)
    }

    private func timeBinding(hour: Int, minute: Int, set: @escaping (Int, Int) -> Void) -> Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date() },
            set: {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                set(parts.hour ?? hour, parts.minute ?? minute)
            }
        )
    }
}

struct AppSettings: View {
    @State private var confirmingRemoval = false
    @State private var confirmingRefresh = false
    @Environment(AppModel.self) private var model

    var body: some View {
        Section("About UVSM") {
            Text("Unofficial Valheim Server Manager")
                .font(.headline)
            Text("Independent community software. Not affiliated with or endorsed by Iron Gate, Coffee Stain, Valve, or Apple.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Developed by Unofficial Valheim Server Manager contributors")
                .font(.caption).foregroundStyle(.secondary)
            Link("GitHub Issues", destination: URL(string: "https://github.com/KyleCoppola/unofficial-valheim-server-manager/issues")!)
            Button("License, use terms, and privacy notice") { model.showsLegalDocuments = true }
        }
        Section("Server installation") {
            LabeledContent("Server folder", value: model.paths.installDirectory.path)
                .textSelection(.enabled)
            LabeledContent("SteamCMD", value: model.paths.steamCMD.path)
                .textSelection(.enabled)
            Button("Choose SteamCMD for updates…") { model.chooseSteamCMDForUpdates() }
                .disabled(!model.canChangeWorld)
            Text("SteamCMD is only needed to install or update server files. Stop the server before changing its location.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Section("Background operation") {
            LabeledContent("Agent", value: agentStatusText)
            Text("The background agent keeps the server and schedules running after you quit the command center. This Mac must stay on and logged in.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Install background agent") { model.installBackgroundAgent() }
                .disabled(model.agentStatus == .loaded || model.runState != .stopped)
            Button("Update background agent…") { confirmingRefresh = true }
                .disabled(model.agentStatus != .loaded || !model.canChangeWorld)
                .help("Stop the server before installing the agent and CPU limiter from this app.")
                .confirmationDialog("Update the background agent?", isPresented: $confirmingRefresh) {
                    Button("Update agent and helper", role: .destructive) { model.refreshBackgroundAgent() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Replace the agent and CPU helper in \(model.paths.bin.path) and update one registration at \(model.paths.launchAgentPlist.path). Previous copies stay in the bin folder for recovery. Worlds and server files stay in place.")
                }
            Button("Remove background agent…", role: .destructive) { confirmingRemoval = true }
                .disabled(model.agentStatus == .missing || !model.canChangeWorld)
                .confirmationDialog("Remove the background agent?", isPresented: $confirmingRemoval) {
                    Button("Remove agent", role: .destructive) { model.removeBackgroundAgent() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Stop background management and move one registration from \(model.paths.launchAgentPlist.path) to \(model.paths.bin.path) if present. Server files, worlds and backups stay in place. Choose Install background agent to restore the service.")
                }
        }
        Section("Memory") {
            TextField("Warning threshold (MB)", value: model.bindConfig(\.operations.ramBudgetMegabytes), format: .number)
            Text("Includes the server, command center, and agent. This is a warning threshold, not a limit on memory use.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Section("Mac notifications") {
            Toggle("Play a sound when a character joins", isOn: Binding(
                get: { model.playsPlayerJoinSound },
                set: { model.playsPlayerJoinSound = $0 }
            ))
            Text("A gentle bloop on this Mac when a character enters the world. Requires the command center to be open. Changes apply immediately.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle("Skip maintenance warnings when nobody is online", isOn: model.bindConfig(\.operations.skipWarningsIfEmpty))
            Text("Warnings appear on this Mac and in server status. Vanilla Valheim cannot send them into in-game chat.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var agentStatusText: String {
        switch model.agentStatus {
        case .loaded: "Running"
        case .installed: "Installed, not running"
        case .missing: "Not installed"
        }
    }
}
