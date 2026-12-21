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
        // XKit (sign and install), XWiFi (reach devices over Wi-Fi) and AppParity
        // (compare with an Xcode build), from this repository.
        .package(name: "xtool", path: "../.."),
        // Takes the place of xtool-org/xtool-core, so that XKit links iOS's OpenSSL and
        // libimobiledevice when built from Linux or Android too. See its README.
        .package(path: "../xtool-core"),
    ],
    targets: [
        .target(
            name: "XToolApp",
            dependencies: [
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "XKit", package: "xtool"),
                .product(name: "XWiFi", package: "xtool"),
                .product(name: "AppParity", package: "xtool"),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
    ]
)
