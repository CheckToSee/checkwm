// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "checkwm",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic: no AppKit, no Accessibility.
        .target(name: "WMCore"),
        .executableTarget(name: "checkwm", dependencies: ["WMCore"]),
        // Run with: swift run -c release CoreChecks
        .executableTarget(name: "CoreChecks", dependencies: ["WMCore"]),
    ]
)
