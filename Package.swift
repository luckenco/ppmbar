// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ppmbar",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "AranetCore", targets: ["AranetCore"]),
        .executable(name: "ppmbar", targets: ["ppmbar"])
    ],
    targets: [
        .target(
            name: "AranetCore"
        ),
        .executableTarget(
            name: "ppmbar",
            dependencies: ["AranetCore"]
        ),
        .testTarget(
            name: "AranetCoreTests",
            dependencies: ["AranetCore"]
        )
    ]
)
