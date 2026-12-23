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
        // XKit (sign and install), XWiFi (reach devices over Wi-Fi), AppParity (compare with an
        // Xcode build) and XcodeSDK (unpack Xcode's SDK), from this repository.
        .package(path: "../XToolKit"),
    ],
    targets: [
        .target(
            name: "XToolApp",
            dependencies: [
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "XKit", package: "XToolKit"),
                .product(name: "XWiFi", package: "XToolKit"),
                .product(name: "AppParity", package: "XToolKit"),
                .product(name: "XcodeSDK", package: "XToolKit"),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
    ]
)
