// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FaderCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "FaderCore", targets: ["FaderCore"])
    ],
    targets: [
        .target(
            name: "FaderCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "FaderCoreTests",
            dependencies: ["FaderCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
