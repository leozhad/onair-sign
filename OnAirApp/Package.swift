// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "OnAir",
    platforms: [.macOS(.v14)],
    targets: [
        // Logic and device clients with no UI. Unit-tested.
        .target(name: "OnAirCore", path: "Sources/OnAirCore"),
        // The menu bar app.
        .executableTarget(name: "OnAir", dependencies: ["OnAirCore"], path: "Sources/OnAir"),
        .testTarget(name: "OnAirCoreTests", dependencies: ["OnAirCore"], path: "Tests/OnAirCoreTests"),
    ]
)
