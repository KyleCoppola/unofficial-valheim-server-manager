import SwiftUI
import ValheimServerCore

struct HelpView: View {
    @Environment(\.dismiss) private var dismiss
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Unofficial Valheim Server Manager").font(.title2.bold())
            Text("Version \(version) · macOS beta · independently developed")
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    section("First use", "Accept the bundled terms, then select an existing macOS dedicated-server installation or choose guided setup. Download and extract SteamCMD from Valve separately. Guided setup installs into a new folder using anonymous access. Never enter your Steam password here. Use a unique game server password for both new and imported worlds. Save settings, then Start.")
                    section("Where things live", "Overview shows connections and players. World & Backups contains world selection and recovery. Settings contains server options, world keys, automation, and app preferences. World keys are editable only while stopped and apply on the next Start.")
                    section("Your data", "Configuration, the plain-text join password, worlds, backups, and logs are under ~/Library/Application Support/\(ManagerPaths.supportFolderName)/. Server files remain in the installation you selected. Import copies files. It refuses to replace a different world with the same name. The server receives its password through local process arguments. Use the reveal buttons to locate files. Do not share unredacted configuration, logs, screenshots, or backups.")
                    section("Background operation and removal", "An installed background agent can keep the server running after you quit this window. Stop and wait until fully stopped before updating or removing the agent in Settings → App. Removing the app alone does not remove the agent, server installation, worlds, or backups. Preserve those files until you have verified a separate backup.")
                    section("Backup and recovery", "Backups copy files without disconnecting players. They are local copies, not off-device protection. A save that changes during copying may cause verification to fail. Retry after a save or stop the server. Restore requires a stopped server, matching world, and valid checksum. A pre-restore backup and hidden .uvsm-recovery-* folder preserve the previous files. If interrupted during restore, leave the server stopped and preserve all copies for manual recovery. Never start over by deleting them.")
                    section("Automation and storage", "The agent schedules daily restarts at 4 a.m. by default. Updates start in manual mode. An update schedule allows repeated SteamCMD changes to your installation while the server is running. Back up the installation separately. Older automatic backups move to backups/Retired and still use space. To recover one, stop the server and move its complete folder back into backups without replacing another folder.")
                    section("Idle CPU limit", "Enabled by default in Settings → Automation. It limits an empty, ready server to about 5% of one CPU core and releases on observed join activity. It keeps RAM allocated. A first connection can time out before activity is detected. Disable this option if joining is unreliable. Missing or failed limiter support leaves the server at full speed.")
                    section("Troubleshooting", "Check the optional console and selected installation paths. Missing SteamCMD or server files require setup. Offline installation and updates cannot finish. A changing join code can follow a server restart. Check the client’s network connection and try joining with the limit disabled. Never bypass macOS protection to run a build you do not trust.")
                    section("Beta and support", "This Apple Silicon build is ad-hoc signed without Apple notarization. macOS may block it. Use GitHub Issues for general support. Never post unredacted logs, addresses, passwords, join codes or server files. Developed by Unofficial Valheim Server Manager contributors.")
                    Link("GitHub Issues", destination: URL(string: "https://github.com/KyleCoppola/unofficial-valheim-server-manager/issues")!)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(24)
        .frame(width: 680, height: 620)
    }

    private func section(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(text).textSelection(.enabled)
        }
    }
}
