// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacMonitor",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "SystemProbe", linkerSettings: [
            .linkedFramework("CoreAudio"), .linkedFramework("CoreMediaIO"),
            .linkedFramework("Security")
        ]),
        .executableTarget(name: "MacMonitor", dependencies: ["SystemProbe"]),
        .testTarget(name: "MacMonitorTests", dependencies: ["MacMonitor"])
    ],
    swiftLanguageModes: [.v5]
)
