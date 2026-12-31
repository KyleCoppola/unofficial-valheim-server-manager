# Privacy and third-party notice

Unofficial Valheim Server Manager · Windows QA 3 · 31 December 2026

## What stays on your PC

The manager uses local configuration, worlds, backups, logs and process state. It has no maintainer-operated accounts or built-in analytics uploads. The server join password is protected using Windows Data Protection under the current user account in the local profile. It is also passed to the dedicated server as a process argument, which may be visible to local inspection tools. Use a unique password. Never enter your Steam password. Guided installation and updates request anonymous SteamCMD access.

The Windows QA data folder is %LOCALAPPDATA%\Unofficial Valheim Server Manager\Windows QA. Other programs running under your account can potentially read protected data. The manager keeps a limited console history in memory and filters common credential lines and the launched password in console output. Logs and state can still contain private information such as network addresses, join codes, paths and player names. Screenshots, copies, diagnostics and crash reports can disclose those details. Treat all such material as private. Older snapshots, partial downloads, recovery copies and logs can remain after app removal. Monitor disk space and secure independent backups.

The manager can keep running in the notification area when the window is closed. The optional idle limiter uses a Windows job object and a short-lived local watchdog. No service or login task is registered. Updates can replace files within the selected server installation.

## External services and reports

SteamCMD and the dedicated server communicate with services run by their respective providers. Opening a download or terms link contacts its destination. Hosting a game communicates with players and may use Steam or PlayFab services. Those providers have their own privacy practices and terms. The manager's publisher does not control them or promise that operating the manager is offline.

Acceptance records the document digest and time in a local acceptance file under the current Windows profile. The manager does not send that receipt to the maintainer. Support issues, GitHub posts, and files a user chooses to share are separate disclosures governed by their destination's policies. Never post account credentials or unredacted personal logs.

## Excluded software and names

The manager license does not license Valheim, Steam, SteamCMD, Steam or PlayFab libraries, Microsoft software, game data, or third-party names, logos, and artwork. Obtain those from authorized providers. The app package contains the manager and its core library, Microsoft app host, icon, notices, offline help and runtime configuration. Obtain SteamCMD and the game server separately. This notice does not itself grant redistribution rights.

Valheim identifies the game developed by Iron Gate and published by Coffee Stain. Steam and SteamCMD identify Valve products. Other names identify their respective owners. No affiliation, endorsement, or official support is implied.

The app icon is generated from the project drawing code. The manager requests a Windows system sound by name. The framework-dependent executable includes Microsoft’s app host under separate terms. See COMPONENTS.md and the included .NET notices. No system sound file or vendor server payload is included.
