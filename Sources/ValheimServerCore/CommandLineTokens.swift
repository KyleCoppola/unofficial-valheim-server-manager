import Foundation

enum CommandLineTokens {
    static func split(_ line: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        var index = line.startIndex

        while index < line.endIndex {
            let character = line[index]
            if character == "\"" {
                inQuotes.toggle()
            } else if character.isWhitespace, !inQuotes {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
            } else {
                current.append(character)
            }
            index = line.index(after: index)
        }

        if !current.isEmpty {
            tokens.append(current)
        }

        return tokens
    }

    static func firstServerCommandLine(in script: String) -> String? {
        let candidates = script
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { line in
                !line.isEmpty
                    && !line.hasPrefix("REM")
                    && !line.hasPrefix("::")
                    && !line.hasPrefix("#")
                    && !line.hasPrefix("echo ")
                    && !line.hasPrefix("Echo ")
            }

        return candidates.last { line in
            line.contains("valheim_server") && line.contains("-world")
        } ?? candidates.last { line in
            line.contains("-world") && line.contains("-name")
        }
    }
}
