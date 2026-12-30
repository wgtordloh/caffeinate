// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Caffeinate",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Caffeinate"),
        .testTarget(name: "CaffeinateTests", dependencies: ["Caffeinate"]),
    ]
)
