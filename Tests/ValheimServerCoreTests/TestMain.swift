import Foundation
import ValheimServerCore

@main
enum TestRunner {
    static func main() throws {
        var failed = 0

        func check(_ name: String, _ body: () throws -> Void) {
            do {
                try body()
                print("ok  \(name)")
            } catch {
                failed += 1
                print("FAIL \(name): \(error)")
            }
        }

        check("legal acceptance is local and invalidated by document changes") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-legal-\(UUID())")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            for name in ["LICENSE.txt", "USE_TERMS.md", "PRIVACY_AND_THIRD_PARTIES.md"] {
                try "Agreement fixture \(name)".write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
            }
            let suite = "uvsm-legal-fixture-\(UUID())"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let agreement = try LegalAgreement(directory: root)
            try expect(!agreement.isAccepted(in: defaults), "first launch must require acceptance")
            agreement.accept(in: defaults)
            try expect(agreement.isAccepted(in: defaults), "receipt recognizes exact documents")
            try "Changed terms".write(to: root.appendingPathComponent("USE_TERMS.md"), atomically: true, encoding: .utf8)
            let revised = try LegalAgreement(directory: root)
            try expect(revised.version != agreement.version && !revised.isAccepted(in: defaults), "new text requires acceptance")
            try FileManager.default.removeItem(at: root.appendingPathComponent("LICENSE.txt"))
            do { _ = try LegalAgreement(directory: root); throw TestFailure("missing legal document accepted") }
            catch is CocoaError { }
        }

        check("saved configuration restricts local file permissions") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-private-config-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let file = root.appendingPathComponent("config.json")
            try ConfigStore.save(ServerConfig(identity: Identity(name: "ExampleServer", worldName: "exampleworld", password: "fixture-pass-2026")), to: file)
            let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
            try expect((mode?.intValue ?? 0) & 0o777 == 0o600, "config must be owner-only")
        }

        check("updater backup failure prevents installer from touching files") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-update-guard-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let paths = ManagerPaths(root: root, steamCMD: root.appendingPathComponent("steamcmd.sh"), installDirectory: root.appendingPathComponent("server"), home: root)
            try paths.ensureDirectories()
            try FileManager.default.createDirectory(at: paths.installDirectory, withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: paths.steamCMD)
            try FileManager.default.createDirectory(at: paths.serverWorkingDirectory, withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: paths.serverBinary)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: paths.serverBinary.path)
            try Data("incomplete".utf8).write(to: paths.worldsLocal.appendingPathComponent("Example.db"))
            do {
                try ServerUpdater.run(paths: paths, worldName: "Example", keepUnique: 4, runner: FakeServerInstallRunner())
                throw TestFailure("incomplete world did not block update")
            } catch WorldPairError.missingMetadata {}
            try expect(!FileManager.default.fileExists(atPath: paths.installDirectory.appendingPathComponent("partial-download").path), "updater was not invoked")
            try Data("metadata".utf8).write(to: paths.worldsLocal.appendingPathComponent("Example.fwl"))
            do {
                try ServerUpdater.run(paths: paths, worldName: "Example", keepUnique: 4, runner: FakeServerInstallRunner(fail: true))
                throw TestFailure("installer failure ignored")
            } catch InstallationError.commandFailed {}
            try expect(try BackupService.list(in: paths.backups).count == 1, "verified pre-update backup retained")
        }

        check("agent removal verifies ownership and preserves registration on failure") {
            let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let fm = FileManager.default
            let paths = ManagerPaths.default(home: home)
            defer { try? fm.removeItem(at: home) }
            try paths.ensureDirectories()
            try fm.createDirectory(at: paths.launchAgentPlist.deletingLastPathComponent(), withIntermediateDirectories: true)
            func writeRegistration(_ target: URL) throws -> Data {
                let bytes = Data(LaunchAgentPlist.xml(agentBinary: target, logsDirectory: paths.logs).utf8)
                try bytes.write(to: paths.launchAgentPlist)
                return bytes
            }
            let foreign = try writeRegistration(home.appendingPathComponent("foreign"))
            do {
                try LaunchAgentInstaller.retireRegistration(paths: paths) { throw TestFailure("unloaded unowned job") }
                throw TestFailure("unowned registration")
            } catch LaunchAgentError.unexpectedRegistration {}
            try expect(try Data(contentsOf: paths.launchAgentPlist) == foreign, "foreign registration preserved")
            let valid = try writeRegistration(paths.agentBinary)
            do {
                try LaunchAgentInstaller.retireRegistration(paths: paths) { false }
                throw TestFailure("accepted failed unload")
            } catch LaunchAgentError.stillLoaded {}
            try expect(try Data(contentsOf: paths.launchAgentPlist) == valid, "failed unload preserved registration")
            try LaunchAgentInstaller.retireRegistration(paths: paths) { true }
            let saved = try fm.contentsOfDirectory(at: paths.bin, includingPropertiesForKeys: nil)
            try expect(saved.count == 1, "one recovery file")
            try expect(try Data(contentsOf: saved[0]) == valid, "registration recoverable")
            try expect(!fm.fileExists(atPath: paths.launchAgentPlist.path), "registration no longer active")
            try expect(AgentSnapshot(agentAlive: false).isStale, "inactive heartbeat cannot resurrect an agent")
        }

        check("agent binary replacement preserves and rolls back originals") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-agent-stage-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let paths = ManagerPaths(root: root, steamCMD: root.appendingPathComponent("steamcmd.sh"), installDirectory: root.appendingPathComponent("server"), home: root)
            let source = root.appendingPathComponent("source/ValheimServerAgent")
            try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: paths.bin, withIntermediateDirectories: true)
            for (name, payload) in [("ValheimServerAgent", "new-agent"), ("ValheimCPUThrottle", "new-helper")] {
                let file = source.deletingLastPathComponent().appendingPathComponent(name)
                try Data(payload.utf8).write(to: file)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
                try Data("old-\(name)".utf8).write(to: paths.bin.appendingPathComponent(name))
            }
            do {
                try LaunchAgentInstaller.stageBinaries(paths: paths, sourceBinary: source, fileManager: FailingAgentMove())
                throw TestFailure("injected agent replacement failure ignored")
            } catch is CocoaError {}
            try expect(try String(contentsOf: paths.agentBinary, encoding: .utf8) == "old-ValheimServerAgent", "agent rolled back")
            let helper = paths.bin.appendingPathComponent("ValheimCPUThrottle")
            try expect(try String(contentsOf: helper, encoding: .utf8) == "old-ValheimCPUThrottle", "helper rolled back")
            try LaunchAgentInstaller.stageBinaries(paths: paths, sourceBinary: source)
            try expect(try String(contentsOf: paths.agentBinary, encoding: .utf8) == "new-agent", "new agent installed")
            let recovery = try FileManager.default.contentsOfDirectory(at: paths.bin, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix(".agent-recovery-") }
            try expect(recovery.contains { FileManager.default.fileExists(atPath: $0.appendingPathComponent("ValheimServerAgent").path) }, "old binaries retained")
        }

        check("loading invalid persisted settings fails closed") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-invalid-config-\(UUID())")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let file = root.appendingPathComponent("config.json")
            let invalid = ServerConfig(identity: Identity(name: "Example", worldName: "../escape", password: "fixture-pass"))
            try JSONEncoder().encode(invalid).write(to: file)
            do { _ = try ConfigStore.load(from: file); throw TestFailure("invalid persisted config accepted") }
            catch ServerConfigError.invalidWorldName {}
        }

        check("parses ExampleServer start script") {
            let script = Fixture.command
            let config = try LaunchArguments.parseStartScript(script)
            try expect(config.identity.name == "ExampleServer", "name")
            try expect(config.identity.worldName == "exampleworld", "world")
            try expect(config.identity.password == "fixture-pass-2026", "password")
            try expect(config.network.port == 2456, "port")
            try expect(config.network.crossplay, "crossplay")
            try expect(config.network.isPublic == false, "public")
            try expect(config.persistence.saveIntervalSeconds == 900, "save interval")
            try expect(config.persistence.rollingBackupCount == 10, "backups")
        }

        check("round-trips launch arguments") {
            let original = try LaunchArguments.parseStartScript(
                Fixture.command
            )
            let argv = LaunchArguments.argv(from: original, includeHeadlessFlags: true)
            let reconstructed = try LaunchArguments.parseCommandLine((["valheim_server"] + argv).joined(separator: " "))
            try expect(reconstructed.identity == original.identity, "identity")
            try expect(reconstructed.network.port == original.network.port, "port")
            try expect(reconstructed.network.crossplay == original.network.crossplay, "crossplay")
            try expect(reconstructed.persistence == original.persistence, "persistence")
        }

        check("rejects password inside server name") {
            do {
                _ = try ServerConfig(
                    identity: Identity(name: "ExampleServer", worldName: "exampleworld", password: "Example")
                ).validated()
                throw TestFailure("expected passwordContainedInName")
            } catch ServerConfigError.passwordContainedInName {
                return
            }
        }

        check("parses exampleworld.fwl metadata") {
            let metadata = WorldMetadataReader.parse(Fixture.metadata)
            try expect(metadata.worldName == "exampleworld", "world name \(String(describing: metadata.worldName))")
            try expect(metadata.keys.contains(GlobalKey(name: "teleportall")), "teleportall")
            try expect(metadata.keys.contains(GlobalKey(name: "noworkbench")), "noworkbench")
            try expect(metadata.keys.contains(where: { $0.name == "resourcerate" && $0.value == "200" }), "resourcerate")
        }

        check("world key catalog describes ranges") {
            let resource = WorldKeyCatalog.definition(for: "ResourceRate")
            try expect(resource != nil, "resource")
            try expect(resource?.rangeLabel.contains("No documented min/max") == true, resource?.rangeLabel ?? "")
            try expect(WorldKeyCatalog.definition(for: "teleportall")?.kind == .toggle, "toggle")
            try expect(WorldKeyCatalog.flags.contains("deathkeepequip"), "flag list")
            try expect(WorldKeyCatalog.rates.contains("staminaregenrate"), "rate list")
            try expect(WorldKeyCatalog.definition(for: "staminarate")?.kind == .percent(defaultValue: 100), "stamina use")
            try expect(WorldKeyCatalog.definition(for: "staminaregenrate")?.kind == .percent(defaultValue: 100), "stamina regen")
            try expect(WorldKeyCatalog.definition(for: "skillgainrate")?.kind == .percent(defaultValue: 100), "skill gain")
            try expect(WorldKeyCatalog.flags.contains("nobossportals"), "boss portals")
            try expect(WorldKeyCatalog.flags.contains("deathskillsreset"), "skill reset")
        }

        check("boss portal key does not imply no portals") {
            let blob = Data("nobossportals.skillgainrate 150.enemyspeedsize 80.damagetaken 50".utf8)
            let metadata = WorldMetadataReader.parse(blob)
            let names = Set(metadata.keys.map(\.name))
            try expect(names.contains("nobossportals"), "boss \(names)")
            try expect(!names.contains("noportals"), "portals \(names)")
            try expect(metadata.keys.first { $0.name == "skillgainrate" }?.value == "150", "skill")
            try expect(metadata.keys.first { $0.name == "enemyspeedsize" }?.value == "80", "speed")
            try expect(!names.contains("damagetaken"), "player-only key must not be imported as a world modifier")
        }

        check("stamina keys do not steal move-stamina values") {
            let blob = Data("movestaminarate 25.deathkeepequip.staminarate 75.staminaregenrate 350".utf8)
            let metadata = WorldMetadataReader.parse(blob)
            let stamina = metadata.keys.first { $0.name == "staminarate" }?.value
            let move = metadata.keys.first { $0.name == "movestaminarate" }?.value
            let regen = metadata.keys.first { $0.name == "staminaregenrate" }?.value
            try expect(stamina == "75", "stamina \(String(describing: stamina))")
            try expect(move == "25", "move \(String(describing: move))")
            try expect(regen == "350", "regen \(String(describing: regen))")
        }

        check("ignores permission comments") {
            let ids = PermissionLists.parse("// Invented test comment\n\n")
            try expect(ids.isEmpty, "ids \(ids)")
        }

        check("warns on torn write") {
            let folder = try makeWorldFolder(name: "exampleworld", includeNew: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let inspection = try WorldPairValidator.inspect(worldName: "exampleworld", in: folder)
            try expect(inspection.pair.databaseByteCount > 0, "size")
            try expect(
                inspection.warnings == [.incompleteWrite(folder.appendingPathComponent("exampleworld.db.new"))],
                "warning"
            )
        }

        check("import copies world and archives once") {
            let source = try makeLegacyServer()
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-import-\(UUID().uuidString)")
            defer {
                try? FileManager.default.removeItem(at: source)
                try? FileManager.default.removeItem(at: root)
            }
            let paths = ManagerPaths(
                root: root,
                steamCMD: root.appendingPathComponent("steamcmd.sh"),
                installDirectory: root.appendingPathComponent("install")
            )
            let first = try WorldImporter.importLegacyServer(from: source, into: paths)
            try expect(first.config.identity.worldName == "exampleworld", "world")
            try expect(first.archivedPre10, "first archive")
            try expect(FileManager.default.fileExists(atPath: paths.worldsLocal.appendingPathComponent("exampleworld.db").path), "db")
            try expect(first.config.network.crossplay, "crossplay")
            let second = try WorldImporter.importLegacyServer(from: source, into: paths)
            try expect(second.archivedPre10 == false, "second archive skipped")
        }

        check("backup skips duplicates and restore works") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-backup-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let worlds = root.appendingPathComponent("worlds_local")
            let backups = root.appendingPathComponent("backups")
            try FileManager.default.createDirectory(at: worlds, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
            try Data("world-a".utf8).write(to: worlds.appendingPathComponent("exampleworld.db"))
            try Data("meta-a".utf8).write(to: worlds.appendingPathComponent("exampleworld.fwl"))

            let first = try BackupService.snapshot(worldName: "exampleworld", worldsLocal: worlds, backupsRoot: backups, keepUnique: 4)
            let duplicate = try BackupService.snapshot(worldName: "exampleworld", worldsLocal: worlds, backupsRoot: backups, keepUnique: 4)
            try expect(first != nil, "first snapshot")
            try expect(duplicate == nil, "duplicate skipped")

            try Data("world-b".utf8).write(to: worlds.appendingPathComponent("exampleworld.db"))
            let second = try BackupService.snapshot(worldName: "exampleworld", worldsLocal: worlds, backupsRoot: backups, keepUnique: 4)
            try expect(second != nil, "second snapshot")

            try BackupService.restore(worldName: "exampleworld", from: first!.folder, worldsLocal: worlds, backupsRoot: backups)
            let restored = try String(contentsOf: worlds.appendingPathComponent("exampleworld.db"), encoding: .utf8)
            try expect(restored == "world-a", "restored \(restored)")
        }

        check("idle CPU preference defaults on for old configs and preserves explicit off") {
            let defaults = Operations()
            try expect(defaults.idleCPUThrottlingEnabled, "new default")
            var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(defaults)) as! [String: Any]
            object.removeValue(forKey: "idleCPUThrottlingEnabled")
            let legacy = try JSONDecoder().decode(Operations.self, from: JSONSerialization.data(withJSONObject: object))
            try expect(legacy == defaults, "old configs retain other settings and default on")
            var off = defaults; off.idleCPUThrottlingEnabled = false
            let decoded = try JSONDecoder().decode(Operations.self, from: JSONEncoder().encode(off))
            try expect(decoded == off && !decoded.idleCPUThrottlingEnabled, "explicit disable survives save")
        }

        check("idle throttle waits for actual world load and 15 seconds of quiet") {
            var policy = IdleCPUThrottlePolicy()
            policy.observe("Game server connected", now: 0)
            try expect(!policy.shouldThrottle(enabled: true, now: 200), "network-ready is not world-ready")
            policy.observe("Loading: Done. Total seconds sinze ZNet start: 21", now: 200)
            try expect(!policy.shouldThrottle(enabled: true, now: 300), "world-ready still needs backend registration")
            policy.observe("Opened Steam server", now: 200)
            try expect(!policy.shouldThrottle(enabled: true, now: 214.99), "grace")
            try expect(policy.shouldThrottle(enabled: true, now: 215), "empty ready world")
            try expect(!policy.shouldThrottle(enabled: false, now: 216), "disable releases cap")
        }

        check("idle throttle wakes before character entry and returns after departure") {
            var policy = readyIdlePolicy()
            try expect(policy.shouldThrottle(enabled: true, now: 15), "initially idle")
            policy.observe("PlayFab listen socket child connected to remote player fixture", now: 20)
            try expect(!policy.shouldThrottle(enabled: true, now: 20), "earliest published connection wakes")
            policy.observe("Player joined server test, now 1 player(s)", now: 21)
            policy.observe("Got character ZDOID from Oak : 100:1", now: 30)
            try expect(!policy.shouldThrottle(enabled: true, now: 500), "active character never throttled")
            policy.observe("Player connection lost server test, now 1 player(s)", now: 501)
            try expect(!policy.shouldThrottle(enabled: true, now: 600), "transient connection loss retains character")
            policy.observe("Destroying abandoned non persistent zdo 100:999 owner 100", now: 601)
            try expect(!policy.shouldThrottle(enabled: true, now: 700), "unrelated object is not departure")
            policy.observe("Destroying abandoned non persistent zdo 100:1 owner 100", now: 701)
            policy.observe("Player connection lost server test, now 0 player(s)", now: 701)
            try expect(!policy.shouldThrottle(enabled: true, now: 715.99), "departure grace")
            try expect(policy.shouldThrottle(enabled: true, now: 716), "re-throttled")
            policy.observe("Got handshake from client playfab/fixture", now: 717)
            try expect(!policy.shouldThrottle(enabled: true, now: 717), "rejoin wakes immediately")
        }

        check("idle throttle fails open for unknown players saves and network recovery") {
            var policy = readyIdlePolicy()
            policy.observe("Session test is active with 1 player(s)", now: 10)
            try expect(!policy.shouldThrottle(enabled: true, now: 500), "unnamed player must not be throttled")
            policy.observe("Session test is active with 0 player(s)", now: 501)
            try expect(policy.shouldThrottle(enabled: true, now: 516), "explicit empty count")
            policy.observe(" ### Save World Thread Started! ###", now: 520)
            try expect(!policy.shouldThrottle(enabled: true, now: 600), "save is unrestricted")
            policy.observe("World save (5/5) done. Total time [100ms]", now: 601)
            try expect(policy.shouldThrottle(enabled: true, now: 616), "save grace")
            policy.observe("PlayFab network error", now: 620)
            try expect(!policy.shouldThrottle(enabled: true, now: 679), "recovery is unrestricted")
            try expect(!policy.shouldThrottle(enabled: true, now: 680), "new idle grace after recovery")
            try expect(policy.shouldThrottle(enabled: true, now: 695), "recovered idle")
        }

        check("server log buffer preserves split UTF8 and connection markers") {
            var buffer = ServerLogBuffer()
            let bytes = Array("Got character ZDOID from Éowyn : 123:1\nsecond\r\nlast".utf8)
            var lines: [String] = []
            for byte in bytes { lines += buffer.append(Data([byte])) }
            lines += buffer.finish()
            try expect(lines == ["Got character ZDOID from Éowyn : 123:1", "second", "last"], "complete lines preserved")
            try expect(buffer.finish().isEmpty, "final fragment emitted once")
        }

        check("server process delivers short lines before exit and drains trailing output") {
            let controller = ServerProcessController()
            let output = FixtureInstallOutput()
            let first = DispatchSemaphore(value: 0)
            let exited = DispatchSemaphore(value: 0)
            controller.onLogLine = { line in output.append(line); if line == "connection ready" { first.signal() } }
            controller.onExit = { _ in exited.signal() }
            try controller.start(binary: URL(fileURLWithPath: "/bin/sh"),
                                 workingDirectory: FileManager.default.temporaryDirectory,
                                 arguments: ["-c", "printf 'connection '; /bin/sleep 0.1; printf 'ready\\n'; /bin/sleep 2; printf 'tail'"])
            defer { if controller.isRunning { controller.interrupt(); controller.waitUntilExit() } }
            try expect(first.wait(timeout: .now() + 1) == .success, "short line must be available before exit")
            try expect(exited.wait(timeout: .now() + 5) == .success, "process exits")
            try expect(output.lines == ["connection ready", "tail"], "exit notification follows complete output")
        }

        check("parses join code and player count") {
            var snapshot = ConnectSnapshot()
            LogParser.apply(#"Session "ExampleServer" registered with join code 111111"#, to: &snapshot)
            LogParser.apply(
                #"Session "ExampleServer" with join code 111111 and IP 203.0.113.10:2456 is active with 3 player(s)"#,
                to: &snapshot
            )
            LogParser.apply(#"Player joined server "ExampleServer" that has join code 222222, now 1 player(s)"#, to: &snapshot)
            LogParser.apply("Got character ZDOID from ExamplePlayer : 123:1", to: &snapshot)
            try expect(snapshot.playerCount == 1, "count")
            try expect(snapshot.players.map(\.name) == ["ExamplePlayer"], "\(snapshot.players)")
        }

        check("PlayFab recovery preserves characters without double decrementing counts") {
            var snapshot = ConnectSnapshot()
            LogParser.apply("Player joined server test, now 2 player(s)", to: &snapshot)
            LogParser.apply("Got character ZDOID from Oak : 100:1", to: &snapshot)
            LogParser.apply("Got character ZDOID from Birch : 200:1", to: &snapshot)
            LogParser.apply("Player connection lost server test, now 2 player(s)", to: &snapshot)
            LogParser.apply("Player connection lost server test, now 2 player(s)", to: &snapshot)
            LogParser.apply("Player joined server test, now 2 player(s)", to: &snapshot)
            try expect(snapshot.players.map(\.name) == ["Oak", "Birch"], "temporary recovery must retain names")
            try expect(snapshot.playerCount == 2, "connection-lost counts must not be decremented")
            try expect(snapshot.characterJoinSequence == 2, "recovery is not another world entry")
            LogParser.apply("Destroying abandoned non persistent zdo 100:999 owner 100", to: &snapshot)
            try expect(snapshot.players.count == 2, "owned object is not the character")
            LogParser.apply("Destroying abandoned non persistent zdo 100:1 owner 100", to: &snapshot)
            LogParser.apply("Destroying abandoned non persistent zdo 100:1 owner 100", to: &snapshot)
            try expect(snapshot.players.map(\.name) == ["Birch"] && snapshot.playerCount == 1, "remove only departed character once")
            LogParser.apply("Got character ZDOID from Oak : 300:1", to: &snapshot)
            try expect(snapshot.players.count == 2 && snapshot.playerCount == 2, "rejoin restores character")
            try expect(snapshot.characterJoinSequence == 3, "rejoin generates a sound event")
        }

        check("duplicate character logs and late cleanup do not remove rejoined character") {
            var snapshot = ConnectSnapshot()
            LogParser.apply("Got character ZDOID from Oak : 100:1", to: &snapshot)
            LogParser.apply("Got character ZDOID from Oak : 100:1", to: &snapshot)
            try expect(snapshot.characterJoinSequence == 1, "duplicate suppressed")
            LogParser.apply("Got character ZDOID from Oak : 200:1", to: &snapshot)
            LogParser.apply("Destroying abandoned non persistent zdo 100:1 owner 100", to: &snapshot)
            try expect(snapshot.players.count == 1 && snapshot.players[0].characterID == "200:1", "late cleanup ignored")
            try expect(snapshot.characterJoinSequence == 2, "new character instance is a rejoin")
            LogParser.apply("Unregister PlayFab server test", to: &snapshot)
            try expect(snapshot.players.isEmpty && snapshot.playerCount == 0, "shutdown clears roster")
        }

        check("join sound polling is silent on launch and detects rejoin between polls") {
            var tracker = PlayerJoinSoundTracker()
            try expect(!tracker.observe(session: "pid1", sequence: 5), "initial roster is silent")
            try expect(!tracker.observe(session: "pid1", sequence: 5), "unchanged poll is silent")
            try expect(tracker.observe(session: "pid1", sequence: 6), "rejoin between polls is heard")
            try expect(!tracker.observe(session: "pid1", sequence: 6), "only once")
            try expect(!tracker.observe(session: "pid2", sequence: 0), "new server baselines counter")
            try expect(tracker.observe(session: "pid2", sequence: 1), "first new entry")
            try expect(!tracker.observe(session: "pid2", sequence: 0), "counter reset does not chime")
        }

        check("character identity and join events survive agent serialization") {
            var snapshot = ConnectSnapshot()
            LogParser.apply("Got character ZDOID from Oak : 100:1", to: &snapshot)
            let decoded = try JSONDecoder().decode(ConnectSnapshot.self, from: JSONEncoder().encode(snapshot))
            try expect(decoded == snapshot, "new fields round trip")
            let oldPlayer = try JSONDecoder().decode(ConnectedPlayer.self, from: Data(#"{"name":"Oak"}"#.utf8))
            try expect(oldPlayer.characterID == nil, "older agent player records remain readable")
        }

        check("decodes agent snapshot without players field") {
            let json = """
            {"isConnected":true,"joinCode":"222222","publicAddress":"203.0.113.10:2456","localAddresses":["192.0.2.10"],"playerCount":1}
            """.data(using: .utf8)!
            let snapshot = try JSONDecoder().decode(ConnectSnapshot.self, from: json)
            try expect(snapshot.joinCode == "222222", "code")
            try expect(snapshot.publicAddress == "203.0.113.10:2456", "ip")
            try expect(snapshot.players.isEmpty, "players default")
        }

        check("parses playfab ip line") {
            var snapshot = ConnectSnapshot()
            LogParser.apply(#"Register PlayFab server "ExampleServer" with IP 203.0.113.10:2456"#, to: &snapshot)
            try expect(snapshot.publicAddress == "203.0.113.10:2456", "\(String(describing: snapshot.publicAddress))")
        }

        check("clears connect info after shutdown") {
            var snapshot = ConnectSnapshot()
            LogParser.apply("Game server connected", to: &snapshot)
            LogParser.apply(#"Session "ExampleServer" registered with join code 222222"#, to: &snapshot)
            LogParser.apply("Unregister PlayFab server \"ExampleServer\" and leaving network", to: &snapshot)
            LogParser.apply("Steam manager on destroy", to: &snapshot)
            try expect(snapshot.isConnected == false, "disconnected")
            try expect(snapshot.joinCode == nil, "join cleared")
        }

        check("import copies a user world folder") {
            let source = try makeWorldFolder(name: "oakvale", includeNew: false)
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-user-import-\(UUID().uuidString)")
            defer {
                try? FileManager.default.removeItem(at: source)
                try? FileManager.default.removeItem(at: root)
            }
            let paths = ManagerPaths(
                root: root,
                steamCMD: root.appendingPathComponent("steamcmd.sh"),
                installDirectory: root.appendingPathComponent("install")
            )
            var config = ServerConfig(identity: Identity(name: "Oak", worldName: "placeholder", password: "fixture-pass-2026"))
            try WorldImporter.importUserSelected(from: source, into: paths, config: &config)
            try expect(config.identity.worldName == "oakvale", "name")
            try expect(
                FileManager.default.fileExists(atPath: paths.worldsLocal.appendingPathComponent("oakvale.db").path),
                "db"
            )
        }

        check("warning copy") {
            try expect(WarningNotifier.message(minutesRemaining: 15, action: "restart").contains("15 minutes"), "15")
            try expect(WarningNotifier.message(minutesRemaining: 1, action: "backup").contains("1 minute"), "1")
            try expect(
                !WarningNotifier.message(minutesRemaining: 1, action: "backup").contains("safe place"),
                "backup stays online"
            )
        }

        check("steamcmd pins macos") {
            let process = SteamCMD.updateProcess(
                steamCMD: URL(fileURLWithPath: "/tmp/UVSM-fixture/Steam/steamcmd.sh"),
                installDirectory: URL(fileURLWithPath: "/tmp/UVSM-fixture/valheim_server")
            )
            guard let login = process.arguments?.firstIndex(of: "+login") else { throw TestFailure("missing login") }
            try expect(process.arguments?.dropFirst(login + 1).first == "anonymous", "anonymous login only")
            try expect(process.arguments?.contains("macos") == true, "macos")
            try expect(process.arguments?.contains("896660") == true, "app")
            try expect(process.arguments?.contains("/tmp/UVSM-fixture/valheim_server") == true, "dir")
        }

        check("fresh installation uses a new directory and preserves existing server files") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-install-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let paths = ManagerPaths(root: root.appendingPathComponent("support"), steamCMD: root.appendingPathComponent("steamcmd.sh"), installDirectory: root.appendingPathComponent("existing"), home: root)
            try FileManager.default.createDirectory(at: paths.installDirectory, withIntermediateDirectories: true)
            let sentinel = paths.installDirectory.appendingPathComponent("existing-world")
            try Data("untouched".utf8).write(to: sentinel)
            try Data("fake SteamCMD; never execute".utf8).write(to: paths.steamCMD)
            let record = try ServerInstaller.installNew(steamCMD: paths.steamCMD, paths: paths, runner: FakeServerInstallRunner())
            try expect(record.directoryPath != paths.installDirectory.path, "never install into the existing directory")
            try expect(record.directoryPath.hasPrefix(paths.root.appendingPathComponent("installations").path + "/"), "fresh managed directory")
            try expect(try Data(contentsOf: sentinel) == Data("untouched".utf8), "existing world unchanged")
            try expect(!FileManager.default.fileExists(atPath: paths.configFile.path), "installer does not create a world config")
            try expect(!FileManager.default.fileExists(atPath: paths.installationFile.path), "failed/unfinished setup cannot select itself")
            try record.save(to: paths)
            let restored = try ServerInstallation.load(from: paths)
            try expect(restored == record, "installation record round trip")
            try expect(FileManager.default.isExecutableFile(atPath: record.applying(to: paths).serverBinary.path), "new executable located")
        }

        check("failed installation retains partial files without selecting an installation") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-install-fail-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let paths = ManagerPaths(root: root, steamCMD: root.appendingPathComponent("steamcmd.sh"), installDirectory: root.appendingPathComponent("existing"), home: root)
            try Data("fake".utf8).write(to: paths.steamCMD)
            do {
                _ = try ServerInstaller.installNew(steamCMD: paths.steamCMD, paths: paths, runner: FakeServerInstallRunner(fail: true))
                throw TestFailure("expected install failure")
            } catch InstallationError.installFailed(let directory, _) {
                try expect(FileManager.default.fileExists(atPath: URL(fileURLWithPath: directory).appendingPathComponent("partial-download").path), "partial download retained")
            }
            try expect(try ServerInstallation.load(from: paths) == nil, "no installation selected after failure")
        }

        check("SteamCMD success without a server executable is not setup completion") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-install-empty-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let paths = ManagerPaths(root: root, steamCMD: root.appendingPathComponent("steamcmd.sh"), installDirectory: root.appendingPathComponent("existing"), home: root)
            try Data("fake".utf8).write(to: paths.steamCMD)
            do {
                _ = try ServerInstaller.installNew(steamCMD: paths.steamCMD, paths: paths, runner: FakeServerInstallRunner(createBinary: false))
                throw TestFailure("expected missing server failure")
            } catch InstallationError.installFailed {}
        }

        check("existing installation selection supports nested and direct server layouts") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-existing-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            for relative in ["valheim_server/Valheim", "Valheim"] {
                let folder = root.appendingPathComponent(UUID().uuidString)
                let binary = folder.appendingPathComponent(relative)
                try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("do not execute".utf8).write(to: binary)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
                let record = try ServerInstallation.locate(in: folder, steamCMD: root.appendingPathComponent("steamcmd.sh"))
                try expect(record.executableRelativePath == relative, "selected layout")
                try expect(try Data(contentsOf: binary) == Data("do not execute".utf8), "existing executable unchanged")
            }
        }

        check("server selection rejects an executable directory") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-not-server-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root.appendingPathComponent("Valheim"), withIntermediateDirectories: true)
            do {
                _ = try ServerInstallation.locate(in: root, steamCMD: root.appendingPathComponent("steamcmd.sh"))
                throw TestFailure("a directory is not a server executable")
            } catch InstallationError.serverNotFound {}
        }

        check("manager and agent resolve saved paths while preserving legacy defaults") {
            let home = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-install-home-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: home) }
            let legacy = ManagerPaths.default(home: home)
            try expect(legacy.installDirectory == home.appendingPathComponent("valheim_server"), "existing paths preserved before setup")
            try expect(legacy.home == home, "test home stays isolated")
            let record = ServerInstallation(steamCMDPath: home.appendingPathComponent("official Steam/steamcmd.sh").path, directoryPath: home.appendingPathComponent("my server").path, executableRelativePath: "Valheim")
            try record.save(to: legacy)
            let resolved = ManagerPaths.default(home: home)
            try expect(resolved.steamCMD.path == record.steamCMDPath, "shared SteamCMD path")
            try expect(resolved.serverBinary == home.appendingPathComponent("my server/Valheim"), "shared executable path")
            try expect(resolved.serverWorkingDirectory.path == home.appendingPathComponent("my server").path, "working directory follows the executable")
        }

        check("invalid setup selections do not allocate a server directory") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-install-invalid-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let paths = ManagerPaths(root: root, steamCMD: root.appendingPathComponent("missing.sh"), installDirectory: root.appendingPathComponent("existing"), home: root)
            do {
                _ = try ServerInstaller.installNew(steamCMD: paths.steamCMD, paths: paths, runner: FakeServerInstallRunner())
                throw TestFailure("expected missing SteamCMD failure")
            } catch InstallationError.steamCMDNotFound {}
            try expect(!FileManager.default.fileExists(atPath: root.path), "invalid input made no directories")
            do {
                try ServerInstallation(steamCMDPath: paths.steamCMD.path, directoryPath: root.path, executableRelativePath: "../Valheim").save(to: paths)
                throw TestFailure("invalid path saved")
            } catch InstallationError.invalidRecord {}
        }

        check("installation output runner uses only its selected script and preserves path arguments") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-script-fixture-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let script = root.appendingPathComponent("steamcmd.sh")
            // This is a two-line fixture, not SteamCMD. It performs no installation or download.
            try Data(#"""
            printf '%s\n' "$4"
            printf '%s\n' 'fixture complete'
            printf "%s\n" "Success! App '896660' fully installed."
            """#.utf8).write(to: script)
            let output = FixtureInstallOutput()
            let destination = root.appendingPathComponent("server folder with spaces")
            try SteamCMDInstallRunner().run(steamCMD: script, directory: destination) { output.append($0) }
            try expect(output.lines == [destination.path, "fixture complete", "Success! App '896660' fully installed."], "streamed output and intact directory argument")
        }

        check("zero exit alone is not an installation success confirmation") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-script-unconfirmed-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let script = root.appendingPathComponent("steamcmd.sh")
            try Data("exit 0".utf8).write(to: script)
            do {
                try SteamCMDInstallRunner().run(steamCMD: script, directory: root) { _ in }
                throw TestFailure("expected missing confirmation failure")
            } catch InstallationError.notConfirmed {}
        }

        check("installation output runner reports command failure") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-script-fail-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let script = root.appendingPathComponent("steamcmd.sh")
            try Data("exit 7".utf8).write(to: script)
            do {
                try SteamCMDInstallRunner().run(steamCMD: script, directory: root) { _ in }
                throw TestFailure("expected command failure")
            } catch InstallationError.commandFailed(let code) {
                try expect(code == 7, "exit status propagated")
            }
        }

        check("copying a classic world onto itself preserves both files") {
            let folder = try makeWorldFolder(name: "Dedicated", includeNew: false)
            defer { try? FileManager.default.removeItem(at: folder) }
            let pair = try WorldPairValidator.inspect(worldName: "Dedicated", in: folder).pair
            let beforeDB = try Data(contentsOf: pair.databaseURL)
            let beforeFWL = try Data(contentsOf: pair.metadataURL)
            try WorldImporter.copyPair(pair, to: folder)
            try expect(try Data(contentsOf: pair.databaseURL) == beforeDB, "database preserved")
            try expect(try Data(contentsOf: pair.metadataURL) == beforeFWL, "metadata preserved")
        }

        check("copying a chunk world through its own path alias preserves the world") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-self-copy-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let worlds = root.appendingPathComponent("worlds")
            let world = worlds.appendingPathComponent("Dedicated")
            try FileManager.default.createDirectory(at: world, withIntermediateDirectories: true)
            let chunk = world.appendingPathComponent("00_00__0_8.chunk")
            try Data("untouched chunk".utf8).write(to: chunk)
            try Data("metadata".utf8).write(to: world.appendingPathComponent("_main.1.fwl2"))
            try Data("database".utf8).write(to: world.appendingPathComponent("_main.1.db2"))
            let alias = root.appendingPathComponent("alias")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: worlds)
            let pair = try WorldPairValidator.inspect(worldName: "Dedicated", in: worlds).pair
            try WorldImporter.copyPair(pair, to: alias)
            try expect(try Data(contentsOf: chunk) == Data("untouched chunk".utf8), "chunk preserved through alias")
        }

        check("direct managed chunk import preserves its source") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-direct-import-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let paths = ManagerPaths(root: root, steamCMD: root.appendingPathComponent("steamcmd.sh"), installDirectory: root.appendingPathComponent("install"))
            let world = paths.worldsLocal.appendingPathComponent("Example")
            try FileManager.default.createDirectory(at: world, withIntermediateDirectories: true)
            try Data("chunk".utf8).write(to: world.appendingPathComponent("0.chunk"))
            try Data("metadata".utf8).write(to: world.appendingPathComponent("_main.1.fwl2"))
            var config = ServerConfig(identity: Identity(name: "Server", worldName: "Example", password: "fixture-pass"))
            try WorldImporter.importUserSelected(from: world, into: paths, config: &config)
            try expect(try Data(contentsOf: world.appendingPathComponent("0.chunk")) == Data("chunk".utf8), "self import must preserve source")
        }

        check("import collision and failed copy preserve destination") {
            let source = try makeWorldFolder(name: "Example", includeNew: false)
            let destination = try makeWorldFolder(name: "Example", includeNew: false)
            defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: destination) }
            let db = destination.appendingPathComponent("Example.db")
            try Data("original".utf8).write(to: db)
            let pair = try WorldPairValidator.inspect(worldName: "Example", in: source).pair
            do { try WorldImporter.copyPair(pair, to: destination); throw TestFailure("collision accepted") }
            catch WorldCopyError.destinationExists {}
            try FileManager.default.removeItem(at: pair.metadataURL)
            do { try WorldImporter.copyPair(pair, to: destination, replacingExisting: true); throw TestFailure("missing source accepted") }
            catch is CocoaError {}
            try expect(try Data(contentsOf: db) == Data("original".utf8), "existing world untouched")
        }

        check("copy refuses collisions with a different world storage format") {
            let source = try makeWorldFolder(name: "Example", includeNew: false)
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-format-\(UUID())")
            defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: destination) }
            let chunk = destination.appendingPathComponent("Example")
            try FileManager.default.createDirectory(at: chunk, withIntermediateDirectories: true)
            try Data("untouched".utf8).write(to: chunk.appendingPathComponent("0.chunk"))
            let pair = try WorldPairValidator.inspect(worldName: "Example", in: source).pair
            do { try WorldImporter.copyPair(pair, to: destination, replacingExisting: true); throw TestFailure("cross-format replacement accepted") }
            catch WorldCopyError.incompatibleStorage {}
            try expect(try Data(contentsOf: chunk.appendingPathComponent("0.chunk")) == Data("untouched".utf8), "other format preserved")
        }

        check("replacement failure rolls back both original files") {
            let source = try makeWorldFolder(name: "Example", includeNew: false)
            let destination = try makeWorldFolder(name: "Example", includeNew: false)
            defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: destination) }
            let db = destination.appendingPathComponent("Example.db")
            let meta = destination.appendingPathComponent("Example.fwl")
            try Data("original-db".utf8).write(to: db)
            try Data("original-meta".utf8).write(to: meta)
            let pair = try WorldPairValidator.inspect(worldName: "Example", in: source).pair
            do {
                try WorldImporter.copyPair(pair, to: destination, fileManager: FailingWorldMove(), replacingExisting: true)
                throw TestFailure("injected failure was ignored")
            } catch is CocoaError {}
            try expect(try Data(contentsOf: db) == Data("original-db".utf8), "database rolled back")
            try expect(try Data(contentsOf: meta) == Data("original-meta".utf8), "metadata rolled back")
        }

        check("world inspection rejects symlinks and traversal") {
            let source = try makeWorldFolder(name: "Example", includeNew: false)
            defer { try? FileManager.default.removeItem(at: source) }
            let metadata = source.appendingPathComponent("Example.fwl")
            try FileManager.default.removeItem(at: metadata)
            try FileManager.default.createSymbolicLink(at: metadata, withDestinationURL: source.appendingPathComponent("Example.db"))
            do { _ = try WorldPairValidator.inspect(worldName: "Example", in: source); throw TestFailure("symlink accepted") }
            catch WorldPairError.unsupportedEntry {}
            do { _ = try WorldPairValidator.inspect(worldName: "../Example", in: source); throw TestFailure("traversal accepted") }
            catch ServerConfigError.invalidWorldName {}
        }

        check("restore rejects corrupt and external backups without modifying world") {
            let worlds = try makeWorldFolder(name: "Example", includeNew: false)
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-restore-check-\(UUID())")
            defer { try? FileManager.default.removeItem(at: worlds); try? FileManager.default.removeItem(at: root) }
            let record = try BackupService.snapshot(worldName: "Example", worldsLocal: worlds, backupsRoot: root, keepUnique: 4)!
            try Data("corrupted".utf8).write(to: record.folder.appendingPathComponent("Example.db"))
            do { try BackupService.restore(worldName: "Example", from: record.folder, worldsLocal: worlds, backupsRoot: root); throw TestFailure("corrupt backup accepted") }
            catch BackupError.checksumMismatch {}
            do { try BackupService.restore(worldName: "Example", from: worlds, worldsLocal: worlds, backupsRoot: root); throw TestFailure("external path accepted") }
            catch BackupError.invalidLocation {}
            try expect(try Data(contentsOf: worlds.appendingPathComponent("Example.db")) == Data("db".utf8), "world unchanged")
        }

        check("world names cannot escape their save directory") {
            for name in ["..", ".", "../world", "/world", "folder\\world", "world\nname"] {
                do {
                    _ = try ServerConfig(identity: Identity(name: "Test", worldName: name, password: "fixture-only")).validated()
                    throw TestFailure("accepted path-like world name")
                } catch ServerConfigError.invalidWorldName {}
            }
        }

        check("backup retention is per world, recoverable, and verifies matching copies") {
            let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let fm = FileManager.default
            defer { try? fm.removeItem(at: home) }
            let paths = ManagerPaths.default(home: home)
            try paths.ensureDirectories()
            func snapshot(_ world: String, tag: String? = nil) throws -> BackupRecord {
                guard let record = try BackupService.snapshot(worldName: world, worldsLocal: paths.worldsLocal,
                        backupsRoot: paths.backups, keepUnique: 1, tag: tag) else { throw TestFailure("unexpected duplicate") }
                return record
            }
            for name in ["First", "Second"] {
                for ext in ["db", "fwl"] {
                    try Data("same".utf8).write(to: paths.worldsLocal.appendingPathComponent("\(name).\(ext)"))
                }
            }
            let old = try snapshot("First")
            let second = try snapshot("Second")
            let tagged = try snapshot("First", tag: "manual")
            try Data("corrupt".utf8).write(to: old.folder.appendingPathComponent("First.db"))
            let repaired = try snapshot("First")
            let list = try BackupService.list(in: paths.backups)
            let names = Set(list.map { $0.folder.lastPathComponent })
            try expect(names == Set([second, tagged, repaired].map { $0.folder.lastPathComponent }), "only older automatic copies of this world retire")
            let retired = paths.backups.appendingPathComponent("Retired").appendingPathComponent(old.folder.lastPathComponent)
            try expect(try Data(contentsOf: retired.appendingPathComponent("First.db")) == Data("corrupt".utf8), "retired bytes preserved")
            let alias = paths.backups.appendingPathComponent("Alias")
            try fm.createSymbolicLink(at: alias, withDestinationURL: repaired.folder)
            try expect(try BackupService.list(in: paths.backups).count == 3, "ignore symlink backup")
            do {
                try BackupService.restore(worldName: "First", from: alias, worldsLocal: paths.worldsLocal, backupsRoot: paths.backups)
                throw TestFailure("restored a symlink")
            } catch BackupError.invalidLocation {}
        }

        check("user import cannot set the join password from a script") {
            let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let paths = ManagerPaths.default(home: home)
            let source = try makeLegacyServer()
            defer {
                try? FileManager.default.removeItem(at: source)
                try? FileManager.default.removeItem(at: home)
            }
            var config = ServerConfig(identity: Identity(name: "Selected", worldName: "Dedicated", password: ""), network: Network(port: 2460))
            do {
                try WorldImporter.importUserSelected(from: source, into: paths, config: &config)
                throw TestFailure("blank password")
            } catch is ServerConfigError {}
            try expect(!FileManager.default.fileExists(atPath: paths.root.path), "no copy before validating setup")
            config.identity.password = "test-destination-only"
            try WorldImporter.importUserSelected(from: source, into: paths, config: &config)
            try expect(config.identity.password == "test-destination-only" && config.network.port == 2460, "destination settings preserved")
            try expect(config.identity.name == "Selected" && config.identity.worldName == "exampleworld", "world selected")
        }

        check("local configuration detects stale edits and rejects corrupt originals") {
            let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let paths = ManagerPaths.default(home: home)
            defer { try? FileManager.default.removeItem(at: home) }
            try paths.ensureDirectories()
            let mode = try FileManager.default.attributesOfItem(atPath: paths.root.path)[.posixPermissions] as? NSNumber
            try expect((mode?.intValue ?? 0) & 0o777 == 0o700, "private data folder")
            let original = ServerConfig(identity: Identity(name: "Example", worldName: "Alpha", password: "fixture-only"))
            try ConfigStore.saveIfUnchanged(original, replacing: nil, to: paths.configFile)
            var newer = original
            newer.identity.name = "Edited"
            try ConfigStore.saveIfUnchanged(newer, replacing: original, to: paths.configFile)
            do {
                try ConfigStore.saveIfUnchanged(original, replacing: original, to: paths.configFile)
                throw TestFailure("stale write")
            } catch ConfigStore.Conflict.changed {}
            try expect(try ConfigStore.load(from: paths.configFile) == newer, "newer settings preserved")
            try Data("invalid".utf8).write(to: paths.configFile)
            do {
                try ConfigStore.saveIfUnchanged(original, replacing: nil, to: paths.configFile)
                throw TestFailure("overwrote unreadable file")
            } catch ConfigStore.Conflict.changed {}
            try expect(try Data(contentsOf: paths.configFile) == Data("invalid".utf8), "original retained")
        }

        check("a launched process cannot echo its join password to the console") {
            let controller = ServerProcessController()
            let output = FixtureInstallOutput()
            let exited = DispatchSemaphore(value: 0)
            controller.onLogLine = { output.append($0) }
            controller.onExit = { _ in exited.signal() }
            try controller.start(binary: URL(fileURLWithPath: "/bin/sh"), workingDirectory: FileManager.default.temporaryDirectory,
                                 arguments: ["-c", "printf '%s\\n' \"$2\"; printf '%s\\n' \"$1 $2\"", "fixture", "-password", "fixture-only"])
            try expect(exited.wait(timeout: .now() + 5) == .success, "process exits")
            try expect(output.lines.count == 2 && !output.lines.joined().contains("fixture-only"), "both lines filtered")
            for value in ["fixture\npass", "test\rpass", "abc\0def"] {
                do {
                    _ = try ServerConfig(identity: Identity(name: "Example", worldName: "Example", password: value)).validated()
                    throw TestFailure("password crosses log boundary")
                } catch ServerConfigError.invalidControlCharacter {}
            }
        }

        check("log filter removes credentials and leaves player events") {
            for line in ["-password fixture-only", "+login sample fixture-only", "Authorization: fixture-only",
                         "refresh_token=fixture-only", "password = fixture-only"] {
                try expect(!LogPrivacy.redacted(line).contains("fixture-only"), "sensitive command")
            }
            try expect(LogPrivacy.redacted("hello fixture-only", password: "fixture-only") == "hello [redacted]", "bare join password")
            try expect(LogPrivacy.redacted("Game server connected") == "Game server connected", "event retained")
        }

        check("untrusted executable paths and linked installations are rejected") {
            let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let fm = FileManager.default
            let paths = ManagerPaths.default(home: home)
            defer { try? fm.removeItem(at: home) }
            try paths.ensureDirectories()
            for path in ["../Valheim", "/tmp/other", "other", "bin/Valheim"] {
                let bad = ServerInstallation(steamCMDPath: paths.steamCMD.path, directoryPath: paths.installDirectory.path, executableRelativePath: path)
                try JSONEncoder().encode(bad).write(to: paths.installationFile)
                do { _ = try ServerInstallation.load(from: paths); throw TestFailure("unsafe path") }
                catch InstallationError.invalidRecord {}
            }
            try fm.createDirectory(at: paths.serverWorkingDirectory, withIntermediateDirectories: true)
            let target = home.appendingPathComponent("example")
            try Data("fixture".utf8).write(to: target)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
            try fm.createSymbolicLink(at: paths.serverBinary, withDestinationURL: target)
            try expect(!ServerInstallation.hasServer(in: paths.installDirectory, relative: paths.serverRelativePath), "linked binary")
            do {
                try ServerUpdater.run(paths: paths, worldName: "Example", keepUnique: 2, runner: FakeServerInstallRunner())
                throw TestFailure("updater used unverified target")
            } catch InstallationError.serverNotFound {}
        }

        check("manual updates and occupied servers cancel pending automatic updates") {
            let now = Date()
            let pending = ScheduleMemory(lastBackupAt: now, pending: PendingJob(action: .update, deadline: now))
            var options = Operations(restart: .off)
            try expect(options.update == .manual, "new installs must opt in")
            try expect(try JSONDecoder().decode(Operations.self, from: Data("{}".utf8)).update == .manual, "missing field must not schedule installation")
            for count in [0, 1] {
                if count == 1 { options.update = .whenAvailableIfEmpty }
                let result = SchedulePlanner.decide(now: now, operations: options, memory: pending, playerCount: count)
                try expect(result.fire == nil && result.memory.pending == nil, "cancel outdated update")
            }
            let restart = ScheduleMemory(lastBackupAt: now, pending: PendingJob(action: .restart, deadline: now))
            try expect(SchedulePlanner.decide(now: now, operations: options, memory: restart, playerCount: 1).fire == nil, "restart switched off")
        }

        check("first interval has a fixed deadline") {
            let now = Date()
            let options = Operations(restart: .everyHours(8), update: .whenAvailableIfEmpty, backup: BackupSchedule(frequencyHours: 24))
            let first = SchedulePlanner.decide(now: now, operations: options, memory: ScheduleMemory(lastBackupAt: now), playerCount: 0)
            let due = SchedulePlanner.decide(now: now.addingTimeInterval(6 * 3600), operations: options, memory: first.memory, playerCount: 0)
            try expect(due.fire == .update && due.memory.lastRestartAt == now, "first update due after 6 hours")
        }

        check("daily restart warns then fires") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            func at(_ hour: Int, _ minute: Int) -> Date {
                calendar.date(
                    from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 9, day: 10, hour: hour, minute: minute, second: 0)
                )!
            }
            let operations = Operations(
                restart: .daily(hour: 4, minute: 0),
                update: .manual,
                backup: BackupSchedule(frequencyHours: 24, keepUniqueCount: 4),
                warningMinutes: [15, 5, 1],
                skipWarningsIfEmpty: false
            )
            let memory = ScheduleMemory(lastBackupAt: at(0, 0))
            let warning = SchedulePlanner.decide(
                now: at(3, 46),
                operations: operations,
                memory: memory,
                playerCount: 2,
                calendar: calendar
            )
            try expect(warning.fire == nil, "no fire yet")
            try expect(warning.warnings.contains { $0.action == .restart && $0.minutes == 15 }, "15 minute warning")
            try expect(warning.memory.pending?.action == .restart, "pending restart")

            let fire = SchedulePlanner.decide(
                now: at(4, 0),
                operations: operations,
                memory: warning.memory,
                playerCount: 2,
                calendar: calendar
            )
            try expect(fire.fire == .restart, "fires at 4:00")
        }

        check("does not restart at 10am") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let now = calendar.date(
                from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 9, day: 10, hour: 10, minute: 0)
            )!
            let operations = Operations(
                restart: .daily(hour: 4, minute: 0),
                update: .manual,
                backup: BackupSchedule(frequencyHours: 24, keepUniqueCount: 4),
                skipWarningsIfEmpty: true
            )
            let memory = ScheduleMemory(lastBackupAt: now)
            let decision = SchedulePlanner.decide(
                now: now,
                operations: operations,
                memory: memory,
                playerCount: 0,
                calendar: calendar
            )
            try expect(decision.fire == nil, "no fire")
            try expect(decision.memory.pending == nil, "no pending")
        }

        check("backup with players copies live and does not warn") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let now = calendar.date(
                from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 9, day: 16, hour: 6, minute: 30)
            )!
            let operations = Operations(
                restart: .off,
                update: .manual,
                backup: BackupSchedule(frequencyHours: 8, keepUniqueCount: 4),
                warningMinutes: [15, 5, 1],
                skipWarningsIfEmpty: false
            )
            let due = SchedulePlanner.decide(
                now: now,
                operations: operations,
                memory: ScheduleMemory(lastBackupAt: now.addingTimeInterval(-9 * 3600)),
                playerCount: 2,
                calendar: calendar
            )
            try expect(due.fire == .backup, "fires while people are online")
            try expect(due.warnings.isEmpty, "no logout countdown")
            try expect(due.memory.pending == nil, "no pending")

            let soon = SchedulePlanner.decide(
                now: now,
                operations: operations,
                memory: ScheduleMemory(lastBackupAt: now.addingTimeInterval(-8 * 3600 + 10 * 60)),
                playerCount: 2,
                calendar: calendar
            )
            try expect(soon.fire == nil, "not due yet")
            try expect(soon.warnings.isEmpty, "no early backup warning")
            try expect(soon.memory.pending == nil, "does not enter drain window")

            let leftover = SchedulePlanner.decide(
                now: now,
                operations: operations,
                memory: ScheduleMemory(
                    lastBackupAt: now.addingTimeInterval(-9 * 3600),
                    pending: PendingJob(action: .backup, deadline: now.addingTimeInterval(600))
                ),
                playerCount: 2,
                calendar: calendar
            )
            try expect(leftover.fire == .backup, "clears old backup countdown")
            try expect(leftover.warnings.isEmpty, "no leftover warning")
        }

        check("chunk world backup restores the folder") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-chunk-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let worlds = root.appendingPathComponent("worlds_local")
            let backups = root.appendingPathComponent("backups")
            let world = worlds.appendingPathComponent("exampleworld")
            try FileManager.default.createDirectory(at: world, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
            try Data("chunk-a".utf8).write(to: world.appendingPathComponent("00_00__0_8.chunk"))
            try Data("fwl2".utf8).write(to: world.appendingPathComponent("_main.117.fwl2"))
            try Data("db2".utf8).write(to: world.appendingPathComponent("_main.117.db2"))

            let first = try BackupService.snapshot(worldName: "exampleworld", worldsLocal: worlds, backupsRoot: backups, keepUnique: 4)
            try expect(first != nil, "snapshot")
            try expect(first?.manifest.databaseByteCount ?? 0 > 0, "bytes")
            try Data("chunk-b".utf8).write(to: world.appendingPathComponent("00_00__0_8.chunk"))
            try BackupService.restore(worldName: "exampleworld", from: first!.folder, worldsLocal: worlds, backupsRoot: backups)
            let restored = try String(contentsOf: world.appendingPathComponent("00_00__0_8.chunk"), encoding: .utf8)
            try expect(restored == "chunk-a", "restored \(restored)")
        }

        check("backup due fires when empty") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let now = calendar.date(
                from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 9, day: 10, hour: 12, minute: 0)
            )!
            let operations = Operations(
                restart: .off,
                update: .manual,
                backup: BackupSchedule(frequencyHours: 6, keepUniqueCount: 4),
                skipWarningsIfEmpty: true
            )
            let stale = now.addingTimeInterval(-7 * 3600)
            var decision = SchedulePlanner.decide(
                now: now,
                operations: operations,
                memory: ScheduleMemory(lastBackupAt: stale),
                playerCount: 0,
                calendar: calendar
            )
            try expect(decision.fire == .backup, "backup")
            var memory = decision.memory
            SchedulePlanner.markFired(.backup, in: &memory, at: now)
            decision = SchedulePlanner.decide(
                now: now,
                operations: operations,
                memory: memory,
                playerCount: 0,
                calendar: calendar
            )
            try expect(decision.fire == nil, "already backed up")
        }

        check("skip warnings still waits for the deadline") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let now = calendar.date(
                from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 9, day: 10, hour: 3, minute: 50)
            )!
            let operations = Operations(
                restart: .daily(hour: 4, minute: 0),
                update: .manual,
                backup: BackupSchedule(frequencyHours: 24, keepUniqueCount: 4),
                skipWarningsIfEmpty: true
            )
            let decision = SchedulePlanner.decide(
                now: now,
                operations: operations,
                memory: ScheduleMemory(lastBackupAt: now),
                playerCount: 0,
                calendar: calendar
            )
            try expect(decision.fire == nil, "not yet 4:00")
            try expect(decision.warnings.isEmpty, "no warnings")
            try expect(decision.memory.pending?.action == .restart, "pending")
        }

        check("agent mailbox round-trips commands") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-mailbox-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let paths = ManagerPaths(
                root: root,
                steamCMD: root.appendingPathComponent("steamcmd.sh"),
                installDirectory: root.appendingPathComponent("install")
            )
            try paths.ensureDirectories()
            try AgentMailbox.enqueue(.start, in: paths)
            try AgentMailbox.enqueue(.backup(tag: "pre-update"), in: paths)
            let drained = try AgentMailbox.drain(in: paths)
            try expect(drained == [.start, .backup(tag: "pre-update")], "\(drained)")
            try expect(try AgentMailbox.drain(in: paths).isEmpty, "second drain")
        }

        check("invalid mailbox commands do not lose or block valid requests") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-mailbox-invalid-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let paths = ManagerPaths(root: root, steamCMD: root, installDirectory: root)
            try paths.ensureDirectories()
            try JSONFiles.encoder.encode(AgentCommand.start).write(to: paths.commands.appendingPathComponent("01.json"))
            let invalid = paths.commands.appendingPathComponent("02.json")
            try Data("invalid JSON".utf8).write(to: invalid)
            // Simulate an unreadable command path between two valid requests.
            try FileManager.default.createDirectory(at: paths.commands.appendingPathComponent("03.json"), withIntermediateDirectories: true)
            try JSONFiles.encoder.encode(AgentCommand.stop).write(to: paths.commands.appendingPathComponent("04.json"))
            try expect(try AgentMailbox.drain(in: paths) == [.start, .stop], "valid requests survive failures within a batch")
            try expect(FileManager.default.fileExists(atPath: invalid.appendingPathExtension("rejected").path), "invalid payload retained")
            try expect(try AgentMailbox.drain(in: paths).isEmpty, "consumed commands are not repeated")
            try AgentMailbox.enqueue(.backup(tag: nil), in: paths)
            try expect(try AgentMailbox.drain(in: paths) == [.backup(tag: nil)], "later requests still work")
        }

        check("launch agent plist stays alive") {
            let xml = LaunchAgentPlist.xml(
                agentBinary: URL(fileURLWithPath: "/tmp/foo & bar/ValheimServerAgent"),
                logsDirectory: URL(fileURLWithPath: "/tmp/logs")
            )
            try expect(xml.contains(LaunchAgentPlist.label), "label")
            try expect(xml.contains("<key>KeepAlive</key>"), "keepalive")
            try expect(xml.contains("/tmp/foo &amp; bar/ValheimServerAgent"), "escaped path")
        }

        check("omits fwl modifier blob from -preset") {
            var config = try LaunchArguments.parseStartScript(
                Fixture.command
            )
            config.world.preset = "combat_default:deathpenalty_casual:portals_casual"
            config.world.keys = [GlobalKey(name: "teleportall")]
            let argv = LaunchArguments.argv(from: config)
            try expect(!argv.contains("-preset"), "preset \(argv)")
            try expect(argv.contains("-setkey"), "keys kept")
            if let reset = argv.firstIndex(of: "-resetmodifiers"), let set = argv.firstIndex(of: "-setkey") {
                try expect(reset < set, "reset saved modifiers before setkey")
            } else {
                throw TestFailure("missing resetmodifiers or setkey \(argv)")
            }
        }

        check("setkey value rides in one token") {
            var config = ServerConfig(identity: Identity(name: "ExampleServer", worldName: "exampleworld", password: "fixture-pass-2026"))
            config.world.keys = [
                GlobalKey(name: "staminarate", value: "0"),
                GlobalKey(name: "staminaregenrate", value: "500"),
                GlobalKey(name: "teleportall"),
            ]
            let argv = LaunchArguments.argv(from: config, includeHeadlessFlags: false)
            try expect(argv.contains("staminarate 0"), "\(argv)")
            try expect(argv.contains("staminaregenrate 500"), "\(argv)")
            try expect(argv.contains("teleportall"), "\(argv)")
            for (index, token) in argv.enumerated() where token == "-setkey" {
                let next = argv[index + 1]
                try expect(next != "staminarate" && next != "staminaregenrate", "bare key without value \(argv)")
                try expect(argv.indices.contains(index + 2) == false || argv[index + 2].hasPrefix("-"), "value leaked into its own argument \(argv)")
            }

            let line = #"valheim_server -name "ExampleServer" -port 2456 -world "exampleworld" -password "fixture-pass-2026" -setkey "staminarate 0" -setkey teleportall"#
            let parsed = try LaunchArguments.parseCommandLine(line)
            try expect(parsed.world.keys.contains(GlobalKey(name: "staminarate", value: "0")), "\(parsed.world.keys)")
            try expect(parsed.world.keys.contains(GlobalKey(name: "teleportall")), "\(parsed.world.keys)")
        }

        check("world rates accept finite percentages without invented limits") {
            var config = ServerConfig(identity: Identity(name: "Test server", worldName: "Test", password: "fixture-only"))
            config.world.keys = [GlobalKey(name: "staminarate", value: "0"), GlobalKey(name: "staminaregenrate", value: "500")]
            let valid = try config.validated()
            try expect(valid.world.keys.first?.value == "0", "zero preserved")
            for value in ["0", "25.5", ".5", "-1", "301", "600", "10000", "1e3"] {
                config.world.keys = [GlobalKey(name: "staminarate", value: value)]
                _ = try config.validated()
                try expect(LaunchArguments.argv(from: config).contains("staminarate \(value)"), "preserved numeric value \(value)")
            }
            for value: String? in [nil, "", "abc", "NaN", "Infinity", "1e99"] {
                config.world.keys = [GlobalKey(name: "staminarate", value: value)]
                do {
                    _ = try config.validated()
                    throw TestFailure("accepted invalid rate \(String(describing: value))")
                } catch WorldTuningError.invalidRate {}
            }
            let parsed = try LaunchArguments.parseCommandLine("valheim_server -name Test -world World -password fixture-only -setkey staminarate -25.5")
            try expect(parsed.world.keys == [GlobalKey(name: "staminarate", value: "-25.5")], "legacy unquoted numeric value")
            for name in ["eitrrate", "durabilityrate", "foodrate", "adrenalinerate", "carryweightrate"] {
                try expect(WorldKeyCatalog.rates.contains(name), "missing supported scalar \(name)")
            }
            try expect(WorldKeyCatalog.definition(for: "damagetaken") == nil, "player-only key is not a world control")
        }

        check("world metadata preserves decimal, signed, and exponent rates") {
            let metadata = WorldMetadataReader.parse(Data("staminarate -25.5.movestaminarate .5.staminaregenrate 6e2".utf8))
            try expect(metadata.keys.contains(GlobalKey(name: "staminarate", value: "-25.5")), "signed decimal")
            try expect(metadata.keys.contains(GlobalKey(name: "movestaminarate", value: ".5")), "leading decimal")
            try expect(metadata.keys.contains(GlobalKey(name: "staminaregenrate", value: "6e2")), "exponent")
        }

        check("all verified gameplay keys have built-in definitions") {
            let addedFlags = ["deathkeepinventory", "nopseudodrops", "nobuildingfall", "noheavysnow", "allheavysnow", "worldlevellockedtools"]
            for name in addedFlags {
                try expect(WorldKeyCatalog.definition(for: name)?.kind == .toggle, "missing toggle \(name)")
            }
            try expect(WorldKeyCatalog.definition(for: "worldlevel")?.kind == .integer(minimum: 0, maximum: 10, defaultValue: 0), "world-level bounds")
            try expect(WorldKeyCatalog.all.count == 40, "all gameplay keys before Preset are represented")
            try expect(WorldKeyCatalog.rates.count == 16, "only percentage controls are rates")
            try expect(WorldKeyCatalog.numericKeys.contains("worldlevel"), "integer metadata included")
            try expect(WorldKeyCatalog.definition(for: "defeated_eikthyr") == nil, "boss progression remains separate")
        }

        check("world level uses its actual integer bounds and one launch token") {
            var config = ServerConfig(identity: Identity(name: "Test server", worldName: "Test", password: "fixture-only"))
            for value in ["0", "3", "10"] {
                config.world.keys = [GlobalKey(name: "WorldLevel", value: value)]
                let valid = try config.validated()
                try expect(LaunchArguments.argv(from: valid).contains("worldlevel \(value)"), "integer launch value \(value)")
            }
            for value: String? in [nil, "", "-1", "11", "1.5", "NaN", "abc"] {
                config.world.keys = [GlobalKey(name: "worldlevel", value: value)]
                do {
                    _ = try config.validated()
                    throw TestFailure("accepted invalid world level \(String(describing: value))")
                } catch WorldTuningError.invalidInteger {}
            }
        }

        check("snow rule choices clear conflicting keys and preserve unrelated settings") {
            var tuning = WorldTuning(keys: [GlobalKey(name: "AllHeavySnow"), GlobalKey(name: "NoHeavySnow"), GlobalKey(name: "staminarate", value: "0")])
            try expect(tuning.snowRule == .disabled, "imported conflict follows game precedence")
            for rule in SnowRule.allCases {
                tuning.setSnowRule(rule)
                try expect(tuning.snowRule == rule, "snow selection \(rule)")
                try expect(tuning.keys.contains(GlobalKey(name: "staminarate", value: "0")), "other keys preserved")
                let snowKeys = tuning.keys.filter { SnowRule.keyNames.contains($0.name.lowercased()) }
                try expect(snowKeys.count == (rule == .normal ? 0 : 1), "at most one snow override")
                let first = tuning.keys
                tuning.setSnowRule(rule)
                try expect(tuning.keys == first, "reselecting is stable")
            }
        }

        check("imports the new flags and distinguishes world level from tool restrictions") {
            let metadata = WorldMetadataReader.parse(Data("deathkeepinventory.nopseudodrops.nobuildingfall.noheavysnow.allheavysnow.worldlevellockedtools.worldlevel 4".utf8))
            for name in ["deathkeepinventory", "nopseudodrops", "nobuildingfall", "noheavysnow", "allheavysnow", "worldlevellockedtools"] {
                try expect(metadata.keys.contains(GlobalKey(name: name)), "imported \(name)")
            }
            try expect(metadata.keys.contains(GlobalKey(name: "worldlevel", value: "4")), "imported integer")
            let lockedOnly = WorldMetadataReader.parse(Data("worldlevellockedtools".utf8))
            try expect(!lockedOnly.keys.contains(where: { $0.name == "worldlevel" }), "tool toggle does not create an integer value")
        }

        check("world keys reject ambiguous names and duplicate entries") {
            var config = ServerConfig(identity: Identity(name: "Test server", worldName: "Test", password: "fixture-only"))
            for name in ["", "foo bar", "-setkey", "foo\nbar"] {
                config.world.keys = [GlobalKey(name: name)]
                do {
                    _ = try config.validated()
                    throw TestFailure("accepted invalid name")
                } catch WorldTuningError.invalidKeyName {}
            }
            config.world.keys = [GlobalKey(name: "teleportall"), GlobalKey(name: "TeleportAll")]
            do {
                _ = try config.validated()
                throw TestFailure("accepted duplicate key")
            } catch WorldTuningError.duplicateKey {}
            config.world.keys = [GlobalKey(name: "custom_key", value: "custom value")]
            _ = try config.validated()
        }

        check("reset precedes presets, modifiers, and explicit keys") {
            var config = ServerConfig(identity: Identity(name: "Test server", worldName: "Test", password: "fixture-only"))
            config.world = WorldTuning(preset: " HARD ", modifiers: [WorldModifier(name: "combat", value: "easy")], keys: [GlobalKey(name: "StaminaRate", value: "0")])
            let argv = LaunchArguments.argv(from: config)
            guard let reset = argv.firstIndex(of: "-resetmodifiers"),
                  let preset = argv.firstIndex(of: "-preset"),
                  let modifier = argv.firstIndex(of: "-modifier"),
                  let key = argv.firstIndex(of: "-setkey") else {
                throw TestFailure("missing tuning arguments")
            }
            try expect(reset < preset && preset < modifier && modifier < key, "tuning overrides must follow reset and preset")
            try expect(argv[preset + 1] == "hard", "preset normalized")
            try expect(argv[key + 1] == "staminarate 0", "known key normalized and value stays in one token")
        }

        check("background status stays with a running server") {
            try expect(
                BackgroundPresence.statusLabel(runState: .running, agentLoaded: true) == "Running in background",
                "agent"
            )
            try expect(
                BackgroundPresence.statusLabel(runState: .running, agentLoaded: false) == "Running",
                "local"
            )
            try expect(
                BackgroundPresence.statusLabel(runState: .stopped, agentLoaded: true) == "Stopped",
                "stopped"
            )
            try expect(BackgroundPresence.staysResident(runState: .running), "stay")
            try expect(!BackgroundPresence.staysResident(runState: .stopped), "quit")
        }

        check("memory footprint matches one process and does not double-count it") {
            let pid = Int32(ProcessInfo.processInfo.processIdentifier)
            let footprint = ProcessSampler.physicalFootprintMegabytes(pid: pid)
            try expect(footprint != nil && footprint! > 1 && footprint! < 100_000, "\(String(describing: footprint))")
            let combined = ProcessSampler.commandCenterMegabytes(serverPID: pid)
            try expect(combined != nil, "combined")
            let companions = ProcessSampler.processIDs(named: ProcessSampler.companionExecutableNames)
                .filter { $0 != pid }
                .compactMap(ProcessSampler.physicalFootprintMegabytes(pid:))
                .reduce(0, +)
            let expected = footprint! + companions
            try expect(abs(combined! - expected) < 1, "combined \(combined!) expected \(expected)")
        }

        check("links steamclient next to the dedicated server") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-steam-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let steam = root.appendingPathComponent("Steam")
            let working = root.appendingPathComponent("server")
            try FileManager.default.createDirectory(at: steam, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: working, withIntermediateDirectories: true)
            try Data("steam".utf8).write(to: steam.appendingPathComponent("steamclient.dylib"))
            try SteamRuntime.linkLibraries(from: steam, into: working)
            let link = working.appendingPathComponent("steamclient.dylib")
            try expect(FileManager.default.fileExists(atPath: link.path), "link")
            let env = SteamRuntime.environment(steamRoot: steam, existing: [:])
            try expect(env["SteamAppId"] == "892970", "appid")
            try expect(env["DYLD_FALLBACK_LIBRARY_PATH"] == steam.path, "fallback")
        }

        check("finds bundled agent next to the manager") {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vsm-app-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let manager = folder.appendingPathComponent("ValheimServerManager")
            let agent = folder.appendingPathComponent("ValheimServerAgent")
            try Data().write(to: manager)
            try Data().write(to: agent)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: agent.path)
            let found = LaunchAgentInstaller.sourceBinary(fromExecutable: manager.path)
            try expect(found == agent, "\(String(describing: found))")
        }

        if failed > 0 {
            print("\(failed) failed")
            exit(1)
        }
        print("all tests passed")
    }
}

final class FailingAgentMove: FileManager, @unchecked Sendable {
    override func moveItem(at srcURL: URL, to dstURL: URL) throws {
        if srcURL.deletingLastPathComponent().lastPathComponent.hasPrefix(".agent-stage-"), srcURL.lastPathComponent == "ValheimCPUThrottle" {
            throw CocoaError(.fileWriteUnknown)
        }
        try super.moveItem(at: srcURL, to: dstURL)
    }
}

final class FailingWorldMove: FileManager, @unchecked Sendable {
    override func moveItem(at srcURL: URL, to dstURL: URL) throws {
        if srcURL.deletingLastPathComponent().lastPathComponent.hasPrefix(".uvsm-stage-"), srcURL.pathExtension == "fwl" {
            throw CocoaError(.fileWriteUnknown)
        }
        try super.moveItem(at: srcURL, to: dstURL)
    }
}

struct TestFailure: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

func expect(_ condition: Bool, _ message: String) throws {
    if !condition { throw TestFailure(message) }
}

// Parser inputs invented here. No game scripts or save files are resources.
enum Fixture {
    static let command = """
    REM This comment must be ignored by the parser.
    valheim_server -name "ExampleServer" -port 2456 -world "exampleworld" -password "fixture-pass-2026" -public 0 -saveinterval 900 -backups 10 -crossplay
    """
    static let metadata = Data(repeating: 0, count: 8) + Data([12])
        + Data("exampleworld\0teleportall\0noworkbench\0resourcerate 200\0".utf8)
}

func makeWorldFolder(name: String, includeNew: Bool) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("world-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("db".utf8).write(to: folder.appendingPathComponent("\(name).db"))
    try Data("fwl".utf8).write(to: folder.appendingPathComponent("\(name).fwl"))
    if includeNew {
        try Data("partial".utf8).write(to: folder.appendingPathComponent("\(name).db.new"))
    }
    return folder
}

func makeLegacyServer() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-\(UUID().uuidString)")
    let worlds = folder.appendingPathComponent("worlds_local")
    try FileManager.default.createDirectory(at: worlds, withIntermediateDirectories: true)
    try Data("db".utf8).write(to: worlds.appendingPathComponent("exampleworld.db"))
    try Fixture.metadata.write(to: worlds.appendingPathComponent("exampleworld.fwl"))
    try Data(Fixture.command.utf8).write(to: folder.appendingPathComponent("start_headless_server.bat"))
    return folder
}


struct FakeServerInstallRunner: ServerInstallRunning {
    var fail = false
    var createBinary = true

    func run(steamCMD: URL, directory: URL, output: @escaping @Sendable (String) -> Void) throws {
        // No process is launched. Only disposable fixture files are created.
        output("Simulated SteamCMD installation")
        try Data("fixture partial".utf8).write(to: directory.appendingPathComponent("partial-download"))
        if fail { throw InstallationError.commandFailed(1) }
        if createBinary {
            let binary = directory.appendingPathComponent("valheim_server/Valheim")
            try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture server; never execute".utf8).write(to: binary)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        }
    }
}

final class FixtureInstallOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []
    func append(_ line: String) {
        lock.lock()
        storage.append(line)
        lock.unlock()
    }
    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

func readyIdlePolicy() -> IdleCPUThrottlePolicy {
    var policy = IdleCPUThrottlePolicy()
    policy.observe("Opened Steam server", now: 0)
    policy.observe("ZDOMan.LoadChunks done [2ms]", now: 0)
    return policy
}
