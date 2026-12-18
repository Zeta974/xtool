// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "XToolApp",
    platforms: [
        .iOS("26.0"),
    ],
    products: [
        .library(
            name: "XToolApp",
            targets: ["XToolApp"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-dependencies", from: "1.6.2"),
    ],
    targets: [
        .target(
            name: "XToolApp",
            dependencies: [
                .product(name: "Dependencies", package: "swift-dependencies"),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
    ]
)
