// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Whisker",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic: no event taps, no UI. Everything here is unit tested.
        .target(name: "WhiskerCore"),
        .executableTarget(name: "Whisker", dependencies: ["WhiskerCore"]),
        .testTarget(name: "WhiskerCoreTests", dependencies: ["WhiskerCore"]),
    ]
)
