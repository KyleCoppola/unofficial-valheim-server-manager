import Foundation

/// Pipe reads may split a log line or a UTF-8 character at any byte.
public struct ServerLogBuffer: Sendable {
    private var data = Data()
    public init() {}
    public mutating func append(_ chunk: Data) -> [String] {
        data.append(chunk)
        var lines: [String] = []
        while let newline = data.firstIndex(of: 10) {
            let line = String(decoding: data[..<newline], as: UTF8.self).trimmingCharacters(in: .newlines)
            data.removeSubrange(...newline)
            if !line.isEmpty { lines.append(line) }
        }
        // Bound malformed/non-line output; never treat its trailing fragment as
        // a valid connection or world-ready event.
        if data.count > 1_048_576 { data.removeAll(keepingCapacity: false) }
        return lines
    }
    public mutating func finish() -> [String] {
        defer { data.removeAll() }
        let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        return line.isEmpty ? [] : [line]
    }
}

/// Filter secrets before console display or persistence. Addresses and join
/// codes are still needed for local status and must be redacted before sharing.
public enum LogPrivacy {
    public static func redacted(_ line: String, password: String? = nil) -> String {
        var result = line
        if let password, !password.isEmpty, result.contains(password) {
            result = result.replacingOccurrences(of: password, with: "[redacted]")
        }
        if result.range(of: #"(?i)(?:-password\b|\+login\b|\b(?:password|access_token|refresh_token|authorization|api[_-]?key)\s*[:=])"#,
                        options: .regularExpression) != nil {
            return "[private command or credential omitted]"
        }
        return result
    }
}
