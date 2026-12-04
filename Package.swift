// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MenuBarMonitor",
    defaultLocalization: "fr",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MenuBarMonitor", targets: ["MenuBarMonitor"]),
    ],
    targets: [
        .target(name: "MonitorCore"),
        .executableTarget(name: "MenuBarMonitor", dependencies: ["MonitorCore"]),
        .testTarget(name: "MonitorCoreTests", dependencies: ["MonitorCore"]),
    ],
    swiftLanguageModes: [.v5]
)
