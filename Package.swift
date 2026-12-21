// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AeroStrip",
    platforms: [.macOS(.v14)],
    targets: [
        // Strip geometry, motion and render model. Pure logic.
        .target(name: "StripCore"),
        .testTarget(name: "StripCoreTests", dependencies: ["StripCore"]),
        // Strip app on top of AeroSpace.
        .executableTarget(name: "AeroStrip", dependencies: ["StripCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "AeroStripTests", dependencies: ["AeroStrip"]),
    ]
)
