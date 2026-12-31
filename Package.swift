// swift-tools-version: 6.0
import PackageDescription
import Foundation

let fixtureDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Tests/ValheimServerCoreTests/Fixtures")
let testExclusions = FileManager.default.fileExists(atPath: fixtureDirectory.path) ? ["Fixtures"] : []

let package = Package(
    name: "ValheimServerManager",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "ValheimServerCore", targets: ["ValheimServerCore"]),
        .executable(name: "ValheimServerManager", targets: ["ValheimServerManager"]),
        .executable(name: "ValheimServerAgent", targets: ["ValheimServerAgent"]),
        .executable(name: "ValheimCPUThrottle", targets: ["ValheimCPUThrottle"]),
        .executable(name: "ValheimServerCoreTests", targets: ["ValheimServerCoreTests"]),
    ],
    targets: [
        .executableTarget(name: "ValheimCPUThrottle"),
        .target(name: "ValheimServerCore"),
        .executableTarget(
            name: "ValheimServerManager",
            dependencies: ["ValheimServerCore"]
        ),
        .executableTarget(
            name: "ValheimServerAgent",
            dependencies: ["ValheimServerCore"]
        ),
        .executableTarget(
            name: "ValheimServerCoreTests",
            dependencies: ["ValheimServerCore"],
            path: "Tests/ValheimServerCoreTests",
            exclude: testExclusions
        ),
    ]
)
