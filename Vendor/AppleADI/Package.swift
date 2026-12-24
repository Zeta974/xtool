// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "AppleADI",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "CAppleADI", targets: ["CAppleADI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/xtool-org/xtool-core", .upToNextMinor(from: "1.5.1")),
    ],
    targets: [
        .target(
            name: "CAppleADI",
            dependencies: [
                .product(name: "OpenSSL", package: "xtool-core"),
            ],
            cxxSettings: [
                // our headers first: they stand in for apple-auth's Mbed TLS ones
                .headerSearchPath("shim"),
                .headerSearchPath("apple-auth/src"),
                .headerSearchPath("apple-auth/include"),
            ]
        ),
    ],
    cxxLanguageStandard: .cxx20
)
