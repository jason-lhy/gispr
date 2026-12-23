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
    dependencies: [
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", from: "1.2.0"),
    ],
    targets: [
        .target(name: "GisprCore"),
        .executableTarget(
            name: "GisprApp",
            dependencies: [
                "GisprCore",
                .product(name: "WhisperKit", package: "argmax-oss-swift"),
                .product(name: "SpeakerKit", package: "argmax-oss-swift"),
            ]
        ),
        .testTarget(
            name: "GisprCoreTests",
            dependencies: ["GisprCore"]
        ),
    ]
)
