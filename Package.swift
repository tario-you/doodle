// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Doodle",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "Doodle", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "DoodleTests", dependencies: ["Doodle"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
