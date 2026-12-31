import Foundation

public struct ServerConfig: Equatable, Sendable, Codable {
    public var identity: Identity
    public var network: Network
    public var persistence: Persistence
    public var world: WorldTuning
    public var operations: Operations

    public init(
        identity: Identity,
        network: Network = Network(),
        persistence: Persistence = Persistence(),
        world: WorldTuning = WorldTuning(),
        operations: Operations = Operations()
    ) {
        self.identity = identity
        self.network = network
        self.persistence = persistence
        self.world = world
        self.operations = operations
    }

    public func validated() throws -> ServerConfig {
        try identity.validate()
        try network.validate()
        try persistence.validate()
        try operations.validate()
        try world.validate()
        return self
    }
}

public struct Identity: Equatable, Sendable, Codable {
    public var name: String
    public var worldName: String
    public var password: String

    public init(name: String, worldName: String, password: String) {
        self.name = name
        self.worldName = worldName
        self.password = password
    }

    func validate() throws {
        if worldName.rangeOfCharacter(from: .controlCharacters) != nil { throw ServerConfigError.invalidWorldName }
        for value in [name, password] where value.rangeOfCharacter(from: .controlCharacters) != nil {
            throw ServerConfigError.invalidControlCharacter
        }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let worldName = worldName.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = password.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !name.isEmpty else { throw ServerConfigError.missingServerName }
        guard !worldName.isEmpty else { throw ServerConfigError.missingWorldName }
        guard ![".", ".."].contains(worldName), !worldName.contains("/"), !worldName.contains("\\"),
              worldName.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
            throw ServerConfigError.invalidWorldName
        }
        guard password.count >= 5 else { throw ServerConfigError.passwordTooShort }
        if name.lowercased().contains(password.lowercased()) {
            throw ServerConfigError.passwordContainedInName
        }
    }
}

public struct Network: Equatable, Sendable, Codable {
    public var port: Int
    public var isPublic: Bool
    public var crossplay: Bool
    public var instanceId: String?
    public var saveDirectory: String?

    public init(
        port: Int = 2456,
        isPublic: Bool = false,
        crossplay: Bool = true,
        instanceId: String? = nil,
        saveDirectory: String? = nil
    ) {
        self.port = port
        self.isPublic = isPublic
        self.crossplay = crossplay
        self.instanceId = instanceId
        self.saveDirectory = saveDirectory
    }

    func validate() throws {
        guard (1 ... 65534).contains(port) else { throw ServerConfigError.invalidPort }
    }

    public var queryPort: Int { port + 1 }
}

public struct Persistence: Equatable, Sendable, Codable {
    public var saveIntervalSeconds: Int
    public var rollingBackupCount: Int
    public var backupShortSeconds: Int
    public var backupLongSeconds: Int

    public init(
        saveIntervalSeconds: Int = 1800,
        rollingBackupCount: Int = 4,
        backupShortSeconds: Int = 7200,
        backupLongSeconds: Int = 43200
    ) {
        self.saveIntervalSeconds = saveIntervalSeconds
        self.rollingBackupCount = rollingBackupCount
        self.backupShortSeconds = backupShortSeconds
        self.backupLongSeconds = backupLongSeconds
    }

    func validate() throws {
        guard saveIntervalSeconds >= 60 else { throw ServerConfigError.invalidSaveInterval }
        guard rollingBackupCount >= 0 else { throw ServerConfigError.invalidBackupCount }
        guard backupShortSeconds >= 0, backupLongSeconds >= 0 else {
            throw ServerConfigError.invalidBackupCount
        }
    }
}

public struct WorldTuning: Equatable, Sendable, Codable {
    public var preset: String?
    public var modifiers: [WorldModifier]
    public var keys: [GlobalKey]

    public init(
        preset: String? = nil,
        modifiers: [WorldModifier] = [],
        keys: [GlobalKey] = []
    ) {
        self.preset = preset
        self.modifiers = modifiers
        self.keys = keys
    }

    public var snowRule: SnowRule {
        // Match the game's precedence for imported configurations with both keys.
        if keys.contains(where: { $0.name.lowercased() == "noheavysnow" }) { return .disabled }
        if keys.contains(where: { $0.name.lowercased() == "allheavysnow" }) { return .allPieces }
        return .normal
    }

