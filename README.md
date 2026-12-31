# Unofficial Valheim Server Manager

Run a personal Valheim dedicated server on Windows or Mac. Start and stop the server, see who is online, change world settings, and restore local backups from one window.

| Platform | Download | Getting started |
| --- | --- | --- |
| Windows 11 x64 | [Windows QA 3 prerelease](https://github.com/KyleCoppola/unofficial-valheim-server-manager/releases/tag/v1.0.0-windows.qa.3-review.1) | [Windows setup, backups and build instructions](Windows/README.md) |
| Apple Silicon, macOS 14 or later | [Mac Beta 1](https://github.com/KyleCoppola/unofficial-valheim-server-manager/releases/tag/v1.0.0-beta.1) | [Mac installation](#install-the-mac-app) |

The Windows app is unsigned and requires the .NET 10 Desktop Runtime (x64). Start with a disposable world and keep independent backups. Both apps require you to supply SteamCMD or an existing server installation separately.

## Mac guide

**Apple Silicon beta · macOS 14 or later**
The deployment target is macOS 14. Testing so far has been on a newer Apple Silicon Mac. Intel Mac builds are unavailable.

[GitHub Releases](https://github.com/KyleCoppola/unofficial-valheim-server-manager/releases) · [Build from source](#build-from-source) · [License](LICENSE) · [Get help](#removal-and-support)

## Before you install

- This is an independent community project. Iron Gate, Coffee Stain and Valve do not sponsor or endorse it. Valheim and Steam belong to their respective owners.
- The ZIP contains the manager, its background agent and CPU helper, and project resources. Obtain SteamCMD, Steam libraries and the dedicated server separately from authorized sources. No game, world or server download is bundled.
- The app is ad-hoc signed. It has no registered Apple Developer ID and is not notarized. Gatekeeper may block it. Only run software you trust. If macOS blocks it, review the code and build locally or wait for a notarized version.
- Keep a verified backup of your world and server installation on a separate disk. Try the app with a disposable world first.
- Read the [Steam Subscriber Agreement](https://store.steampowered.com/subscriber_agreement/), [Valheim EULA](https://www.valheimgame.com/eula/) and [dedicated server guide](https://www.valheimgame.com/support/a-guide-to-dedicated-servers/). Use scheduled operations and process controls only where authorized. The project makes no promise of provider approval or protection from account restrictions.

## Install the Mac app

Choose the Apple Silicon ZIP and SHA-256 file from the same GitHub release. In the download folder, run `shasum -a 256 -c SHA256SUMS.txt`. Check that the ZIP reports `OK` before extracting it. The checksum verifies the download against the release file. It does not authenticate the developer. Move the extracted app to Applications.

## Build from source

Use Swift 6 with the macOS SDK and Xcode command-line tools. The optional CPU helper tests also need Python 3 and Clang. Run these commands from the source directory.

```sh
swift run --build-system native ValheimServerCoreTests
./scripts/package-app.sh
python3 scripts/test-idle-throttle-helper.py
```

Tests use disposable fixtures. The test runner is an executable target, so `swift test` is not the project test command. The package script produces `dist/Unofficial Valheim Server Manager.app` for the current architecture. Previous builds are preserved. Local builds use an ad-hoc signature.

## First use

1. Read the license, use terms and privacy notice. Continue only if you agree.
2. Point setup at an existing server, or download/extract official SteamCMD and let guided setup install a server into a new managed folder. Anonymous installation does not ask for your Steam password.
3. Choose a unique server join password. Create a new world or import a copy. Importing a startup script keeps the destination join password, name and port. Imports reject an existing world with different contents and the same name. If a folder contains multiple worlds, select the intended world separately.
4. Save settings and Start. Use Overview for connection details, World & Backups for recovery, and Settings for server options, world keys, automation, and app preferences. Help → UVSM Help works offline.

World keys are editable only while fully stopped and apply on the next start. Quitting the window does not stop a server owned by the installed background agent. Stop and wait before changing worlds, updating the agent, or removing it.

This release does not migrate development profiles. Do not point multiple managers at the same live server. Start can install a per-user background agent and create links to local Steam libraries in the selected installation. Use only trusted executables and folders.

The agent defaults to a daily restart at 4 a.m. local time and manual updates for new setups. Enable scheduled updates in Settings → Automation only if you authorize repeated SteamCMD changes while the server is running. Previously saved choices persist. SteamCMD can replace files in the installation. A pre-update snapshot protects the selected world when present. Back up the installation separately. An update failure leaves the server stopped.

## Data and recovery

Runtime data is stored under `~/Library/Application Support/Unofficial Valheim Server Manager/`. This includes configuration (including the server join password), installation selection, desired state, status, schedules, command mailbox, logs, worlds, and backups. The join password is stored as plain text in an owner-only config file and passed as a local process argument. Never reuse a Steam password. Connection status and logs may include addresses, join codes and player information. A LaunchAgent under `~/Library/LaunchAgents/` may keep the server running after the app quits.

Backups copy files without disconnecting players. Keep a separate off-device copy. Verification can reject files that change during a save. Retry after a completed save or with the server stopped. Keep an independent, verified backup of valuable worlds.

Older automatic snapshots move to the backups/Retired directory per world. They still consume disk space. To use one again, stop the server and move the whole snapshot folder back to backups without replacing any existing folder. Tagged snapshots remain active. Monitor free space.

Restore requires a matching world and verified backup checksum. The app creates a pre-restore backup and retains replaced files in a hidden `.uvsm-recovery-*` folder. A classic two-file world cannot be switched atomically as one filesystem operation. After an interrupted restore, keep the server stopped and preserve all recovery copies for manual inspection. Never delete originals to troubleshoot a failed restore.

Import and backup support classic `.db`/`.fwl` pairs and flat chunk-world folders. Symbolic links and nested directories inside a world are rejected. Do not edit live world files manually.

## Limits and troubleshooting

- The optional idle CPU limit defaults on. It limits an empty, ready server to about 5% of one core, retains RAM, and releases on observed connection activity. The first connection may time out. Disable it in Settings → Automation if joining is unreliable. Missing helper support leaves the server at full speed.
- Install/update needs network access and official tools. Partial downloads are retained. Retries use a new folder.
- Player names and connection state depend on game log output and can change with game updates. Check the console and client networking when troubleshooting disconnects.
- Full-storage, abrupt-power-loss recovery, fresh-machine install/upgrade/removal, Intel, and macOS 14 runtime testing remain incomplete.
- No telemetry upload endpoint is implemented by this manager in the reviewed source. The game, SteamCMD, and providers make their own network connections.

## Removal and support

Stop the server and wait until fully stopped, then remove the background agent in Settings. Removal moves the matching LaunchAgent registration to the manager’s bin directory for recovery. Use Install background agent to re-enable it. Quit the app before removing its bundle. App removal does not remove server files, worlds, backups, or runtime data. Preserve these until you have a verified independent copy. No automatic data purge is provided.

Use [GitHub Issues](https://github.com/KyleCoppola/unofficial-valheim-server-manager/issues) for questions and bug reports. Give the app version, macOS version and steps to reproduce with invented data. Keep credentials, join codes, addresses, account IDs, logs, paths, screenshots with personal information, and actual saves out of reports. For security problems, use private reporting under the repository’s Security tab if available. Never post sensitive details publicly.

## Terms and credits

The [Personal and Noncommercial License](LICENSE) permits personal use, modification and free redistribution with corresponding source under its conditions. Commercial hosting, sales, enterprise use and commercial forks are prohibited. This project is source-available. Review the [use terms](docs/USE_TERMS.md), [privacy notice](docs/PRIVACY_AND_THIRD_PARTIES.md) and [components](docs/COMPONENTS.md).

Developed by Unofficial Valheim Server Manager contributors with assistance from AI coding tools. Published on GitHub by KyleCoppola.

© 2026 the copyright holders of Unofficial Valheim Server Manager
