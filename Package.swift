// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Meters",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "MetersCore"),
        .executableTarget(name: "meters", dependencies: ["MetersCore"]),
        .executableTarget(name: "MetersApp", dependencies: ["MetersCore"]),
        .testTarget(name: "MetersCoreTests", dependencies: ["MetersCore"], resources: [.copy("Fixtures")]),
    ]
)
