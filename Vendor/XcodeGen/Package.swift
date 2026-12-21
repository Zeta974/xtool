// swift-tools-version:5.9

// Vendored XcodeGen (see VENDORED.md): the library targets only, on xtool's dependency versions.
import PackageDescription

let package = Package(
    name: "XcodeGen",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "XcodeGenKit", targets: ["XcodeGenKit"]),
        .library(name: "ProjectSpec", targets: ["ProjectSpec"]),
    ],
    dependencies: [
        .package(url: "https://github.com/kylef/PathKit.git", from: "1.0.1"),
        // upstream: from 5.0.0
        .package(url: "https://github.com/jpsim/Yams.git", from: "6.0.0"),
        .package(url: "https://github.com/yonaskolb/JSONUtilities.git", from: "4.3.0"),
        // upstream: exact 9.17.8
        .package(url: "https://github.com/tuist/XcodeProj.git", from: "9.17.5"),
        .package(url: "https://github.com/mxcl/Version", from: "2.0.0"),
    ],
    targets: [
        .target(name: "XcodeGenKit", dependencies: [
            "ProjectSpec",
            .product(name: "JSONUtilities", package: "JSONUtilities"),
            .product(name: "XcodeProj", package: "XcodeProj"),
            .product(name: "PathKit", package: "PathKit"),
            "XcodeGenCore",
        ], resources: [
            .copy("SettingPresets")
        ]),
        .target(name: "ProjectSpec", dependencies: [
            .product(name: "JSONUtilities", package: "JSONUtilities"),
            .product(name: "XcodeProj", package: "XcodeProj"),
            .product(name: "Yams", package: "yams"),
            "XcodeGenCore",
            .product(name: "Version", package: "Version"),
        ]),
        .target(name: "XcodeGenCore", dependencies: [
            .product(name: "PathKit", package: "PathKit"),
            .product(name: "Yams", package: "yams"),
        ]),
    ]
)
