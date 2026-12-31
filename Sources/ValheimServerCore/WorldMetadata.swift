import Foundation

public struct WorldMetadata: Equatable, Sendable {
    public let worldName: String?
    public let keys: [GlobalKey]
    public let presetHint: String?
}

public enum WorldMetadataReader {
    public static func read(from url: URL) throws -> WorldMetadata {
        let data = try Data(contentsOf: url)
        return parse(data)
    }

    public static func parse(_ data: Data) -> WorldMetadata {
        let printable = data.compactMap { byte -> Character? in
            (32 ... 126).contains(byte) ? Character(UnicodeScalar(byte)) : "."
        }
        let text = String(printable)

        let worldName = extractWorldName(from: data)
        let keys = extractKeys(from: text)
        let presetHint = extractPresetHint(from: text)
        return WorldMetadata(worldName: worldName, keys: keys, presetHint: presetHint)
    }

    private static func extractWorldName(from data: Data) -> String? {
        // Layout: two LE ints, then a 1-byte length and ASCII name (e.g. exampleworld).
        guard data.count >= 10 else { return nil }
        let length = Int(data[8])
        guard (3 ... 48).contains(length), data.count >= 9 + length else { return nil }
        let nameData = data[9 ..< (9 + length)]
        guard nameData.allSatisfy({ (32 ... 126).contains($0) }) else { return nil }
        return String(bytes: nameData, encoding: .ascii)
    }

    private static func extractPresetHint(from text: String) -> String? {
        guard let range = text.range(of: "preset ") else { return nil }
        let remainder = text[range.upperBound...]
        let end = remainder.firstIndex(where: { $0 == "." || $0 == "\0" }) ?? remainder.endIndex
        let value = remainder[..<end].trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : String(value)
    }

    private static func extractKeys(from text: String) -> [GlobalKey] {
        var keys: [GlobalKey] = []
        for flag in WorldKeyCatalog.flags.sorted(by: { $0.count > $1.count }) where containsBoundedKey(flag, in: text) {
            keys.append(GlobalKey(name: flag, value: nil))
        }
        for rate in WorldKeyCatalog.numericKeys.sorted(by: { $0.count > $1.count }) {
            if let value = numericValue(after: rate, in: text) {
                keys.append(GlobalKey(name: rate, value: value))
            }
        }
        return keys
    }

    private static func containsBoundedKey(_ key: String, in text: String) -> Bool {
        var searchStart = text.startIndex
        while searchStart < text.endIndex {
            guard let range = text.range(of: key, options: .caseInsensitive, range: searchStart ..< text.endIndex) else {
                return false
            }
            let hasLetterBefore = range.lowerBound > text.startIndex
                && text[text.index(before: range.lowerBound)].isLetter
            if !hasLetterBefore {
                return true
            }
            searchStart = range.upperBound
        }
        return false
    }

    private static func numericValue(after key: String, in text: String) -> String? {
        var searchStart = text.startIndex
        while searchStart < text.endIndex {
            guard let range = text.range(of: key, options: .caseInsensitive, range: searchStart ..< text.endIndex) else {
                return nil
            }
            let hasLetterBefore = range.lowerBound > text.startIndex
                && text[text.index(before: range.lowerBound)].isLetter
            if !hasLetterBefore {
                let tail = text[range.upperBound...]
                // A space separates a key from its value; preserve a leading decimal point.
                // Dots without that space represent non-printable metadata separators.
                let remainder = tail.first == " "
                    ? tail.drop(while: { $0 == " " })
                    : tail.drop(while: { $0 == " " || $0 == "." })
                let pattern = #"^[-+]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][-+]?[0-9]+)?"#
                if let numericRange = remainder.range(of: pattern, options: .regularExpression) {
                    let match = String(remainder[numericRange])
                    let raw = match.hasSuffix(".") ? String(match.dropLast()) : match
                    if let value = Float(raw), value.isFinite { return raw }
                }
            }
            searchStart = range.upperBound
        }
        return nil
    }
}

public enum WorldKeyKind: Equatable, Sendable {
    case toggle
    case percent(defaultValue: Int)
    case integer(minimum: Int, maximum: Int, defaultValue: Int)
}

public struct WorldKeyDefinition: Equatable, Sendable, Identifiable {
    public var name: String
    public var title: String
    public var summary: String
    public var kind: WorldKeyKind

    public var id: String { name }

