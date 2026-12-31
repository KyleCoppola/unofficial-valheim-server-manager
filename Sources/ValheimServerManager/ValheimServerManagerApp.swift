import AppKit
import SwiftUI
import ValheimServerCore

@MainActor
enum AppSession {
    static let model = AppModel()
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if AppSession.model.setupIsInstalling {
            AppSession.model.setupInstallationError = "Wait for SteamCMD to finish before quitting the app."
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !AppSession.model.setupIsInstalling && !BackgroundPresence.staysResident(runState: AppSession.model.runState)
    }
}

@main
struct ValheimServerManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var showsHelp = false

    var body: some Scene {
        WindowGroup("Unofficial Valheim Server Manager", id: "main") {
            AgreementGatedRootView()
                .environment(AppSession.model)
                .frame(minWidth: 960, minHeight: 720)
                .onAppear { AppSession.model.bootstrap() }
                .sheet(isPresented: $showsHelp) { HelpView() }
                .sheet(isPresented: Binding(
                    get: { AppSession.model.showsLegalDocuments },
                    set: { AppSession.model.showsLegalDocuments = $0 }
                )) {
                    LegalDocumentsView().environment(AppSession.model)
                }
                .sheet(isPresented: Binding(
                    get: { AppSession.model.isPresentingSetup },
                    set: { AppSession.model.isPresentingSetup = $0 }
                )) {
                    SetupView()
                        .environment(AppSession.model)
                        .frame(width: 650, height: 650)
                        .interactiveDismissDisabled(AppSession.model.setupIsInstalling || !FileManager.default.fileExists(atPath: AppSession.model.paths.configFile.path))
                }
        }
        .defaultSize(width: 1100, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .help) {
                Button("UVSM Help") { showsHelp = true }
                    .keyboardShortcut("?", modifiers: .command)
            }
        }

        MenuBarExtra {
            if AppSession.model.hasAcceptedLegalAgreement {
                MenuBarMenu().environment(AppSession.model)
            } else {
                LegalGateMenu()
            }
        } label: {
            Image(nsImage: MenuBarIcon.image)
        }
        .menuBarExtraStyle(.menu)
    }
}

enum MenuBarIcon {
    static let image = UVSMBrandMark.menuImage()
}

struct MenuBarMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Show Command Center") { showCommandCenter() }
        Divider()
        Text(statusLabel)
        Text(model.config.identity.name)
        if let joinCode = model.connect.joinCode {
            Text("Join \(joinCode)")
        }
        Divider()
        Button("Start") { model.startServer() }
            .disabled(model.runState != .stopped)
        Button("Stop") { model.stopServer() }
            .disabled(!model.canStopServer)
        Divider()
        Button("Quit Command Center") { NSApp.terminate(nil) }
    }

    private var statusLabel: String {
        BackgroundPresence.statusLabel(
            runState: model.runState,
            agentLoaded: model.usingAgent || model.agentStatus == .loaded
        )
    }

    private func showCommandCenter() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: \.canBecomeMain) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: "main")
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(SidebarSection.allCases, selection: Binding(
                    get: { model.sidebarSection },
                    set: { model.sidebarSection = $0 }
                )) { item in
                    HStack {
                        Label(item.title, systemImage: item.symbol)
                        Spacer()
                        if item == .settings, model.hasUnsavedSettings {
                            Image(systemName: "circle.fill")
                                .font(.system(size: 6))
                                .foregroundStyle(.orange)
                                .accessibilityLabel("Unsaved settings")
                        }
                    }
                    .tag(item)
                }
                .listStyle(.sidebar)
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.config.identity.name)
                        .font(.headline)
                        .lineLimit(2)
                    Text(model.config.identity.worldName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .navigationTitle("Valheim")
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            VStack(spacing: 0) {
                ServerControlBar()
                    .zIndex(1)
                if let error = model.lastError {
                    StatusNotice(message: error, symbol: "exclamationmark.circle.fill", color: .red)
                }
                if let warning = model.lastWarning {
                    StatusNotice(message: warning, symbol: "clock.badge.exclamationmark", color: .orange)
                }
                Group {
                    switch model.sidebarSection {
                    case .commandCenter: CommandCenterView()
                    case .settings: SettingsView()
                    case .backups: BackupsView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if model.showsConsole {
                    Divider()
                    ConsolePane()
                        .frame(height: 210)
                }
            }
            .navigationTitle(model.sidebarSection.title)
            .toolbar {
                ToolbarItem {
                    Button {
                        model.showsConsole.toggle()
                    } label: {
                        Label(model.showsConsole ? "Hide console" : "Show console", systemImage: "terminal")
                    }
                    .help(model.showsConsole ? "Hide console (⇧⌘L)" : "Show console (⇧⌘L)")
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                }
            }
        }
        .confirmationDialog("Update the dedicated server?", isPresented: Binding(
            get: { model.isConfirmingUpdate },
            set: { model.isConfirmingUpdate = $0 }
        )) {
            Button("Back up and update server") { model.updateServer() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Updating disconnects players. After shutdown, UVSM backs up the current world if present. SteamCMD can replace server files in \(model.paths.installDirectory.path). Back up that installation separately. A running server restarts only after a successful update.")
        }
    }
}

enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case commandCenter, backups, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .commandCenter: "Overview"
        case .backups: "World & Backups"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .commandCenter: "square.grid.2x2"
        case .backups: "globe.europe.africa"
        case .settings: "slider.horizontal.3"
        }
    }
}

