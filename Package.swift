// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DufsMonitor",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "DufsMonitor", targets: ["DufsMonitor"])
    ],
    targets: [
        .target(
            name: "DufsMonitorCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "DufsMonitor",
            dependencies: ["DufsMonitorCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "DufsMonitorChecks",
            dependencies: ["DufsMonitorCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
