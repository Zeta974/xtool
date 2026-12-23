// swift-tools-version:6.2

import PackageDescription

let (xtoolVersion, hasUncommittedChanges): (String?, Bool) = {
    if let explicitVersion = Context.environment["XTOOL_VERSION"] {
        // when building with an explicit version, consider the tree clean.
        // we never want "-dirty" in a CI build.
        return (explicitVersion, false)
    } else if let info = Context.gitInformation {
        let gitCommit = info.currentCommit
        let gitTag = info.currentTag
        let gitRef = gitTag ?? "commit \(gitCommit)"
        return (gitRef, info.hasUncommittedChanges)
    } else {
        return (nil, false)
    }
}()

let cSettings: [CSetting] = [
    .define("_GNU_SOURCE", .when(platforms: [.linux, .android])),
]

// split out so the type checker doesn't time out on the target list
let cxkitCSettings: [CSetting] = {
    var settings = cSettings
    settings.append(.define("XTOOL_HAS_UNCOMMITTED_CHANGES", to: hasUncommittedChanges ? "1" : "0"))
    if let xtoolVersion {
        settings.append(.define("XTOOL_VERSION", to: "\"\(xtoolVersion)\""))
    }
    return settings
}()

let swiftSettings: [SwiftSetting] = {
    var settings: [SwiftSetting] = []
    if Context.environment["XTL_CI"] == "1" {
        settings.append(.treatAllWarnings(as: .error))
    }
    return settings
}()