struct ServerControlBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(BackgroundPresence.statusLabel(runState: model.runState, agentLoaded: model.usingAgent))
                    .font(.headline)
                Text(model.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            if model.runState == .stopped {
                Button { model.startServer() } label: {
                    Label("Start server", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button { model.stopServer() } label: {
                    Label("Stop server", systemImage: "stop.fill")
                }
                .disabled(!model.canStopServer)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { Divider() }
    }

    private var statusColor: Color {
        switch model.runState {
        case .running: .green
        case .stopped: .secondary
        default: .orange
        }
    }
}

struct StatusNotice: View {
    let message: String
    let symbol: String
    let color: Color

    var body: some View {
        Label(message, systemImage: symbol)
            .font(.callout)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(color.opacity(0.10))
    }
}

struct CommandCenterView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    PageHeading(title: "Your server at a glance", subtitle: "Connection details, players, and the next scheduled task.")
                    Spacer()
                    Button { model.backupNow() } label: {
                        Label("Back up now", systemImage: "externaldrive.badge.plus")
                    }
                    .help("Copies the world without disconnecting players.")
                }
                if let warning = model.importWarning {
                    StatusNotice(message: warning, symbol: "info.circle", color: .yellow)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    metric("World", model.config.identity.worldName, symbol: "globe.europe.africa")
                    metric("Players online", "\(model.connect.playerCount)", symbol: "person.2")
                    metric("Memory", model.residentMegabytes.map { String(format: "%.0f MB", $0) } ?? "—", symbol: "memorychip")
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        labeledCopy("Join code", model.connect.joinCode)
                        Divider()
                        labeledCopy("Public address", model.connect.publicAddress)
                        Text(model.runState == .stopped
                             ? "Start the server to get connection details."
                             : "Crossplay is enabled. Share the join code with friends on Steam or Xbox.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(8)
                } label: {
                    Label("Connect", systemImage: "link")
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        if model.connect.players.isEmpty {
                            Label(model.connect.playerCount == 0 ? "Nobody is in the world." : "Character names appear after players load in.", systemImage: "person.crop.circle")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(model.connect.players) { player in
                                Label(player.name, systemImage: "person.crop.circle")
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                } label: {
                    Label("Connected characters", systemImage: "person.2")
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(model.nextJobDescription ?? "No scheduled task reported yet.", systemImage: "clock")
                        Text(agentCaption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            Button("Manage automation") { model.openSettings(.automation) }
                            Button("View backups") { model.sidebarSection = .backups }
                        }
                        .buttonStyle(.link)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                } label: {
                    Label("Maintenance", systemImage: "calendar")
                }
            }
            .padding(24)
            .frame(maxWidth: 1000, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    private var agentCaption: String {
        if model.usingAgent {
            return "The background agent manages this server. Quitting the command center leaves it running."
        }
        return "Background operation is configured in Settings → App."
    }

    private func metric(_ title: String, _ value: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.weight(.medium))
                .textSelection(.enabled)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }

    private func labeledCopy(_ title: String, _ value: String?) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value ?? "—")
                .font(title == "Join code" ? .title2.monospaced() : .body.monospaced())
                .textSelection(.enabled)
            if let value {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value, forType: .string)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Copy \(title.lowercased())")
            }
        }
    }
}

struct PageHeading: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.title2.weight(.semibold))
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
        }
    }
}
