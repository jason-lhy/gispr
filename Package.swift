// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Gispr",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "GisprCore", targets: ["GisprCore"]),
        .executable(name: "GisprApp", targets: ["GisprApp"]),
    ],
    targets: [
        .target(name: "GisprCore"),
        .executableTarget(
            name: "GisprApp",
            dependencies: ["GisprCore"]
        ),
        .testTarget(
            name: "GisprCoreTests",
            dependencies: ["GisprCore"]
        ),
    ]
)
