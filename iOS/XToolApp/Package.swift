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
        // XKit (sign and install) and XWiFi (reach devices over Wi-Fi), from this repository.
        .package(name: "xtool", path: "../.."),
    ],
    targets: [
        .target(
            name: "XToolApp",
            dependencies: [
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "XKit", package: "xtool"),
                .product(name: "XWiFi", package: "xtool"),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
    ]
)
