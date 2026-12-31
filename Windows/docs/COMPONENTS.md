# Windows QA 3 components and modifications

31 December 2026 · Unofficial Valheim Server Manager contributors · 1.0.0-windows.qa.3

For the QA 3 review.1 packages on 31 December 2026, the UVSM contributors, with OpenAI Codex assistance, updated the test examples and build instructions and specified Git line endings. Publish-Windows.ps1 retains only the debug filename in the Microsoft app host's CodeView path field. This packaging step leaves executable code unchanged. The manager and core source are unchanged from QA 3.

On 31 December 2026 the UVSM contributors, with OpenAI Codex assistance, revised the Windows port for QA 3 following an unlisted server test. This revision separates connection from world readiness, defers scheduled maintenance until the world is ready, explains first-run SteamCMD failures, clears failed setup selections, and adds regression tests and help.

The same contributors revised the Windows port for QA 2 on 31 December 2026 with OpenAI Codex assistance. Changes cover recovery staging, filename handling, incomplete saves, capacity checks, separate installation folders, process conflicts, profile validation, keyboard focus, layout, offline help and automated Windows tests. The license, artwork, key catalog and upstream notices are unchanged.

The Windows port is a C# and WPF adaptation of the project's macOS beta, commit 06459df871467ed9d6b283f1c9465d038097bc78. It reuses the project artwork and 40-key catalog. The contributors adapted the use terms and privacy notice for Windows, retained the project license, and used AI coding assistance. The release checklist and test results are private handoff material.

| Component | Origin and version | Distribution |
| --- | --- | --- |
| Manager, core, tests, help and project notices | UVSM contributors, Windows QA 3 | Project LICENSE. Corresponding source accompanies the QA ZIP |
| UVSM.ico | Existing project drawing, Mac beta 1 | Five project PNG sizes in a Windows icon container |
| Windows x64 app host in UVSM.exe | Microsoft.NETCore.App.Host.win-x64 10.0.16 from the Windows x64 SDK, .NET Foundation and contributors | Microsoft app host license and upstream notices in DOTNET-HOST-LICENSE.txt and DOTNET-THIRD-PARTY-NOTICES.txt. Third-party terms remain independent |
| Build tools | Microsoft .NET SDK 10.0.405, Windows Desktop reference pack 10.0.16 | Build-time only. No external application package references |
| WPF, Windows Forms tray, .NET libraries, Windows APIs, system sound, fonts | Microsoft Windows and .NET 10 Desktop Runtime x64 | Obtain separately. No standalone runtime, system sound, font or Windows SDK files included |
| Valheim, dedicated server, Steam, SteamCMD, PlayFab and their libraries and data | Their respective providers | Excluded. Obtain separately from authorized sources |

The program launches a user-selected tool only. It does not grant provider permissions or verify the origin of that tool. Verify licensing, checksums and the exact SDK and app host package when rebuilding. Public third-party attribution in the unmodified Microsoft notices belongs to its original authors.
