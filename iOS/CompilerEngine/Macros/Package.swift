// swift-tools-version: 6.1

import PackageDescription

// The macros that come with Xcode, and the server that runs them inside the compiler's own process.
// One library for all of them: it's both the server and the plugin library.
let package = Package(
    name: "XToolMacros",
    platforms: [.iOS("26.0"), .macOS(.v13)],
    products: [
        .library(name: "XToolMacros", type: .dynamic, targets: ["XToolMacros"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "604.0.0"),
        .package(url: "https://github.com/xtool-org/OpenAppleMacros.git", exact: "1.5.0"),
    ],
    targets: [
        .target(
            name: "XToolMacros",
            dependencies: [
                "ObservationMacros",
                "SwiftMacros",
                .product(name: "OpenAppleMacrosKit", package: "OpenAppleMacros"),
                .product(name: "_SwiftCompilerPluginMessageHandling", package: "swift-syntax"),
                .product(name: "_SwiftLibraryPluginProvider", package: "swift-syntax"),
            ]
        ),
        // From the Swift compiler's lib/Macros, unchanged.
        .target(name: "ObservationMacros", dependencies: macroDependencies, swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "SwiftMacros", dependencies: macroDependencies, swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)

var macroDependencies: [Target.Dependency] {
    ["SwiftSyntax", "SwiftSyntaxBuilder", "SwiftSyntaxMacros", "SwiftDiagnostics", "SwiftParser"].map {
        .product(name: $0, package: "swift-syntax")
    }
}
