import Foundation
import Testing
@testable import PackLib
@testable import XcodeProjects

@Test func frameworksGetTheirOwnDynamicPackages() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("xtool-framework-tests-\(UUID().uuidString)")
        .resolvingSymlinksInPath()
    let files = [
        "App/App.swift": "@main struct App {}",
        "Kit/Kit.swift": "public struct Kit {}",
        "Kit/Kit.json": "{}",
        "Util/Util.swift": "struct Util {}",
        "Static/Static.swift": "struct Static {}",
    ]
    for (path, contents) in files {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }
    func url(_ path: String) -> URL { root.appendingPathComponent(path) }
    let graph = XcodeBuildGraph(
        name: "Demo",
        url: root.appendingPathComponent("Demo.xcodeproj"),
        configuration: "Debug",
        targets: [
            .init(
                name: "Demo",
                kind: .application,
                sourceRoot: root,
                settings: ["PRODUCT_BUNDLE_IDENTIFIER": "com.example.demo"],
                sources: [url("App/App.swift")],
                dependencies: ["Kit", "StaticKit"]
            ),
            .init(
                name: "Kit",
                kind: .framework,
                sourceRoot: root,
                settings: ["PRODUCT_BUNDLE_IDENTIFIER": "com.example.kit", "TARGETED_DEVICE_FAMILY": "1"],
                sources: [url("Kit/Kit.swift")],
                resources: [.init(source: url("Kit/Kit.json"), destination: "Kit.json")],
                dependencies: ["Util"]
            ),
            .init(name: "Util", kind: .staticLibrary, sourceRoot: root, sources: [url("Util/Util.swift")]),
            .init(
                name: "StaticKit",
                kind: .framework,
                sourceRoot: root,
                settings: ["MACH_O_TYPE": "staticlib"],
                sources: [url("Static/Static.swift")]
            ),
        ]
    )
    let output = root.appendingPathComponent("xtool/.xtool-xcode")
    let result = try XcodeProjectPlanner(graph: graph, outputDirectory: output, warn: { _ in })
        .generate(appTarget: graph.targets[0])

    // The app links the framework's dynamic library product from the framework's package.
    let kitPackage = output.appendingPathComponent("Libraries/kit-xtool")
    let main = try String(contentsOf: output.appendingPathComponent("Package.swift"), encoding: .utf8)
    #expect(main.contains(".package(path: \"\(kitPackage.path)\")"))
    #expect(main.contains(#".product(name: "Kit", package: "kit-xtool")"#))
    #expect(main.contains(#".product(name: "StaticKit", package: "statickit-xtool")"#))
    #expect(!main.contains("name: \"Util\""))

    let kit = try String(contentsOf: kitPackage.appendingPathComponent("Package.swift"), encoding: .utf8)
    #expect(kit.contains(#".library(name: "Kit", type: .dynamic, targets: ["Kit"])"#))
    #expect(kit.contains(#""@rpath/Kit.framework/Kit""#))
    #expect(kit.contains(#".product(name: "Util", package: "util-xtool")"#))
    #expect(FileManager.default.fileExists(atPath: kitPackage.appendingPathComponent("Sources/Kit/Kit/Kit.swift").path))

    let staticKit = try String(
        contentsOf: output.appendingPathComponent("Libraries/statickit-xtool/Package.swift"), encoding: .utf8
    )
    #expect(staticKit.contains(#".library(name: "StaticKit", targets: ["StaticKit"])"#))
    #expect(!staticKit.contains("install_name"))

    // Only the dynamic framework is embedded, with its Info.plist and resources.
    let frameworks = try #require(result.schema.frameworks)
    #expect(frameworks.map(\.product) == ["Kit"])
    #expect(frameworks[0].bundleID == "com.example.kit")
    #expect(frameworks[0].resources == [url("Kit/Kit.json").path])
    let info = try #require(
        try PropertyListSerialization.propertyList(
            from: Data(contentsOf: URL(fileURLWithPath: frameworks[0].infoPath)), format: nil
        ) as? [String: Any]
    )
    #expect(info["CFBundleExecutable"] as? String == "Kit")
    #expect(info["UIDeviceFamily"] as? [Int] == [1])
    #expect(info["CFBundleDisplayName"] == nil)

    // Scripts of a framework see its place in the app.
    let scripts = result.scripts
    let kitScripts = try #require(scripts.targets.first { $0.target.name == "Kit" })
    let app = root.appendingPathComponent("Products/Demo.app")
    let environment = scripts.environment(
        for: kitScripts,
        context: .init(sdk: nil, builtProductsDirectory: app.deletingLastPathComponent(), appBundle: app)
    )
    #expect(environment["WRAPPER_NAME"] == "Kit.framework")
    #expect(environment["TARGET_BUILD_DIR"] == app.appendingPathComponent("Frameworks").path)
    #expect(scripts.targets.map(\.target.name) == ["Util", "Kit", "StaticKit", "Demo"])
}

@Test func frameworkProductsAreBundledInFrameworksFolder() {
    let product = Plan.Product(
        type: .framework,
        product: "Kit",
        deploymentTarget: "17.0",
        bundleID: "com.example.kit",
        infoPlist: ["CFBundleExecutable": "Kit"],
        resources: [],
        iconPath: nil,
        entitlementsPath: nil
    )
    let app = URL(fileURLWithPath: "/tmp/Demo.app")
    #expect(product.directory(inApp: app).path == "/tmp/Demo.app/Frameworks/Kit.framework")
    let info = Packer.bundleInfoPlist(for: product, triple: "arm64-apple-ios")
    #expect(info["UIRequiredDeviceCapabilities"] == nil)
    #expect(info["CFBundleSupportedPlatforms"] as? [String] == ["iPhoneOS"])
}
