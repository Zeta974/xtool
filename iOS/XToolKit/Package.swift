// swift-tools-version: 6.2

import PackageDescription

// The parts of xtool the iPhone app uses. See README.md.
let package = Package(
    name: "XToolKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "XKit", targets: ["XKit"]),
        .library(name: "XWiFi", targets: ["XWiFi"]),
        .library(name: "AppParity", targets: ["AppParity"]),
        .library(name: "XcodeSDK", targets: ["XcodeSDK"]),
        .library(
            name: "BuildEngine",
            targets: ["XToolBuild", "XToolCompiler", "XToolMacros", "XToolManifests", "XMetal"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/xtool-org/swift-rcodesign", .upToNextMinor(from: "0.2.0")),
        .package(url: "https://github.com/apple/swift-system", from: "1.4.0"),
        .package(url: "https://github.com/apple/swift-http-types", from: "1.3.1"),
        .package(url: "https://github.com/apple/swift-certificates", from: "1.0.0"),
        .package(url: "https://github.com/apple/swift-crypto", from: "5.0.0"),
        .package(url: "https://github.com/apple/swift-openapi-runtime", from: "1.0.0"),
        .package(url: "https://github.com/apple/swift-openapi-urlsession", from: "1.0.0"),
        .package(url: "https://github.com/apple/swift-nio", from: "2.81.0"),
        // Newer versions of these two use Swift 6.4's standard library when the compiler
        // is 6.4. xtool pairs that compiler with Xcode 26's SDK, whose library is older.
        .package(url: "https://github.com/pointfreeco/swift-concurrency-extras", "1.3.0"..<"1.4.2"),
        .package(url: "https://github.com/apple/swift-collections", "1.1.0"..<"1.4.0"),
        .package(url: "https://github.com/pointfreeco/swift-dependencies", from: "1.6.2"),
        .package(url: "https://github.com/attaswift/BigInt", from: "6.0.0"),
    ],
    targets: [
        .target(name: "CXKit", dependencies: ["OpenSSL"]),
        .target(
            name: "CAppleADI",
            dependencies: ["OpenSSL"],
            cxxSettings: [
                .headerSearchPath("shim"),
                .headerSearchPath("apple-auth/src"),
                .headerSearchPath("apple-auth/include"),
            ]
        ),
        .target(
            name: "DeveloperAPI",
            dependencies: [
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
            ],
            exclude: ["openapi-generator-config.yaml", "patch.js"]
        ),
        .target(
            name: "XUtils",
            dependencies: [
                "CXKit",
                .product(name: "ConcurrencyExtras", package: "swift-concurrency-extras"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "SystemPackage", package: "swift-system"),
            ]
        ),
        .target(
            name: "XKit",
            dependencies: [
                "DeveloperAPI",
                "CXKit",
                "XUtils",
                "CAppleADI",
                "SwiftyMobileDevice",
                "libimobiledevice",
                "ProtoCodable",
                "Superutils",
                .product(name: "ConcurrencyExtras", package: "swift-concurrency-extras"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "RCodesign", package: "swift-rcodesign"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "CryptoExtras", package: "swift-crypto"),
                .product(name: "X509", package: "swift-certificates"),
                .product(name: "BigInt", package: "BigInt"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
                .product(name: "HTTPTypesFoundation", package: "swift-http-types"),
                .product(name: "OpenAPIURLSession", package: "swift-openapi-urlsession"),
            ]
        ),
        .target(
            name: "XWiFi",
            dependencies: [
                "XKit",
                "XUtils",
                "SwiftyMobileDevice",
                .target(name: "DeviceLink", condition: .when(platforms: [.iOS])),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOConcurrencyHelpers", package: "swift-nio"),
                // Unused here: SwiftPM ignores the version limit above otherwise.
                .product(name: "DequeModule", package: "swift-collections"),
            ]
        ),
        .target(name: "AppParity", dependencies: ["XKit"]),
        .target(name: "XcodeSDK"),

        // Vendor/SwiftyMobileDevice and Vendor/xtool-core
        .target(
            name: "SwiftyMobileDevice",
            dependencies: ["plist", "libimobiledeviceGlue", "usbmuxd", "libimobiledevice", "Superutils"],
            path: "Vendor/SwiftyMobileDevice/Sources/SwiftyMobileDevice",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "ProtoCodable",
            dependencies: [
                .product(name: "ConcurrencyExtras", package: "swift-concurrency-extras"),
            ],
            path: "Vendor/xtool-core/Sources/ProtoCodable"
        ),
        .target(name: "Superutils", path: "Vendor/xtool-core/Sources/Superutils"),
        // Builds on the iPhone: see iOS/BuildEngine and iOS/CompilerEngine.
        .binaryTarget(
            name: "XToolBuild",
            url: "https://github.com/Zeta974/xtool/releases/download/build-engine-1.5.0/XToolBuild.xcframework.zip",
            checksum: "9c54fa552ef7ecc23015e18dd315b1d39ff0a3915eca4d0d740b17bc61934a87"
        ),
        .binaryTarget(
            name: "XToolManifests",
            url: "https://github.com/Zeta974/xtool/releases/download/build-engine-1.5.0/XToolManifests.xcframework.zip",
            checksum: "706a72aff3fbc66667e6a55c66447725e848cd2ab20aeff6a91f227a772b2eff"
        ),
        .binaryTarget(
            name: "XToolCompiler",
            url: "https://github.com/Zeta974/xtool/releases/download/compiler-engine-1.0.3/XToolCompiler.xcframework.zip",
            checksum: "baab869433adcbb0424a6999d6aa9581bdcda2d05a084eaa0afc504a039a4df1"
        ),
        .binaryTarget(
            name: "XToolMacros",
            url: "https://github.com/Zeta974/xtool/releases/download/compiler-engine-1.0.3/XToolMacros.xcframework.zip",
            checksum: "2a70d3ef66d6a1d44887befa5a517902785d9c664cb5d30bb1a77156af5f983b"
        ),
        // Runs Apple's Metal compiler: see iOS/MetalEngine.
        .binaryTarget(
            name: "XMetal",
            url: "https://github.com/Zeta974/xtool/releases/download/metal-engine-1.0.2/XMetal.xcframework.zip",
            checksum: "cdd46dec396a4cb0c8f9e400c3d317021ac560f9a4e6f2432d9f5186e934dd68"
        ),
        // Pairing without a cable: see iOS/DeviceLink.
        .binaryTarget(
            name: "DeviceLink",
            url: "https://github.com/Zeta974/xtool/releases/download/devicelink-1.2.1/DeviceLink.xcframework.zip",
            checksum: "69423271fff72aded70b71a69239ddde4aa961b41984a29a26a18b3b6e7e1a32"
        ),
        .binaryTarget(
            name: "plist",
            url: "https://github.com/xtool-org/xtool-libs/releases/download/1.0.0/plist.xcframework.zip",
            checksum: "b71d1b2c86880cd2c8f353c6357c6d610849a2b461855ae782922720a0ecce3e"
        ),
        .binaryTarget(
            name: "libimobiledeviceGlue",
            url: "https://github.com/xtool-org/xtool-libs/releases/download/1.0.0/libimobiledeviceGlue.xcframework.zip",
            checksum: "227c43c1d7db213f3f75d8cdb0bba873321151ff80c2afd5217982642a2810e1"
        ),
        .binaryTarget(
            name: "usbmuxd",
            url: "https://github.com/xtool-org/xtool-libs/releases/download/1.0.0/usbmuxd.xcframework.zip",
            checksum: "9afdc82607c4339e19f31a487fe042ebee778040e805380704c5d89fb2a99081"
        ),
        .binaryTarget(
            name: "libimobiledevice",
            url: "https://github.com/xtool-org/xtool-libs/releases/download/1.0.0/libimobiledevice.xcframework.zip",
            checksum: "24c23d4ac43581e9bd6f3f198bade77d0ca928226b4a2230963162472828611f"
        ),
        .binaryTarget(
            name: "OpenSSL",
            url: "https://github.com/krzyzanowskim/OpenSSL/releases/download/3.3.2000/OpenSSL.xcframework.zip",
            checksum: "41d034ea1c075bfa74048e851358a550996c286de8230d1df39f137b06235c87"
        ),
    ],
    cxxLanguageStandard: .cxx20
)