let package = Package(
    name: "xtool",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "XKit",
            targets: ["XKit"]
        ),
        .library(
            name: "PackLib",
            targets: ["PackLib"]
        ),
        .library(
            name: "XWiFi",
            targets: ["XWiFi"]
        ),
        .library(
            name: "AppParity",
            targets: ["AppParity"]
        ),
        .library(
            name: "XToolSupport",
            targets: ["XToolSupport"]
        ),
        .executable(
            name: "xtool",
            targets: ["xtool"]
        ),
        // SwiftBuild helper of `xtool dev build --swiftbuild`, installed next to xtool.
        .executable(
            name: "xtool-swb",
            targets: ["xtool-swb"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/xtool-org/xtool-core", .upToNextMinor(from: "1.5.1")),
        .package(url: "https://github.com/xtool-org/SwiftyMobileDevice", .upToNextMinor(from: "1.7.0")),
        .package(url: "https://github.com/xtool-org/swift-rcodesign", .upToNextMinor(from: "0.2.0")),
        // SwiftBuild, the build engine behind Xcode (xtool 2.0's fork, release/6.4.x).
        // Android: Android/patches/swift-build.patch, applied by Android/prepare-deps.sh.
        .package(url: "https://github.com/xtool-org/swift-build", revision: "b30f5fa923997760fa59431b83858d69cda67881"),
        // Asset catalog (.xcassets -> Assets.car) compiler. See Vendor/AssetKit/VENDORED.md.
        .package(path: "Vendor/AssetKit"),
        // Mac anisette made in-process (iOS app). See Vendor/AppleADI/VENDORED.md.
        .package(path: "Vendor/AppleADI"),
        // XcodeGen project.yml -> .xcodeproj for the SwiftBuild path. See Vendor/XcodeGen/VENDORED.md.
        .package(path: "Vendor/XcodeGen"),
        // (XcodeGen's API types)
        .package(url: "https://github.com/kylef/PathKit.git", from: "1.0.1"),
        .package(url: "https://github.com/mxcl/Version", from: "2.0.0"),

        .package(url: "https://github.com/apple/swift-system", from: "1.4.0"),
        .package(url: "https://github.com/apple/swift-http-types", from: "1.3.1"),
        .package(url: "https://github.com/apple/swift-certificates", from: "1.0.0"),
        .package(url: "https://github.com/apple/swift-crypto", from: "5.0.0"),
        .package(url: "https://github.com/apple/swift-asn1.git", from: "1.0.0"),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
        .package(url: "https://github.com/apple/swift-openapi-generator", from: "1.6.0"),
        .package(url: "https://github.com/apple/swift-openapi-runtime", from: "1.0.0"),
        .package(url: "https://github.com/apple/swift-openapi-urlsession", from: "1.0.0"),
        .package(url: "https://github.com/apple/swift-collections", from: "1.7.1"),
        .package(url: "https://github.com/apple/swift-nio", from: "2.81.0"),
        .package(url: "https://github.com/apple/xcode-project-format.git", .upToNextMinor(from: "0.1.0")),

        .package(url: "https://github.com/swiftlang/swift-docc-plugin", from: "1.0.0"),
        .package(url: "https://github.com/swiftlang/swift-subprocess", from: "1.0.0"),

        .package(url: "https://github.com/swift-server/async-http-client.git", from: "1.23.0"),
        .package(url: "https://github.com/swift-server/swift-openapi-async-http-client", from: "1.0.0"),
        .package(url: "https://github.com/vapor/websocket-kit.git", from: "2.15.0"),

        .package(url: "https://github.com/pointfreeco/swift-concurrency-extras", from: "1.3.0"),
        .package(url: "https://github.com/pointfreeco/swift-dependencies", from: "1.6.2"),
        .package(url: "https://github.com/pointfreeco/swift-custom-dump", from: "1.3.3"),
        // we don't use this but need the explicit dependency to keep the lockfile stable.
        // TODO: remove once https://github.com/pointfreeco/combine-schedulers/issues/120 is fixed
        .package(url: "https://github.com/OpenCombine/OpenCombine.git", from: "0.14.0"),

        .package(url: "https://github.com/attaswift/BigInt", from: "6.0.0"),
        .package(url: "https://github.com/jpsim/Yams", from: "6.0.0"),
        .package(url: "https://github.com/saagarjha/unxip", from: "3.2.0"),

        // NB: this should only be imported from XcodeProjects
        .package(url: "https://github.com/tuist/XcodeProj.git", from: "9.17.5"),
    ],
    targets: [
        // SwiftBuild path, ported from xtool 2.0 (Sources/XPIF/README.md). Used only when
        // XTL_BUILD_SYSTEM=swiftbuild; the Xcode project converter (PackLib) stays the default.
        .target(
            name: "XPIF",
            dependencies: [
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "OrderedCollections", package: "swift-collections"),
            ],
            exclude: ["LICENSE.txt", "README.md"],
            swiftSettings: swiftSettings,
        ),
        .target(
            name: "XcodePIFConversion",
            dependencies: [
                "XPIF",
                "XcodeProjects",
                .product(name: "OrderedCollections", package: "swift-collections"),
            ],
            swiftSettings: swiftSettings,
        ),
        .target(
            name: "CXKit",
            dependencies: [
                .product(name: "OpenSSL", package: "xtool-core")
            ],
            cSettings: cxkitCSettings
        ),
        .target(
            name: "DeveloperAPI",
            dependencies: [
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
            ],
            exclude: ["openapi-generator-config.yaml", "patch.js"],
            swiftSettings: swiftSettings,
        ),
        // common utilities shared across xtool targets
        .target(
            name: "XUtils",
            dependencies: [
                "CXKit",
                .product(name: "ConcurrencyExtras", package: "swift-concurrency-extras"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "SystemPackage", package: "swift-system"),
                .product(
                    name: "Subprocess",
                    package: "swift-subprocess",
                    condition: .when(platforms: [.linux, .android, .macOS])
                ),
            ],
            swiftSettings: swiftSettings,
        ),
        .target(
            name: "XKit",
            dependencies: [
                "DeveloperAPI",
                "CXKit",
                "XUtils",
                // Android uses the xtool-adi helper instead
                .product(
                    name: "CAppleADI",
                    package: "AppleADI",
                    condition: .when(platforms: [.iOS, .macOS, .linux])
                ),
                .product(name: "ConcurrencyExtras", package: "swift-concurrency-extras"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "SwiftyMobileDevice", package: "SwiftyMobileDevice"),
                .product(name: "libimobiledevice", package: "xtool-core"),
                .product(name: "RCodesign", package: "swift-rcodesign"),
                .product(name: "ProtoCodable", package: "xtool-core"),
                .product(name: "Superutils", package: "xtool-core"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "CryptoExtras", package: "swift-crypto"),
                .product(name: "X509", package: "swift-certificates"),
                .product(name: "BigInt", package: "BigInt"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
                .product(name: "HTTPTypesFoundation", package: "swift-http-types"),
                .product(name: "OpenAPIURLSession", package: "swift-openapi-urlsession"),
                .product(
                    name: "OpenAPIAsyncHTTPClient",
                    package: "swift-openapi-async-http-client",
                    condition: .when(platforms: [.linux, .android])
                ),
                .product(
                    name: "AsyncHTTPClient",
                    package: "async-http-client",
                    condition: .when(platforms: [.linux, .android])
                ),
                .product(
                    name: "WebSocketKit",
                    package: "websocket-kit",
                    condition: .when(platforms: [.linux, .android])
                ),
            ],
            cSettings: cSettings,
            swiftSettings: swiftSettings,
        ),
        // Talks to iPhones over Wi-Fi with a pairing file: finds them on the network and
        // stands in for usbmuxd. Shared by the CLI and the iOS app (iOS/XToolApp).
        .target(
            name: "XWiFi",
            dependencies: [
                "XKit",
                "XUtils",
                "SwiftyMobileDevice",
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOConcurrencyHelpers", package: "swift-nio"),
            ],
            swiftSettings: swiftSettings,
        ),
        // Compares an app with Xcode's build of it (the iOS app's Parity screen).
        .target(
            name: "AppParity",
            dependencies: ["XKit"],
            swiftSettings: swiftSettings,
        ),
        // Makes iPhone SDKs from Xcode, also in the iPhone app
        .target(name: "XcodeSDK", swiftSettings: swiftSettings),
        .testTarget(
            name: "XToolTests",
            dependencies: [
                "AppParity",
                "XcodeSDK",
                "XKit",
                "XWiFi",
                "XToolSupport",
                "XCLIUtils",
                "PackLib",
                "XcodeProjects",
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "X509", package: "swift-certificates"),
                .product(name: "CustomDump", package: "swift-custom-dump"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "usbmuxd", package: "xtool-core"),
                "SwiftyMobileDevice",
            ],
            // sample projects read by the tests
            exclude: ["Fixtures"],
            swiftSettings: swiftSettings,
        ),
        // apart from XToolTests: only these need SwiftBuild compiled
        .testTarget(
            name: "XToolBuildTests",
            dependencies: ["XToolBuild"],
            swiftSettings: swiftSettings,
        ),
        .testTarget(
            name: "XToolSwiftBuildTests",
            dependencies: [
                "XToolSwiftBuild",
                "XEmulatedTools",
                "PackLib",
                "XPIF",
                "XCLIUtils",
                .product(name: "CustomDump", package: "swift-custom-dump"),
                .product(name: "Dependencies", package: "swift-dependencies"),
            ],
            exclude: ["Fixtures"],
            swiftSettings: swiftSettings,
        ),
        .target(
            name: "XCLIUtils",
            dependencies: [
                "XUtils",
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "ConcurrencyExtras", package: "swift-concurrency-extras"),
            ],
            swiftSettings: swiftSettings,
        ),
        // Makes an .xcodeproj from an XcodeGen project.yml.
        .target(
            name: "XcodeGenerator",
            dependencies: [
                "XCLIUtils",
                "XUtils",
                .product(name: "XcodeGenKit", package: "XcodeGen"),
                .product(name: "ProjectSpec", package: "XcodeGen"),
                .product(name: "PathKit", package: "PathKit"),
                .product(name: "Version", package: "Version"),
            ],
            swiftSettings: swiftSettings,
        ),
        .target(
            name: "XToolSupport",
            dependencies: [
                "SwiftyMobileDevice",
                .product(name: "libimobiledevice", package: "xtool-core"),
                "XKit",
                "XWiFi",
                "XCLIUtils",
                "PackLib",
                "XcodeSDK",
                .product(name: "AssetKit", package: "AssetKit"),
                "StringCatalogs",
                "XcodeProjects",
                "XEmulatedTools",
                "XcodeGenerator",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "SystemPackage", package: "swift-system"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "libunxip", package: "unxip"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOConcurrencyHelpers", package: "swift-nio"),
            ],
            cSettings: cSettings,
            swiftSettings: swiftSettings,
        ),
        // Build tools that xtool and xtool-swb emulate (codesign, actool, ...).
        .target(
            name: "XEmulatedTools",
            dependencies: [
                "XCLIUtils",
                "XUtils",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            swiftSettings: swiftSettings,
        ),
        // The SwiftBuild path (`dev build --swiftbuild`). SwiftBuild and llbuild are most of
        // xtool's compile time, so they live in the xtool-swb helper, not in xtool: Android CI
        // builds it only when the sources it's made from change. Keep XToolSupport and XKit
        // out of its dependencies (xtool-swb runs `xtool _emulate` for what needs them).
        .target(
            name: "XToolSwiftBuild",
            dependencies: [
                "PackLib",
                "XCLIUtils",
                "XUtils",
                "XEmulatedTools",
                "XPIF",
                "XcodePIFConversion",
                "XcodeProjects",
                "StringCatalogs",
                .product(name: "AssetKit", package: "AssetKit"),
                .product(name: "SwiftBuild", package: "swift-build"),
                .product(name: "SWBBuildService", package: "swift-build"),
                .product(name: "SwiftASN1", package: "swift-asn1"),
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "SystemPackage", package: "swift-system"),
            ],
            cSettings: cSettings,
            swiftSettings: swiftSettings,
        ),
        // SwiftBuild for the iPhone app, which has the compilers as a library (iOS/BuildEngine)
        .target(
            name: "XToolBuild",
            dependencies: [
                "PackLib",
                "XUtils",
                "XEmulatedTools",
                "XToolSwiftBuild",
                "XcodeGenerator",
                .product(name: "Dependencies", package: "swift-dependencies"),
            ],
            cSettings: cSettings,
            swiftSettings: swiftSettings,
        ),
        .executableTarget(
            name: "xtool-swb",
            dependencies: [
                "CXKit",
                "XToolSwiftBuild",
            ],
            cSettings: cSettings,
            swiftSettings: swiftSettings,
        ),
        .target(
            name: "XcodeProjects",
            dependencies: [
                .product(name: "XcodeProj", package: "XcodeProj"),
                .product(name: "XcodeProjectFormat", package: "xcode-project-format"),
                .product(name: "Yams", package: "Yams"),
            ],
        ),
        // emulates the parts of Xcode's xcstringstool that SwiftBuild uses (from xtool 2.0)
        .target(
            name: "StringCatalogs",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .target(
            name: "PackLib",
            dependencies: [
                "XUtils",
                "XcodeProjects",
                .product(name: "Superutils", package: "xtool-core"),
                .product(name: "Yams", package: "Yams"),
                .product(name: "XcodeProjectFormat", package: "xcode-project-format"),
                .product(name: "AssetKit", package: "AssetKit"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "Crypto", package: "swift-crypto"),
            ],
            swiftSettings: swiftSettings,
        ),
        .executableTarget(
            name: "xtool",
            dependencies: [
                "CXKit",
                "SwiftyMobileDevice",
                "XKit",
                "XToolSupport",
            ],
            cSettings: cSettings,
            swiftSettings: swiftSettings,
        ),
    ]
)

