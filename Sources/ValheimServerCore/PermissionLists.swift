import Foundation

public struct PermissionLists: Equatable, Sendable {
    public var admins: [String]
    public var banned: [String]
    public var permitted: [String]

    public init(admins: [String] = [], banned: [String] = [], permitted: [String] = []) {
        self.admins = Self.sanitize(admins)
        self.banned = Self.sanitize(banned)
        self.permitted = Self.sanitize(permitted)
    }

    public var isWhitelistEnabled: Bool {
        !permitted.isEmpty
    }

    public static func load(from folder: URL) throws -> PermissionLists {
        PermissionLists(
            admins: try readIDs(in: folder.appendingPathComponent("adminlist.txt")),
            banned: try readIDs(in: folder.appendingPathComponent("bannedlist.txt")),
            permitted: try readIDs(in: folder.appendingPathComponent("permittedlist.txt"))
        )
    }

    public static func parse(_ text: String) -> [String] {
        text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                !line.isEmpty && !line.hasPrefix("//") && !line.hasPrefix("#")
            }
    }

    private static func readIDs(in url: URL) throws -> [String] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let text = try String(contentsOf: url, encoding: .utf8)
        return parse(text)
    }

    private static func sanitize(_ ids: [String]) -> [String] {
        ids
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
