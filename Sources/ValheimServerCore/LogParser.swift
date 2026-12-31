import Foundation

public struct LogEvent: Equatable, Sendable {
    public var isConnected: Bool
    public var joinCode: String?
    public var publicAddress: String?
    public var playerCount: Int?
    public var worldSaved: Bool
    public var characterName: String?
    public var characterID: String? = nil
    public var departedCharacterID: String? = nil
    public var playerDisconnected: Bool
    public var sessionEnded: Bool
    public var line: String

    public init(
        isConnected: Bool = false,
        joinCode: String? = nil,
        publicAddress: String? = nil,
        playerCount: Int? = nil,
        worldSaved: Bool = false,
        characterName: String? = nil,
        playerDisconnected: Bool = false,
        sessionEnded: Bool = false,
        line: String
    ) {
        self.isConnected = isConnected
        self.joinCode = joinCode
        self.publicAddress = publicAddress
        self.playerCount = playerCount
        self.worldSaved = worldSaved
        self.characterName = characterName
        self.playerDisconnected = playerDisconnected
        self.sessionEnded = sessionEnded
        self.line = line
    }
}

public enum LogParser {
    public static func parse(_ line: String) -> LogEvent {
        var event = LogEvent(line: line)
        if line.contains("Game server connected") {
            event.isConnected = true
        }
        if line.localizedCaseInsensitiveContains("world saved") {
            event.worldSaved = true
        }
        if let code = firstMatch(in: line, pattern: #"join code (\d+)"#) {
            event.joinCode = code
        }
        if let address = firstMatch(in: line, pattern: #"and IP ([0-9.]+:[0-9]+)"#) {
            event.publicAddress = address
        } else if let address = firstMatch(in: line, pattern: #"with IP ([0-9.]+:[0-9]+)"#) {
            event.publicAddress = address
        }
        if let count = firstMatch(in: line, pattern: #"active with (\d+) player"#), let players = Int(count) {
            event.playerCount = players
        }
        if let count = firstMatch(in: line, pattern: #"now (\d+) player"#), let players = Int(count) {
            event.playerCount = players
        }
        if let name = firstMatch(in: line, pattern: #"Got character ZDOID from (.+?) :"#) {
            event.characterName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        event.characterID = firstMatch(in: line, pattern: #"Got character ZDOID from .+? : (\d+:\d+)"#)
        event.departedCharacterID = firstMatch(in: line, pattern: #"Destroying abandoned non persistent zdo (\d+:\d+) owner"#)
        if line.localizedCaseInsensitiveContains("peer disconnected")
            || line.localizedCaseInsensitiveContains("player connection lost") {
            event.playerDisconnected = true
        }
        if line.contains("Steam manager on destroy")
            || line.contains("Unregister PlayFab server") {
            event.sessionEnded = true
        }
        return event
    }

    public static func apply(_ line: String, to snapshot: inout ConnectSnapshot) {
        let event = parse(line)
        if event.sessionEnded {
            snapshot.isConnected = false
            snapshot.joinCode = nil
            snapshot.publicAddress = nil
            snapshot.playerCount = 0
            snapshot.players = []
            return
        }
        if event.isConnected { snapshot.isConnected = true }
        if let joinCode = event.joinCode { snapshot.joinCode = joinCode }
        if let publicAddress = event.publicAddress { snapshot.publicAddress = publicAddress }
        // PlayFab retains sockets while recovering. Its count can include peers
        // that are reconnecting; this message is not a character departure.
        if let playerCount = event.playerCount, !event.playerDisconnected {
            snapshot.playerCount = playerCount
            if playerCount == 0 {
                snapshot.players = []
            }
        }
        if let name = event.characterName, !name.isEmpty {
            if let index = snapshot.players.firstIndex(where: { $0.name == name }) {
                if let previousID = snapshot.players[index].characterID,
                   let newID = event.characterID, previousID != newID {
                    snapshot.characterJoinSequence += 1
                }
                snapshot.players[index].lastSeen = Date()
                snapshot.players[index].characterID = event.characterID
            } else {
                snapshot.players.append(ConnectedPlayer(name: name, lastSeen: Date(), characterID: event.characterID))
                snapshot.characterJoinSequence += 1
            }
        }
        snapshot.playerCount = max(snapshot.playerCount, snapshot.players.count)
        // Match the exact character object, not its owner: cleanup also logs
        // other objects owned by that player and can arrive after a rejoin.
        if let departed = event.departedCharacterID {
            let before = snapshot.players.count
            snapshot.players.removeAll { $0.characterID == departed }
            snapshot.playerCount = max(snapshot.players.count, snapshot.playerCount - (before - snapshot.players.count))
        }
        if event.worldSaved { snapshot.lastWorldSaved = Date() }
    }

    private static func firstMatch(in line: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: range), match.numberOfRanges >= 2,
              let swiftRange = Range(match.range(at: 1), in: line)
        else { return nil }
        return String(line[swiftRange])
    }
}

public struct ConnectedPlayer: Equatable, Sendable, Codable, Identifiable, Hashable {
    public var name: String
    public var lastSeen: Date?
    public var characterID: String?

    public var id: String { name }

    public init(name: String, lastSeen: Date? = nil, characterID: String? = nil) {
        self.name = name
        self.lastSeen = lastSeen
        self.characterID = characterID
    }
}

public struct ConnectSnapshot: Equatable, Sendable, Codable {
    public var isConnected: Bool
    public var joinCode: String?
    public var publicAddress: String?
    public var localAddresses: [String]
    public var playerCount: Int
    public var players: [ConnectedPlayer]
    public var characterJoinSequence: Int = 0
    public var lastWorldSaved: Date?

    public init(
        isConnected: Bool = false,
        joinCode: String? = nil,
        publicAddress: String? = nil,
        localAddresses: [String] = [],
        playerCount: Int = 0,
        players: [ConnectedPlayer] = [],
        lastWorldSaved: Date? = nil
    ) {
        self.isConnected = isConnected
        self.joinCode = joinCode
        self.publicAddress = publicAddress
        self.localAddresses = localAddresses
        self.playerCount = playerCount
        self.players = players
        self.lastWorldSaved = lastWorldSaved
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isConnected = try container.decodeIfPresent(Bool.self, forKey: .isConnected) ?? false
        joinCode = try container.decodeIfPresent(String.self, forKey: .joinCode)
        publicAddress = try container.decodeIfPresent(String.self, forKey: .publicAddress)
        localAddresses = try container.decodeIfPresent([String].self, forKey: .localAddresses) ?? []
        playerCount = try container.decodeIfPresent(Int.self, forKey: .playerCount) ?? 0
        characterJoinSequence = try container.decodeIfPresent(Int.self, forKey: .characterJoinSequence) ?? 0
        players = try container.decodeIfPresent([ConnectedPlayer].self, forKey: .players) ?? []
        lastWorldSaved = try container.decodeIfPresent(Date.self, forKey: .lastWorldSaved)
    }
}

/// Polling compares an event counter rather than names, so a leave and rejoin
/// between two snapshots still produces a sound. The first snapshot is silent.
public struct PlayerJoinSoundTracker: Sendable {
    private var session: String?
    private var sequence = 0

    public init() {}

    public mutating func observe(session: String, sequence: Int) -> Bool {
        defer {
            self.session = session
            self.sequence = sequence
        }
        return self.session == session && sequence > self.sequence
    }
}
