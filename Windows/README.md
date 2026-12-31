# Unofficial Valheim Server Manager

Windows QA 3 · 1.0.0-windows.qa.3 · 31 December 2026

This test build manages one personal dedicated server on a Windows 11 x64 PC. Tests included saving, graceful shutdown, reloading and one player joining through crossplay and Steam LAN. Multiple simultaneous players and long-term hosting remain untested. Keep your live server separate. Use disposable worlds and a new installation for testing.

## Changes in QA 3

The status bar distinguishes a network connection from a world that is ready. Scheduled maintenance waits for both world loading and registration. A failed guided install clears the selection in that setup form. Cancel to keep the previously saved profile.

If SteamCMD reports missing configuration on its first run, wait for it to exit and choose Install server again. Confirm the retry to use a fresh folder. Partial files stay in place. If the error repeats, check Console and the SteamCMD installation. Do not enter an account password. Progress messages may appear in batches.

## Changes in QA 2

World changes now stage incoming and displaced files separately, including for a world named original. Unfinished chunk saves and case mismatches block changes. Enter the exact spelling of a saved world. Keep classic file extensions lowercase. The dashboard keeps long names and the console compact on smaller screens. Settings shows whether edits are saved.

These Windows QA builds share a local data folder. Do not run them together. Preserve the entire data folder before switching versions. The updated notices require a fresh review. No profile migration or cleanup runs on upgrade.

## Run the app

Install the Microsoft .NET 10 Desktop Runtime (x64) from https://dotnet.microsoft.com/download/dotnet/10.0 if needed. Extract the entire ZIP into a new local folder. Run UVSM.exe as a standard user. This test build is unsigned. Keep normal Windows protections enabled. If blocked, stop and review the source and publisher. Do not bypass a warning.

The first launch displays the license, use terms and privacy notice. Declining exits. Changes to those documents require fresh acceptance. Read them again in Settings → App.

## Set up a server

Select a trusted local valheim_server.exe from an existing installation, or download and extract SteamCMD from Valve separately. Choose steamcmd.exe, read the linked provider terms and confirm. Guided setup installs app 896660 anonymously in a new folder. Partial downloads are retained. Open Console to see progress. Never enter a Steam password here.

Choose a server name and unique join password of at least five characters. Choose a game port and leave the next port available. Create a new world or copy an existing one. The selected installation and the managed saves are separate. Some existing installation permissions or mods may differ. Check your server’s access rules and backups before admitting players. No automatic firewall or router changes are made.

Imports accept a flat chunk-world folder, a folder with a single .db and .fwl pair, or a server folder with worlds_local. A supported startup script is parsed as text. It is never run. An import keeps the destination server’s name, password and port. Review the selected world and imported keys before starting. A different world with the same name blocks a copy. Avoid shared, synced or redirected directories.

## Run and monitor

Overview shows connection details, characters, memory and maintenance. Join codes and addresses depend on the provider log. Treat both as private. Crossplay defaults on. Use the join code for crossplay. The optional Windows join sound can be changed in Settings → App. Ctrl+Shift+L toggles Console. F1 opens this guide. Ctrl+S saves settings.

World Keys live in Settings. Wait for Stopped before editing. Blanks use defaults or the selected preset. A launch resets modifiers, then applies the preset, imported modifiers and selected keys in that order. Review these before every world switch. Server and world settings apply on next start. Automation applies after saving.

Close the window to keep a running server in the tray. Double-click the icon or reopen UVSM to return. The PC must stay on and logged in. No service or startup task is installed. Use Stop server and wait before signing out, updating or quitting. If UVSM cannot isolate the console, press Ctrl+C only in the server’s own window. Never close that console with X. If a server remains after a manager crash, stop it safely before reopening. Unexpected nonzero exits can trigger up to two retries per short failure sequence.

## Automation and limits

A new profile schedules daily restarts at 04:00 local time. Updates are manual by default. Changing installations through setup resets updates to manual. Scheduled actions require the running manager and server. Six-hour maintenance intervals start with a managed session. Snapshots default to every six hours with 14 active automatic copies per world. Scheduled interruptions can disconnect players. Tray warnings are local, never in game chat. Windows can suppress notifications.

SteamCMD updates can overwrite installation files. Keep a separate backup of the installation. Use separate, non-overlapping folders for SteamCMD, UVSM and the server. Keep other installations outside the selected folder. Wait for other SteamCMD processes to finish. A current world, if present, is backed up before updating. Errors prevent an automatic restart. Check the dedicated server console, credentials, network access and free space before retrying.

The optional idle CPU limit defaults on. It targets about 5% of a single logical core after 15 seconds when the world and network appear ready and empty. Connection, save and recovery events release the limit. Logs can be delayed or incomplete. A first join may time out. Disable the option and save if connections are unreliable. RAM remains allocated. Windows job support, CPU accounting and watchdog behavior require testing on the target PC. If there is any doubt about authorization, disable automation and limiting before starting.

## Backups and recovery

Local data lives under %LOCALAPPDATA%\Unofficial Valheim Server Manager\Windows QA. Use Settings → App → Open local data. World files live in saves\worlds_local. The server writes there even when launched from an external installation. The profile uses Windows user protection for the join password. The server receives it as a process argument. Other programs with access to the account, local inspection tools and diagnostic reports may expose it.

Keep a tested, off-device backup. A live snapshot can fail during saving. Retry with the server stopped. File verification cannot prove game-level consistency. Identical verified copies are skipped. Older untagged snapshots move to backups\Retired and still use disk space. To recover one, stop and quit, then bring its entire folder back into backups without replacing anything.

Restore checks the world, storage format and file digest. It takes a tagged pre-restore copy and keeps displaced files under recovery. Classic two-file replacements cannot be atomic. A pending recovery blocks another start. Keep all recovery, staged, save and backup folders. Inspect copies separately and get assistance before changing anything. Windows QA uses its own snapshot format. Import a world copy to move between systems.

## Remove or report a problem

Stop and wait, quit from the tray and preserve all server folders, saves and backups. Removing the extracted app folder leaves the profile and installations in place. No uninstall script or automatic purge is included.

Use https://github.com/KyleCoppola/unofficial-valheim-server-manager/issues with invented examples. Keep addresses, player names, Steam IDs, passwords, join codes, screenshots, logs, local paths and saved worlds private. For sensitive issues use a private security channel if available. Do not post secrets.

## Build from source

Use the .NET 10 SDK and PowerShell 7 on Windows. From a fresh source folder, review and run ./Publish-Windows.ps1. This builds the framework-dependent x64 application in out and removes the SDK build directory from the unsigned host's debug metadata. See COMPONENTS.md for the tested SDK and host versions. Review the host and refresh its notices when changing SDK versions.

Run dotnet run --project Tests -c Release -- out and dotnet run --project WindowsSmoke -c Release on a disposable Windows desktop. These tests use generated fixtures and a private console child. They require no game software.

## License and credits

Personal, noncommercial use under the accompanying LICENSE. Enterprise use, commercial hosting and sales are prohibited under this grant. Read USE_TERMS.md, PRIVACY_AND_THIRD_PARTIES.md and COMPONENTS.md. Source copies keep these in docs. Developed by Unofficial Valheim Server Manager contributors with AI coding assistance. Independent community software with no provider endorsement. Obtain SteamCMD and game/server software separately. The manager grants no rights to third-party products or services.

Steam terms https://store.steampowered.com/subscriber_agreement/
Valheim terms https://www.valheimgame.com/eula/
Dedicated server guide https://www.valheimgame.com/support/a-guide-to-dedicated-servers/