    public var rangeLabel: String {
        switch kind {
        case .toggle:
            return "On / off"
        case .percent(let defaultValue):
            return "No documented min/max · \(defaultValue)% is vanilla"
        case .integer(let minimum, let maximum, let defaultValue):
            return "\(minimum)–\(maximum) · \(defaultValue) is the default"
        }
    }
}

public enum WorldKeyCatalog {
    public static let all: [WorldKeyDefinition] = [
        .init(
            name: "teleportall",
            title: "All portal items",
            summary: "Lets metals and other normally blocked items go through portals.",
            kind: .toggle
        ),
        .init(
            name: "noworkbench",
            title: "No workbench radius",
            summary: "Build anywhere without a nearby crafting station.",
            kind: .toggle
        ),
        .init(
            name: "deathkeepinventory",
            title: "Keep full inventory",
            summary: "Keep the entire inventory on death. Takes precedence over other item-loss options.",
            kind: .toggle
        ),
        .init(
            name: "deathkeepequip",
            title: "Keep equipped items",
            summary: "On death, worn/hotbar gear stays on the character instead of dropping.",
            kind: .toggle
        ),
        .init(
            name: "deathdeleteunequipped",
            title: "Delete unequipped items",
            summary: "On death, anything you are not wearing or holding is deleted.",
            kind: .toggle
        ),
        .init(
            name: "deathdeleteitems",
            title: "Delete all items",
            summary: "On death, the whole inventory is deleted.",
            kind: .toggle
        ),
        .init(
            name: "deathskillsreset",
            title: "Reset skills on death",
            summary: "On death, skills are wiped instead of the usual partial loss.",
            kind: .toggle
        ),
        .init(
            name: "dungeonbuild",
            title: "Build in dungeons",
            summary: "Allows building inside crypts, mines, and other dungeon spaces.",
            kind: .toggle
        ),
        .init(
            name: "nobuildcost",
            title: "Free building",
            summary: "Building pieces cost no materials.",
            kind: .toggle
        ),
        .init(
            name: "nocraftcost",
            title: "Free crafting",
            summary: "Crafting recipes cost no materials.",
            kind: .toggle
        ),
        .init(
            name: "nomap",
            title: "No map",
            summary: "Disables the world map and minimap.",
            kind: .toggle
        ),
        .init(
            name: "noportals",
            title: "No portals",
            summary: "Players cannot place or use portals.",
            kind: .toggle
        ),
        .init(
            name: "nobossportals",
            title: "No boss portals",
            summary: "Portals cannot be used near bosses. Other portals still work.",
            kind: .toggle
        ),
        .init(
            name: "passivemobs",
            title: "Passive creatures",
            summary: "Most creatures ignore you until you attack them.",
            kind: .toggle
        ),
        .init(
            name: "playerevents",
            title: "Player-based raids",
            summary: "Raid progress follows the players in the world rather than only boss kills.",
            kind: .toggle
        ),
        .init(
            name: "fire",
            title: "Fire",
            summary: "Enables the fire world modifier (hearths, fire spread, and related rules).",
            kind: .toggle
        ),
        .init(
            name: "allpiecesunlocked",
            title: "All building pieces",
            summary: "Unlocks every building piece without discovering them.",
            kind: .toggle
        ),
        .init(
            name: "allrecipesunlocked",
            title: "All recipes",
            summary: "Unlocks every crafting recipe without discovering them.",
            kind: .toggle
        ),
        .init(
            name: "nobuildingfall",
            title: "Protect buildings from wear",
            summary: "Prevents accumulated environmental wear damage to building pieces, including snow and other weather damage.",
            kind: .toggle
        ),
        .init(
            name: "nopseudodrops",
            title: "Disable pseudo-random loot",
            summary: "Disables the pseudo-random creature-drop path. Changes loot randomization rather than the resource multiplier.",
            kind: .toggle
        ),
        .init(
            name: "noheavysnow",
            title: "Disable heavy-snow damage",
            summary: "Disables heavy-snow wear damage to buildings.",
            kind: .toggle
        ),
        .init(
            name: "allheavysnow",
            title: "Heavy-snow damage for all pieces",
            summary: "Applies heavy-snow wear damage even to normally snow-immune building pieces.",
            kind: .toggle
        ),
        .init(
            name: "worldlevel",
            title: "World level",
            summary: "Advanced world-level setting used by the game's scaling and tool-tier rules. This is an integer, not a percentage.",
            kind: .integer(minimum: 0, maximum: 10, defaultValue: 0)
        ),
        .init(
            name: "worldlevellockedtools",
            title: "World-level tool restrictions",
            summary: "Enables the world-level tool-tier checks. Used together with World level.",
            kind: .toggle
        ),
        .init(
            name: "playerdamage",
            title: "Player damage",
            summary: "How hard players hit. 100% is normal, 150% is +50% outgoing damage.",
            kind: .percent(defaultValue: 100)
        ),
        .init(
            name: "enemydamage",
            title: "Enemy damage",
            summary: "How hard enemies hit. 50% is very easy, 200% is very hard.",
            kind: .percent(defaultValue: 100)
        ),
        .init(
            name: "enemyleveluprate",
            title: "Starred enemy rate",
            summary: "Chance of 1★/2★ creatures. 100% is normal, 200% roughly doubles stars.",
            kind: .percent(defaultValue: 100)
        ),
        .init(
            name: "enemyspeedsize",
            title: "Enemy speed and size",
            summary: "Creature movement speed and size. 100% is vanilla. This does not change how fast you swing.",
            kind: .percent(defaultValue: 100)
        ),
        .init(
            name: "resourcerate",
            title: "Resource drops",
            summary: "Multiplies eligible resource and loot drops. 100% is vanilla; 200% is twice the eligible amount.",
            kind: .percent(defaultValue: 100)
        ),
        .init(
            name: "staminarate",
            title: "Stamina use",
            summary: "Stamina consumed by actions. 100% is vanilla, 25% is a quarter of that, and 0% disables this drain.",
            kind: .percent(defaultValue: 100)
        ),
        .init(
            name: "movestaminarate",
            title: "Move stamina use",
            summary: "Cost of running, jumping, and swimming only. 100% is vanilla, 25% is a quarter, 0% is no drain.",
            kind: .percent(defaultValue: 100)
        ),
        .init(
            name: "staminaregenrate",
            title: "Stamina regen",
            summary: "How fast stamina refills after the 1-second pause. 100% is vanilla, 350% is 3.5×. Cold, wet, and not being Rested still slow it down.",
            kind: .percent(defaultValue: 100)
        ),
        .init(
            name: "skillreductionrate",
            title: "Skill loss on death",
            summary: "How much skill is lost when you die. 0% keeps skills, 100% is vanilla.",
            kind: .percent(defaultValue: 100)
        ),
        .init(
            name: "skillgainrate",
            title: "Skill gain",
            summary: "How fast skills increase from use. 200% is twice as fast, 100% is vanilla.",
            kind: .percent(defaultValue: 100)
        ),
        .init(
            name: "eitrrate",
            title: "Eitr use",
            summary: "Multiplies eitr use. 100% is vanilla.",
            kind: .percent(defaultValue: 100)
        ),
        .init(
            name: "durabilityrate",
            title: "Durability use",
            summary: "Multiplies durability use. 100% is vanilla.",
            kind: .percent(defaultValue: 100)
        ),
        .init(
            name: "foodrate",
            title: "Food rate",
            summary: "Multiplies the food rate. 100% is vanilla.",
            kind: .percent(defaultValue: 100)
        ),
        .init(
            name: "adrenalinerate",
            title: "Adrenaline rate",
            summary: "Multiplies the adrenaline rate. 100% is vanilla.",
            kind: .percent(defaultValue: 100)
        ),
        .init(
            name: "carryweightrate",
            title: "Carry weight",
            summary: "Multiplies carry weight. 100% is vanilla.",
            kind: .percent(defaultValue: 100)
        ),
        .init(
            name: "eventrate",
            title: "Raid frequency",
            summary: "Lower means more raids (shorter wait and higher chance). 50% is about twice as often.",
            kind: .percent(defaultValue: 100)
        ),
    ]

    public static var flags: [String] {
        all.compactMap { definition in
            if case .toggle = definition.kind { return definition.name }
            return nil
        }
    }

    public static var rates: [String] {
        all.compactMap { definition in
            if case .percent = definition.kind { return definition.name }
            return nil
        }
    }

    public static var numericKeys: [String] {
        all.compactMap { definition in
            switch definition.kind {
            case .toggle: nil
            case .percent, .integer: definition.name
            }
        }
    }

    public static func definition(for name: String) -> WorldKeyDefinition? {
        all.first { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
    }
}