// Only for iOS/BuildEngine: `swift build` would link SwiftBuild once more for everyone else.
if Context.environment["XTL_BUILD_ENGINE"] == "1" {
    // The app has some of the same Swift code: only the C functions may be seen outside the library.
    package.targets.first { $0.name == "XToolBuild" }?.linkerSettings = [
        .unsafeFlags(["-Xlinker", "-exported_symbol", "-Xlinker", "_xtool_build_*"], .when(platforms: [.iOS])),
    ]
    package.products.append(.library(name: "XToolBuild", type: .dynamic, targets: ["XToolBuild"]))
    // SwiftPM as a library, patched by iOS/BuildEngine/get-swiftpm.sh
    package.dependencies.append(.package(path: "iOS/BuildEngine/.work/swift-package-manager"))
    package.targets += [
        .systemLibrary(name: "CZ"),
        .target(
            name: "XToolPackages",
            dependencies: [
                "CZ",
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "XToolPackages", package: "swift-package-manager"),
            ],
            swiftSettings: swiftSettings,
        ),
        .testTarget(name: "XToolPackagesTests", dependencies: ["XToolPackages"], swiftSettings: swiftSettings),
    ]
    package.targets.first { $0.name == "XToolBuild" }?.dependencies.append("XToolPackages")
    for target in package.targets where ["XToolBuild", "XToolBuildTests"].contains(target.name) {
        target.swiftSettings = swiftSettings + [.define("XTL_SWIFT_PACKAGES")]
    }
}
