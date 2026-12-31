import Foundation

public enum SteamRuntime {
    public static let libraryNames = [
        "steamclient.dylib",
        "crashhandler.dylib",
        "libtier0_s.dylib",
        "libvstdlib_s.dylib",
    ]

    public static func environment(
        steamRoot: URL,
        existing: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var environment = existing
        environment["SteamAppId"] = "892970"
        environment["SteamAppID"] = "892970"
        prepend(steamRoot.path, to: "DYLD_FALLBACK_LIBRARY_PATH", in: &environment)
        prepend(steamRoot.path, to: "DYLD_LIBRARY_PATH", in: &environment)
        return environment
    }

    public static func linkLibraries(
        from steamRoot: URL,
        into workingDirectory: URL,
        fileManager: FileManager = .default
    ) throws {
        try fileManager.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        for name in libraryNames {
            let source = steamRoot.appendingPathComponent(name)
            let destination = workingDirectory.appendingPathComponent(name)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            if fileManager.fileExists(atPath: destination.path) {
                continue
            }
            try fileManager.createSymbolicLink(at: destination, withDestinationURL: source)
        }
    }

    private static func prepend(_ path: String, to key: String, in environment: inout [String: String]) {
        if let current = environment[key], !current.isEmpty {
            let parts = current.split(separator: ":").map(String.init)
            if parts.contains(path) { return }
            environment[key] = path + ":" + current
        } else {
            environment[key] = path
        }
    }
}
