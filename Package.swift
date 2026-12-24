// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Siphon",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "SiphonCore"),
        .executableTarget(name: "Siphon", dependencies: ["SiphonCore"]),
        .executableTarget(name: "siphon-scan", dependencies: ["SiphonCore"]),
        .testTarget(name: "SiphonCoreTests", dependencies: ["SiphonCore"]),
    ]
)