    public mutating func setSnowRule(_ rule: SnowRule) {
        keys.removeAll { SnowRule.keyNames.contains($0.name.lowercased()) }
        switch rule {
        case .normal: break
        case .disabled: keys.append(GlobalKey(name: "noheavysnow"))
        case .allPieces: keys.append(GlobalKey(name: "allheavysnow"))
        }
    }

    func validate() throws {
        var seen = Set<String>()
        for key in keys {
            guard !key.name.isEmpty,
                  !key.name.hasPrefix("-"),
                  !key.name.contains(where: { $0.isWhitespace || $0.isNewline }),
                  key.name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
                throw WorldTuningError.invalidKeyName(key.name)
            }
            guard seen.insert(key.name.lowercased()).inserted else {
                throw WorldTuningError.duplicateKey(key.name)
            }
            if let value = key.value,
               value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
                throw WorldTuningError.invalidKeyValue(key.name)
            }
            if let definition = WorldKeyCatalog.definition(for: key.name) {
                switch definition.kind {
                case .toggle: break
                case .percent:
                    guard let raw = key.value?.trimmingCharacters(in: .whitespacesAndNewlines),
                          let value = Float(raw), value.isFinite else {
                        throw WorldTuningError.invalidRate(title: definition.title)
                    }
                case .integer(let minimum, let maximum, _):
                    guard let raw = key.value?.trimmingCharacters(in: .whitespacesAndNewlines),
                          let value = Int(raw), (minimum...maximum).contains(value) else {
                        throw WorldTuningError.invalidInteger(title: definition.title, minimum: minimum, maximum: maximum)
                    }
                }
            }
        }
    }
}

public enum SnowRule: String, CaseIterable, Sendable {
    case normal
    case disabled
    case allPieces

    public static let keyNames = ["noheavysnow", "allheavysnow"]
}

public struct WorldModifier: Equatable, Sendable, Codable, Hashable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

public struct GlobalKey: Equatable, Sendable, Codable, Hashable {
    public var name: String
    public var value: String?

    public init(name: String, value: String? = nil) {
        self.name = name
        self.value = value
    }
}

public enum ServerConfigError: Error, Equatable, Sendable, LocalizedError {
    case invalidControlCharacter
    case missingServerName
    case missingWorldName
    case invalidWorldName
    case passwordTooShort
    case passwordContainedInName
    case invalidPort
    case invalidSaveInterval
    case invalidBackupCount
    case startScriptMissingCommand
    case unexpectedArgument(String)

    public var errorDescription: String? {
        switch self {
        case .invalidControlCharacter: "Remove control characters and line breaks from names and the join password."
        case .missingServerName: "Enter a server name."
        case .missingWorldName: "Enter a world name."
        case .invalidWorldName: "Choose a world name without path separators or control characters."
        case .passwordTooShort: "Enter a unique server join password with at least five characters."
        case .passwordContainedInName: "Choose a join password that does not appear in the server name."
        case .invalidPort: "Use a server port from 1 to 65534."
        case .invalidSaveInterval: "Allow at least 60 seconds between saves."
        case .invalidBackupCount: "Use zero or a positive value for rolling copies and backup intervals."
        case .startScriptMissingCommand, .unexpectedArgument: "Cannot read the server start script. Select the world folder directly."
        }
    }
}

public enum WorldTuningError: Error, Equatable, Sendable, LocalizedError {
    case invalidKeyName(String)
    case duplicateKey(String)
    case invalidKeyValue(String)
    case invalidRate(title: String)
    case invalidInteger(title: String, minimum: Int, maximum: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidKeyName(let name): "World key ‘\(name)’ needs a name without spaces, control characters, or a leading dash."
        case .duplicateKey(let name): "World key ‘\(name)’ appears more than once. Keep one value for each key."
        case .invalidKeyValue(let name): "The value for ‘\(name)’ cannot contain control characters or line breaks."
        case .invalidInteger(let title, let minimum, let maximum): "\(title) must be a whole number from \(minimum) to \(maximum). Your edits have been kept."
        case .invalidRate(let title): "\(title) must be a finite number, such as 0, 25.5, or 100. There is no documented per-key min/max. Your edits have been kept."
        }
    }
}
