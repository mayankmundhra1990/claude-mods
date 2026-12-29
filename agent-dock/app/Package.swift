// swift-tools-version:5.9
// Agent Dock: a floating stack of capsules, one per running Claude Code session.
// Build with ./build.sh (it works around a stale PackageDescription interface in the
// installed Command Line Tools; plain `swift build` fails to compile this manifest there).
import PackageDescription

let package = Package(
    name: "AgentDock",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "AgentDock", targets: ["AgentDock"]),
    ],
    targets: [
        // Pure Foundation: parsing, state rules, directory scan. No AppKit, so it is unit tested.
        .target(name: "DockCore"),
        .executableTarget(name: "AgentDock", dependencies: ["DockCore"]),
        .testTarget(name: "DockCoreTests", dependencies: ["DockCore"],
                    resources: [.copy("Fixtures")]),
    ]
)
