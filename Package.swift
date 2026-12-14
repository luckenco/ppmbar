// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AranetMonitor",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "AranetCore", targets: ["AranetCore"]),
        .executable(name: "AranetMonitor", targets: ["AranetMonitor"])
    ],
    targets: [
        .target(
            name: "AranetCore"
        ),
        .executableTarget(
            name: "AranetMonitor",
            dependencies: ["AranetCore"]
        ),
        .testTarget(
            name: "AranetCoreTests",
            dependencies: ["AranetCore"]
        )
    ]
)
