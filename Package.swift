// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacUsage",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "MacUsage"),
        .testTarget(name: "MacUsageTests", dependencies: ["MacUsage"]),
    ]
)
