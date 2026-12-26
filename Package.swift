// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "NightTint",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "NightTint", path: "Sources/NightTint"),
        .testTarget(name: "NightTintTests", dependencies: ["NightTint"])
    ]
)
