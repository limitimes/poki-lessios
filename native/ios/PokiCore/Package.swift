// swift-tools-version: 5.10
// PokiCore: the MCP server that runs on the phone. No UIKit or SwiftUI, so it builds and tests on Linux;
// what only iOS has (the keychain, ImageIO, the runner launcher) comes in through CoreHost.
import PackageDescription

let package = Package(
    name: "PokiCore",
    platforms: [.iOS(.v15), .macOS(.v14)],
    products: [
        .library(name: "PokiCore", targets: ["PokiCore"]),
        .library(name: "PokiCompatAgent", targets: ["PokiCompatAgent"]),
    ],
    targets: [
        .target(name: "PokiCore"),
        .target(name: "PokiCompatAgent", dependencies: ["PokiCore"]),
        .testTarget(name: "PokiCompatAgentTests", dependencies: ["PokiCompatAgent"]),
        .testTarget(name: "PokiCoreTests", dependencies: ["PokiCore"]),
        // Drives look/do against a real WebDriverAgent in the iOS Simulator (CI's simulator job).
        .executableTarget(name: "poki-sim-check", dependencies: ["PokiCore"]),
        // PokiCore on a Mac for an iOS Simulator, as a stdio MCP server that poki-mcp starts (#609).
        .executableTarget(name: "poki-core-mac", dependencies: ["PokiCore"]),
    ]
)
