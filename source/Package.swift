// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ClaudeLive",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "LiveCore"),
        .executableTarget(name: "ClaudeLive", dependencies: ["LiveCore"]),
        .testTarget(name: "LiveCoreTests", dependencies: ["LiveCore"]),
    ],
    swiftLanguageModes: [.v5]
)
