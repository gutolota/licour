// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "LicourCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "LicourCore",
            targets: ["LicourCore"]
        ),
        .executable(
            name: "licour",
            targets: ["LicourCLI"]
        )
    ],
    targets: [
        .target(
            name: "LicourCore"
        ),
        .executableTarget(
            name: "LicourCLI",
            dependencies: ["LicourCore"]
        ),
        .testTarget(
            name: "LicourCoreTests",
            dependencies: ["LicourCore"]
        )
    ]
)
