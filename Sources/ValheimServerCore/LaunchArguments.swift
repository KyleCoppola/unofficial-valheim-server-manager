import Foundation

public enum LaunchArguments {
    public static func parseStartScript(_ script: String) throws -> ServerConfig {
        guard let line = CommandLineTokens.firstServerCommandLine(in: script) else {
            throw ServerConfigError.startScriptMissingCommand
        }
        return try parseCommandLine(line)
    }

    public static func parseCommandLine(_ line: String) throws -> ServerConfig {
        let tokens = CommandLineTokens.split(line)
        var identity = Identity(name: "", worldName: "", password: "")
        var network = Network()
        var persistence = Persistence()
        var world = WorldTuning()
        var index = 0

        while index < tokens.count {
            let token = tokens[index]
            if !token.hasPrefix("-") {
                index += 1
                continue
            }

            switch token {
            case "-name":
                identity.name = try nextValue(after: token, tokens: tokens, index: &index)
            case "-world":
                identity.worldName = try nextValue(after: token, tokens: tokens, index: &index)
            case "-password":
                identity.password = try nextValue(after: token, tokens: tokens, index: &index)
            case "-port":
                let raw = try nextValue(after: token, tokens: tokens, index: &index)
                guard let port = Int(raw) else { throw ServerConfigError.invalidPort }
                network.port = port
            case "-public":
                let raw = try nextValue(after: token, tokens: tokens, index: &index)
                network.isPublic = raw != "0"
            case "-crossplay":
                network.crossplay = true
                index += 1
            case "-instanceid":
                network.instanceId = try nextValue(after: token, tokens: tokens, index: &index)
            case "-savedir":
                network.saveDirectory = try nextValue(after: token, tokens: tokens, index: &index)
            case "-saveinterval":
                persistence.saveIntervalSeconds = try nextInt(after: token, tokens: tokens, index: &index)
            case "-backups":
                persistence.rollingBackupCount = try nextInt(after: token, tokens: tokens, index: &index)
            case "-backupshort":
                persistence.backupShortSeconds = try nextInt(after: token, tokens: tokens, index: &index)
            case "-backuplong":
                persistence.backupLongSeconds = try nextInt(after: token, tokens: tokens, index: &index)
            case "-preset":
                world.preset = try nextValue(after: token, tokens: tokens, index: &index)
            case "-modifier":
                let name = try nextValue(after: token, tokens: tokens, index: &index)
                let value = peekValue(tokens: tokens, after: index) ?? ""
                if !value.isEmpty, !value.hasPrefix("-") {
                    world.modifiers.append(WorldModifier(name: name, value: value))
                    index += 1
                } else {
                    world.modifiers.append(WorldModifier(name: name, value: "1"))
                }
            case "-resetmodifiers":
                index += 1
            case "-setkey":
                let raw = try nextValue(after: token, tokens: tokens, index: &index)
                let parts = raw.split(separator: " ", maxSplits: 1).map(String.init)
                if parts.count == 2 {
                    world.keys.append(GlobalKey(name: parts[0], value: parts[1]))
                } else if let value = peekValue(tokens: tokens, after: index),
                          Float(value)?.isFinite == true {
                    world.keys.append(GlobalKey(name: raw, value: value))
                    index += 1
                } else {
                    world.keys.append(GlobalKey(name: raw, value: nil))
                }
            case "-nographics", "-batchmode":
                index += 1
            case "-logFile":
                _ = try nextValue(after: token, tokens: tokens, index: &index)
            default:
                throw ServerConfigError.unexpectedArgument(token)
            }
        }

        return try ServerConfig(
            identity: identity,
            network: network,
            persistence: persistence,
            world: world
        ).validated()
    }

    // Release optimization was dropping this argument array, so the world-file reset never shipped.
    @_optimize(none)
    public static func argv(from config: ServerConfig, includeHeadlessFlags: Bool = true) -> [String] {
        var arguments: [String] = []
        if includeHeadlessFlags {
            arguments.append(contentsOf: ["-nographics", "-batchmode"])
        }

        arguments.append(contentsOf: [
            "-name", config.identity.name,
            "-port", String(config.network.port),
            "-world", config.identity.worldName,
            "-password", config.identity.password,
            "-public", config.network.isPublic ? "1" : "0",
            "-saveinterval", String(config.persistence.saveIntervalSeconds),
            "-backups", String(config.persistence.rollingBackupCount),
            "-backupshort", String(config.persistence.backupShortSeconds),
            "-backuplong", String(config.persistence.backupLongSeconds),
        ])

        if let saveDirectory = config.network.saveDirectory, !saveDirectory.isEmpty {
            arguments.append(contentsOf: ["-savedir", saveDirectory])
        }
        if config.network.crossplay {
            arguments.append("-crossplay")
        }
        if let instanceId = config.network.instanceId, !instanceId.isEmpty {
            arguments.append(contentsOf: ["-instanceid", instanceId])
        }
        // Clear saved modifiers before applying the configured preset, overrides, and keys.
        arguments.append("-resetmodifiers")
        if let preset = config.world.preset, Self.isLaunchPreset(preset) {
            arguments.append(contentsOf: ["-preset", preset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()])
        }
        for modifier in config.world.modifiers {
            arguments.append(contentsOf: ["-modifier", modifier.name, modifier.value])
        }
        // Valheim reads exactly one token after -setkey. A value has to ride inside that token
        // ("staminarate 0"); a separate argv entry is ignored and the key is stored with no value.
        for key in config.world.keys {
            let name = WorldKeyCatalog.definition(for: key.name)?.name ?? key.name
            arguments.append("-setkey")
            if let value = key.value?.trimmingCharacters(in: .whitespaces), !value.isEmpty {
                arguments.append("\(name) \(value)")
            } else {
                arguments.append(name)
            }
        }

        return arguments
    }

    public static func isLaunchPreset(_ preset: String) -> Bool {
        let value = preset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty, !value.contains(":") else { return false }
        return [
            "normal", "casual", "easy", "hard", "hardcore", "immersive", "hammer",
        ].contains(value)
    }

    private static func nextValue(after flag: String, tokens: [String], index: inout Int) throws -> String {
        let valueIndex = index + 1
        guard valueIndex < tokens.count else { throw ServerConfigError.unexpectedArgument(flag) }
        let value = tokens[valueIndex]
        guard !value.hasPrefix("-") else { throw ServerConfigError.unexpectedArgument(flag) }
        index = valueIndex + 1
        return value
    }

    private static func nextInt(after flag: String, tokens: [String], index: inout Int) throws -> Int {
        let raw = try nextValue(after: flag, tokens: tokens, index: &index)
        guard let value = Int(raw) else { throw ServerConfigError.unexpectedArgument(flag) }
        return value
    }

    private static func peekValue(tokens: [String], after index: Int) -> String? {
        let valueIndex = index
        guard valueIndex < tokens.count else { return nil }
        return tokens[valueIndex]
    }
}
