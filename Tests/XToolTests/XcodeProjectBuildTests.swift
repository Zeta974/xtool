import Foundation
import Testing
@testable import PackLib
@testable import XcodeProjects

private let fixtures = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures")

// MARK: - xcconfig

@Test func xcconfigFollowsIncludesInheritanceAndConditions() throws {
    let dir = try makeTemporaryDirectory()
    try "BASE = base\nFLAGS = -one // comment\n".write(
        to: dir.appendingPathComponent("Base.xcconfig"), atomically: true, encoding: .utf8
    )
    let settings = try XCConfig.parse(
        """
        #include "Base.xcconfig"
        #include? "Missing.xcconfig"
        FLAGS = $(inherited) -two
        URL = https:/$()/example.com/path // trailing comment
        ONLY_MAC[sdk=macosx*] = mac
        ONLY_DEVICE[sdk=iphoneos*][arch=arm64] = device
        ONLY_RELEASE[config=Release] = release
        """,
        relativeTo: dir,
        configuration: "Debug"
    )
    #expect(settings == [
        "BASE": "base",
        "FLAGS": "-one -two",
        "URL": "https:/$()/example.com/path",
        "ONLY_DEVICE": "device",
    ])

    let merged = XCConfig.merge([
        ["A": "low", "B": "keep"],
        ["A": "$(inherited) high", "C[sdk=iphoneos*]": "device", "C": "plain"],
    ], configuration: "Debug")
    #expect(merged == ["A": "low high", "B": "keep", "C": "device"])
}

// MARK: - .xcodeproj

@Test func readsSynchronizedFoldersGroupsPackagesAndSchemes() throws {
    let projectURL = fixtures.appendingPathComponent("XcodeApp/Demo.xcodeproj")
    let graph = try XcodeBuildGraph(contentsOf: projectURL, configuration: "Debug")

    #expect(graph.name == "Demo")
    #expect(graph.configuration == "Debug")
    #expect(graph.xcodeVersion == "16.0")
    #expect(graph.targets.map(\.name) == ["Demo", "Widget"])

    let app = try #require(graph.target(named: "Demo"))
    #expect(app.kind == .application)
    #expect(app.sources.map(\.lastPathComponent).sorted() == ["ContentView.swift", "DemoApp.swift", "Legacy.m"])
    let legacy = try #require(app.sources.first { $0.lastPathComponent == "Legacy.m" })
    #expect(app.compilerFlags == [legacy: "-fno-objc-arc -DLEGACY=1"])
    #expect(app.headers.map(\.lastPathComponent) == ["Legacy.h"])
    #expect(Set(app.resources.map(\.destination)) == ["Assets.xcassets", "fr.lproj/Localizable.strings"])
    #expect(app.dependencies == ["Widget"])
    #expect(app.packageProducts == [.init(name: "Algorithms", package: "swift-algorithms")])
    #expect(app.scriptPhases == [.init(name: "Lint", script: "echo lint\n", stage: .afterCompile)])
    // project xcconfig < project settings < target settings, with $(inherited)
    #expect(app.settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] == "DEBUG SHARED")
    #expect(app.settings["OTHER_SWIFT_FLAGS"] == "-DDEVICE")
    #expect(app.settings["PRODUCT_BUNDLE_IDENTIFIER"] == "$(BASE_BUNDLE_ID).demo")
    #expect(app.settings["IPHONEOS_DEPLOYMENT_TARGET"] == "18.0")

    let widget = try #require(graph.target(named: "Widget"))
    #expect(widget.kind == .appExtension)
    #expect(widget.sources.map(\.lastPathComponent) == ["Widget.swift"])
    #expect(widget.linkedFrameworks == ["WidgetKit"])

    #expect(graph.packages == [.init(location: .remote(
        url: "https://github.com/apple/swift-algorithms.git",
        requirement: .upToNextMajor("1.2.0")
    ))])
    #expect(graph.schemes == [.init(name: "Demo", runTarget: "Demo", buildTargets: ["Demo"])])

    let release = try XcodeBuildGraph(contentsOf: projectURL, configuration: "Release")
    #expect(release.target(named: "Demo")?.settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] == "SHARED")
}

@Test func generatesASwiftPackageForAnXcodeApp() throws {
    let graph = try XcodeBuildGraph(
        contentsOf: fixtures.appendingPathComponent("XcodeApp/Demo.xcodeproj"),
        configuration: "Debug"
    )
    let app = try XcodeProjectPlanner.selectAppTarget(in: graph, scheme: "Demo", target: nil)
    let output = try makeTemporaryDirectory().appendingPathComponent("generated")
    let warnings = WarningLog()
    let result = try XcodeProjectPlanner(graph: graph, outputDirectory: output, warn: warnings.append)
        .generate(appTarget: app)

    #expect(result.schema.bundleID == "com.example.demo")
    #expect(result.schema.product == "Demo")
    #expect(result.schema.teamID == "ABCDE12345")
    let ext = try #require(result.schema.extensions?.first)
    #expect(ext.product == "Widget")
    #expect(ext.bundleID == "com.example.demo.widget")
    #expect(try readDictionary(ext.infoPath)["UIDeviceFamily"] as? [Int] == [1, 2])
    // Run Script phases now run instead of being skipped.
    #expect(!warnings.messages.contains { $0.contains("Lint") })
    #expect(result.scripts.targets.map(\.target.name) == ["Widget", "Demo"])

    let manifest = try String(contentsOf: output.appendingPathComponent("Package.swift"), encoding: .utf8)
    #expect(manifest.contains("name: \"Demo-xtool-build\""))
    #expect(manifest.contains(#"platforms: [.iOS("18.0")]"#))
    #expect(manifest.contains(#".package(url: "https://github.com/apple/swift-algorithms.git", from: "1.2.0")"#))
    #expect(manifest.contains(#".product(name: "Algorithms", package: "swift-algorithms")"#))
    #expect(manifest.contains(".swiftLanguageMode(.v5)"))
    #expect(manifest.contains(".swiftLanguageMode(.v6)"))
    #expect(manifest.contains(#".define("DEBUG")"#))
    #expect(manifest.contains(".defaultIsolation(MainActor.self)"))
    #expect(manifest.contains(#".enableUpcomingFeature("NonisolatedNonsendingByDefault")"#))
    #expect(manifest.contains(#".linkedFramework("WidgetKit")"#))
    #expect(manifest.contains(#""-DDEVICE""#))
    // Legacy.m has its own flags, so it gets a C target next to the Swift one.
    #expect(manifest.contains(#".library(name: "Demo", targets: ["Demo", "Demo_C"])"#))
    #expect(manifest.contains(#"name: "Demo_C""#))
    #expect(manifest.contains(#"publicHeadersPath: "xtool-public-headers""#))
    #expect(manifest.contains(#""-fno-objc-arc",\#n                    "-DLEGACY=1""#))
    let objcSources = output.appendingPathComponent("Sources/Demo_C/Demo")
    #expect(FileManager.default.fileExists(atPath: objcSources.appendingPathComponent("Legacy.m").path))
    #expect(FileManager.default.fileExists(atPath: objcSources.appendingPathComponent("Legacy.h").path))
    #expect(!FileManager.default.fileExists(atPath: objcSources.appendingPathComponent("DemoApp.swift").path))
    let headerMap = output.appendingPathComponent("Support/Clang/Demo-project-headers.hmap")
    #expect(manifest.contains(swiftLiteral(headerMap.path)))
    #expect(try HeaderMapReader(Data(contentsOf: headerMap)).lookup("legacy.h")?.hasSuffix("/Demo/Legacy.h") == true)

    let sources = output.appendingPathComponent("Sources/Demo/Demo")
    #expect(FileManager.default.fileExists(atPath: sources.appendingPathComponent("DemoApp.swift").path))
    #expect(!FileManager.default.fileExists(atPath: sources.appendingPathComponent("Excluded.swift").path))

    let info = try readDictionary(result.schema.infoPath)
    #expect(info["CFBundleIdentifier"] as? String == "com.example.demo")
    #expect(info["CFBundleExecutable"] as? String == "Demo")
    #expect(info["CFBundleDisplayName"] as? String == "Demo App")
    #expect(info["CFBundleShortVersionString"] as? String == "1.2")
    #expect(info["CFBundleVersion"] as? String == "7")
    #expect(info["Greeting"] as? String == "Demo says hi")
    #expect((info["UILaunchScreen"] as? [String: Any])?["UILaunchScreen"] is [String: Any])
    #expect(info["UIRequiresFullScreen"] as? Bool == true)
    #expect(info["UIDeviceFamily"] as? [Int] == [1, 2])
    #expect(info["UISupportedInterfaceOrientations~ipad"] as? [String] == [
        "UIInterfaceOrientationPortrait", "UIInterfaceOrientationLandscapeLeft",
    ])

    let resources = try #require(result.schema.resources)
    #expect(resources.map { URL(fileURLWithPath: $0).lastPathComponent }.sorted() == ["Assets.xcassets", "fr.lproj"])
    let staged = try #require(resources.first { $0.hasSuffix("fr.lproj") })
    #expect(FileManager.default.fileExists(atPath: staged + "/Localizable.strings"))
}

@Test func picksTheAppTarget() throws {
    let graph = XcodeBuildGraph(
        name: "Two",
        url: URL(fileURLWithPath: "/tmp/Two.xcodeproj"),
        configuration: "Debug",
        targets: [
            .init(name: "One", kind: .application, sourceRoot: URL(fileURLWithPath: "/tmp")),
            .init(name: "Two", kind: .application, sourceRoot: URL(fileURLWithPath: "/tmp")),
            .init(name: "Kit", kind: .framework, sourceRoot: URL(fileURLWithPath: "/tmp")),
        ],
        schemes: [.init(name: "Second", runTarget: "Two", buildTargets: ["Two"])]
    )
    #expect(throws: (any Error).self) { try XcodeProjectPlanner.selectAppTarget(in: graph, scheme: nil, target: nil) }
    #expect(try XcodeProjectPlanner.selectAppTarget(in: graph, scheme: "Second", target: nil).name == "Two")
    #expect(try XcodeProjectPlanner.selectAppTarget(in: graph, scheme: nil, target: "One").name == "One")
    #expect(throws: (any Error).self) { try XcodeProjectPlanner.selectAppTarget(in: graph, scheme: nil, target: "Kit") }
}

// MARK: - XcodeGen

// swiftlint:disable:next function_body_length
@Test func readsAnXcodeGenSpec() throws {
    let root = try makeTemporaryDirectory()
    let files = [
        "App/Main/MainApp.swift": "@main struct MainApp {}",
        "App/Main/Assets.xcassets/Contents.json": "{}",
        "App/Main/Localizable.xcstrings": "{}",
        "App/Main/Notes.md": "notes",
        "App/Shared/Model.swift": "struct Model {}",
        "App/Shared/Generated/Skip.swift": "",
        "App/Widgets/Widget.swift": "",
        "Configs/Base.xcconfig": "SWIFT_STRICT_CONCURRENCY = complete\n",
        "Local/Package.swift": #"let package = Package(name: "Local", products: [.library(name: "LocalKit", targets: [])])"#,
    ]
    for (path, contents) in files {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }
    let spec = """
    name: Sample
    options:
      bundleIdPrefix: com.sample
      xcodeVersion: "26.3"
      deploymentTarget:
        iOS: "17.0"
    configFiles:
      Debug: Configs/Base.xcconfig
    settings:
      base:
        API_HOST: api.sample.com
    packages:
      Local:
        path: Local
      Collections:
        url: https://github.com/apple/swift-collections
        exactVersion: 1.1.4
    targetTemplates:
      Swifty:
        settings:
          SWIFT_VERSION: "5.9"
    targets:
      Sample:
        type: application
        platform: iOS
        templates: [Swifty]
        scheme: {}
        sources:
          - App/Main
          - path: App/Shared
            excludes: ["Generated"]
        dependencies:
          - package: Local
            product: LocalKit
          - package: Collections
            products: [OrderedCollections]
          - target: SampleWidgets
        settings:
          base:
            GENERATE_INFOPLIST_FILE: YES
            INFOPLIST_KEY_UILaunchScreen_Generation: YES
            MARKETING_VERSION: "2.0"
        info:
          path: App/Main/Info.plist
          properties:
            ApiHost: $(API_HOST)
            UIBackgroundModes: [location]
            NSSupportsLiveActivities: true
        entitlements:
          path: App/Main/Sample.entitlements
          properties:
            aps-environment: development
        preBuildScripts:
          - name: Generate
            script: ./gen.sh
            shell: /bin/bash
            inputFiles: [$(SRCROOT)/in.json]
            outputFiles: [$(DERIVED_FILE_DIR)/Gen.swift]
            outputFileLists: [out.xcfilelist]
            basedOnDependencyAnalysis: false
        postBuildScripts:
          - name: Upload symbols
            script: echo
            runOnlyWhenInstalling: true
      SampleWidgets:
        type: app-extension
        platform: iOS
        sources: [App/Widgets]
        info:
          path: App/Widgets/Info.plist
          properties:
            NSExtension:
              NSExtensionPointIdentifier: com.apple.widgetkit-extension
      SampleTests:
        type: bundle.unit-test
        platform: iOS
    """
    let specURL = root.appendingPathComponent("project.yml")
    try spec.write(to: specURL, atomically: true, encoding: .utf8)

    let graph = try XcodeBuildGraph(contentsOf: specURL, configuration: "Debug")
    #expect(graph.xcodeVersion == "26.3")
    let app = try #require(graph.target(named: "Sample"))
    #expect(app.kind == .application)
    #expect(app.sources.map(\.lastPathComponent).sorted() == ["MainApp.swift", "Model.swift"])
    #expect(Set(app.resources.map(\.destination)) == ["Assets.xcassets", "Localizable.xcstrings"])
    #expect(app.settings["PRODUCT_BUNDLE_IDENTIFIER"] == "com.sample.Sample")
    #expect(app.settings["SWIFT_VERSION"] == "5.9")
    #expect(app.settings["SWIFT_STRICT_CONCURRENCY"] == "complete")
    #expect(app.settings["IPHONEOS_DEPLOYMENT_TARGET"] == "17.0")
    // XcodeGen's project presets (Xcode's template) apply to C and Objective-C.
    #expect(app.settings["CLANG_ENABLE_OBJC_ARC"] == "YES")
    #expect(app.settings["GCC_PREPROCESSOR_DEFINITIONS"] == "DEBUG=1")
    #expect(app.settings["GENERATE_INFOPLIST_FILE"] == "YES")
    #expect(app.dependencies == ["SampleWidgets"])
    #expect(app.packageProducts == [
        .init(name: "LocalKit", package: "local"),
        .init(name: "OrderedCollections", package: "swift-collections"),
    ])
    #expect(app.scriptPhases == [
        .init(
            name: "Generate",
            script: "./gen.sh",
            shellPath: "/bin/bash",
            inputPaths: ["$(SRCROOT)/in.json"],
            outputPaths: ["$(DERIVED_FILE_DIR)/Gen.swift"],
            outputFileListPaths: ["out.xcfilelist"],
            alwaysOutOfDate: true,
            stage: .beforeCompile
        ),
        .init(name: "Upload symbols", script: "echo", runOnlyForDeploymentPostprocessing: true, stage: .afterCompile),
    ])
    #expect(graph.schemes.map(\.name) == ["Sample"])
    #expect(graph.target(named: "SampleTests")?.kind == .other("bundle.unit-test"))

    let selected = try XcodeProjectPlanner.selectAppTarget(in: graph, scheme: nil, target: nil)
    let output = root.appendingPathComponent("xtool/.xtool-xcode")
    let result = try XcodeProjectPlanner(graph: graph, outputDirectory: output, warn: { _ in })
        .generate(appTarget: selected)
    #expect(result.schema.bundleID == "com.sample.Sample")
    #expect(result.schema.extensions?.map(\.bundleID) == ["com.sample.SampleWidgets"])

    let manifest = try String(contentsOf: output.appendingPathComponent("Package.swift"), encoding: .utf8)
    #expect(manifest.contains(".package(path: \"\(root.appendingPathComponent("Local").standardizedFileURL.path)\")"))
    #expect(manifest.contains(#".package(url: "https://github.com/apple/swift-collections", exact: "1.1.4")"#))
    #expect(manifest.contains(#".enableUpcomingFeature("StrictConcurrency")"#))

    let info = try readDictionary(result.schema.infoPath)
    #expect(info["ApiHost"] as? String == "api.sample.com")
    #expect(info["CFBundleShortVersionString"] as? String == "2.0")
    #expect(info["CFBundleName"] as? String == "Sample")
    #expect(info["UIBackgroundModes"] as? [String] == ["location"])
    #expect(info["NSSupportsLiveActivities"] as? Bool == true)
    #expect((info["UILaunchScreen"] as? [String: Any])?["UILaunchScreen"] is [String: Any])

    let entitlements = try readDictionary(result.schema.entitlementsPath)
    #expect(entitlements["aps-environment"] as? String == "development")
}

@Test func xcodeGenGlobs() throws {
    let regex = XcodeGenSpec.globRegex("**/*.md")
    #expect(XcodeGenSpec.matches(regex, "README.md"))
    #expect(XcodeGenSpec.matches(regex, "docs/a/b.md"))
    #expect(!XcodeGenSpec.matches(regex, "a.swift"))
    let folder = XcodeGenSpec.globRegex("Generated")
    #expect(XcodeGenSpec.matches(folder, "Generated/File.swift"))
    #expect(!XcodeGenSpec.matches(folder, "NotGenerated/File.swift"))
}

// MARK: - C and Objective-C

// swiftlint:disable:next function_body_length
@Test func splitsMixedTargetsAndMapsClangSettings() throws {
    let root = try makeTemporaryDirectory()
    let files = [
        "App/AppDelegate.swift": "",
        "App/Legacy/Bridge.h": "",
        "App/Legacy/Thing.m": "",
        "App/Legacy/Thing.h": "",
        "App/Legacy/Fast.c": "",
        "App/Engine/Engine.cpp": "",
        "App/Engine/Engine.hpp": "",
        "App/Engine/Wrapper.mm": "",
        "App/Prefix.pch": "",
        "Vendor/Lib/include/lib.h": "",
        "Vendor/Lib/include/sub/more.h": "",
        "Classic/main.m": "",
        "Classic/AppDelegate.m": "",
        "Classic/AppDelegate.h": "",
    ]
    for (path, contents) in files {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }
    let spec = """
    name: Mixed
    options:
      settingPresets: none
    targets:
      Mixed:
        type: application
        platform: iOS
        sources:
          - path: App
            excludes: ["Legacy/Fast.c"]
          - path: App/Legacy/Fast.c
            compilerFlags: ["-O3", "-ffast-math"]
        settings:
          PRODUCT_BUNDLE_IDENTIFIER: com.example.mixed
          SWIFT_OBJC_BRIDGING_HEADER: App/Legacy/Bridge.h
          SWIFT_OBJC_INTERFACE_HEADER_NAME: MixedApp-Swift.h
          CLANG_ENABLE_OBJC_ARC: YES
          CLANG_ENABLE_MODULES: YES
          CLANG_CXX_LANGUAGE_STANDARD: gnu++0x
          CLANG_CXX_LIBRARY: libc++
          GCC_C_LANGUAGE_STANDARD: gnu11
          GCC_OPTIMIZATION_LEVEL: 0
          GCC_PREPROCESSOR_DEFINITIONS: ["DEBUG=1", "$(inherited)", 'FEATURE=\\"on\\"']
          HEADER_SEARCH_PATHS: ["$(SRCROOT)/Vendor/Lib/include/**", "$(BUILT_PRODUCTS_DIR)/include"]
          GCC_PREFIX_HEADER: App/Prefix.pch
          ENABLE_STRICT_OBJC_MSGSEND: YES
      Classic:
        type: application
        platform: iOS
        sources: [Classic]
        settings:
          PRODUCT_BUNDLE_IDENTIFIER: com.example.classic
    """
    let specURL = root.appendingPathComponent("project.yml")
    try spec.write(to: specURL, atomically: true, encoding: .utf8)
    let graph = try XcodeBuildGraph(contentsOf: specURL, configuration: "Debug")

    let mixed = try #require(graph.target(named: "Mixed"))
    #expect(mixed.compilerFlags.count == 1)
    #expect(mixed.compilerFlags.values.first == "-O3 -ffast-math")
    // The project header map holds the headers of every target.
    // (Vendor isn't one of the project's source folders, so its headers aren't in it.)
    #expect(Set(mixed.headers.map(\.lastPathComponent)) == ["AppDelegate.h", "Bridge.h", "Engine.hpp", "Thing.h"])

    let output = root.appendingPathComponent("xtool/.xtool-xcode")
    let planner = XcodeProjectPlanner(graph: graph, outputDirectory: output, warn: { _ in })
    let module = try planner.module(for: mixed)
    #expect(module.targetNames == ["Mixed", "Mixed_C", "Mixed_CXX", "Mixed_C2"])
    #expect(module.clangGroups.map { $0.files.map(\.lastPathComponent).sorted() } == [
        ["Thing.m"], ["Engine.cpp", "Wrapper.mm"], ["Fast.c"],
    ])

    let cFlags = planner.clangFlags(for: module, group: module.clangGroups[0])
    #expect(cFlags.starts(with: ["-fpascal-strings", "-fasm-blocks", "-fstrict-aliasing", "-USWIFT_PACKAGE", "-UDEBUG", "-O0", "-g"]))
    #expect(!cFlags.contains("-fno-objc-arc"))
    #expect(!cFlags.contains("-fno-modules"))
    #expect(cFlags.contains("-std=gnu11"))
    #expect(cFlags.contains("-DOBJC_OLD_DISPATCH_PROTOTYPES=0"))
    #expect(cFlags.contains("-DDEBUG=1"))
    #expect(cFlags.contains(#"-DFEATURE="on""#))
    #expect(!cFlags.contains { $0.contains("BUILT_PRODUCTS_DIR") })
    let include = root.appendingPathComponent("Vendor/Lib/include").path
    #expect(cFlags.contains("-I\(include)"))
    #expect(cFlags.contains("-I\(include)/sub"))
    #expect(cFlags.contains("-include"))
    #expect(cFlags.contains("-I\(output.path)/Support/Clang/Mixed-swift-header"))

    let cxxFlags = planner.clangFlags(for: module, group: module.clangGroups[1])
    #expect(cxxFlags.contains("-std=gnu++11"))
    #expect(cxxFlags.contains("-stdlib=libc++"))
    #expect(cxxFlags.contains("-fcxx-modules"))
    #expect(!cxxFlags.contains("-std=gnu11"))
    #expect(Array(planner.clangFlags(for: module, group: module.clangGroups[2]).suffix(2)) == ["-O3", "-ffast-math"])

    let swiftSettings = planner.swiftSettings(for: module).joined()
    #expect(swiftSettings.contains(#""-import-objc-header""#))
    #expect(swiftSettings.contains(#""-Xcc",\#n                    "-DDEBUG=1""#))

    let result = try planner.generate(appTarget: mixed)
    #expect(result.schema.product == "Mixed")
    let manifest = try String(contentsOf: output.appendingPathComponent("Package.swift"), encoding: .utf8)
    #expect(manifest.contains(#".library(name: "Mixed", targets: ["Mixed", "Mixed_C", "Mixed_CXX", "Mixed_C2"])"#))
    let alias = output.appendingPathComponent("Support/Clang/Mixed-swift-header/MixedApp-Swift.h")
    #expect(try String(contentsOf: alias, encoding: .utf8) == "#import \"Mixed-Swift.h\"\n")
    // Relative includes keep working: headers sit next to the linked sources.
    #expect(FileManager.default.fileExists(atPath: output.appendingPathComponent("Sources/Mixed_C/App/Legacy/Thing.h").path))

    // An Objective-C-only app: its C target takes the module's name and links the frameworks.
    let classic = try planner.module(for: #require(graph.target(named: "Classic")))
    #expect(classic.targetNames == ["Classic"])
    let classicFlags = planner.clangFlags(for: classic, group: classic.clangGroups[0])
    #expect(classicFlags.contains("-fno-objc-arc"))
    #expect(classicFlags.contains("-fno-modules"))
    #expect(classicFlags.contains("-Os"))
    #expect(planner.swiftHeaderAliasDirectory(for: classic) == nil)
    _ = try XcodeProjectPlanner(graph: graph, outputDirectory: output, warn: { _ in })
        .generate(appTarget: #require(graph.target(named: "Classic")))
    let classicManifest = try String(contentsOf: output.appendingPathComponent("Package.swift"), encoding: .utf8)
    #expect(classicManifest.contains(#".library(name: "Classic", targets: ["Classic"])"#))
}

@Test func readsAppIconSettings() throws {
    let root = try makeTemporaryDirectory()
    let probe = fixtures.appendingPathComponent("IconVariantsProbe")
    for name in ["project.yml", "Probe"] {
        try FileManager.default.copyItem(at: probe.appendingPathComponent(name), to: root.appendingPathComponent(name))
    }
    let graph = try XcodeBuildGraph(contentsOf: root.appendingPathComponent("project.yml"), configuration: "Debug")
    let planner = XcodeProjectPlanner(graph: graph, outputDirectory: root.appendingPathComponent("xtool/.xtool-xcode"))
    let schema = try planner.generate(appTarget: #require(graph.target(named: "IconVariantsProbe"))).schema
    let icons = try #require(schema.appIcons)
    #expect(icons.primary == "AppIcon")
    #expect(icons.alternates == ["IconStar", "IconPlain"])
    #expect(icons.includeAll == false)
    #expect(icons.standalone == nil)
}

@Test func generatesNamesForAssets() throws {
    let root = try makeTemporaryDirectory()
    let probe = fixtures.appendingPathComponent("AssetNamesProbe")
    for name in ["project.yml", "Probe", "Kit"] {
        try FileManager.default.copyItem(at: probe.appendingPathComponent(name), to: root.appendingPathComponent(name))
    }
    try Data().write(to: root.appendingPathComponent("Probe/Legacy.m"))
    let graph = try XcodeBuildGraph(contentsOf: root.appendingPathComponent("project.yml"), configuration: "Debug")
    let output = root.appendingPathComponent("xtool/.xtool-xcode")
    let warnings = WarningLog()
    let planner = XcodeProjectPlanner(graph: graph, outputDirectory: output, warn: warnings.append)
    let app = try #require(graph.target(named: "AssetNamesProbe"))
    _ = try planner.generate(appTarget: app)
    #expect(!warnings.messages.contains { $0.contains("Swift names") })

    let generated = output.appendingPathComponent("Sources/AssetNamesProbe/AssetSymbolsGenerated/GeneratedAssetSymbols.swift")
    let source = try String(contentsOf: generated, encoding: .utf8)
    #expect(source.contains("static let logo = ImageResource(name: \"logo\", bundle: resourceBundle)"))
    // The target sets GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS.
    #expect(source.contains("static var brand: SwiftUI.Color { .init(.brand) }"))
    // The assets are in the app, not in a package's bundle.
    #expect(!source.contains("Bundle.module"))

    let headers = output.appendingPathComponent("Support/Clang/AssetNamesProbe-asset-symbols")
    let header = try String(contentsOf: headers.appendingPathComponent("GeneratedAssetSymbols.h"), encoding: .utf8)
    #expect(header.contains("ACBundleID AC_SWIFT_PRIVATE = @\"com.example.Hello\";"))
    let module = try planner.module(for: app)
    #expect(planner.clangFlags(for: module, group: module.clangGroups[0]).contains("-I\(headers.path)"))

    // A framework gets the names without the extensions, which are off by default.
    let kit = try planner.module(for: #require(graph.target(named: "NamesKit")))
    #expect(planner.assetSymbols(of: kit)?.generatesExtensions == false)
    #expect(planner.assetSymbolsHeaderDirectory(for: kit) == nil)
}

@Test func headerMapsFindHeadersByName() throws {
    let headers = (0..<40).map { URL(fileURLWithPath: "/project/Dir\($0 % 3)/Header\($0).h") }
        + [URL(fileURLWithPath: "/other/Header1.h")]
    let map = try HeaderMapReader(HeaderMap(headers: headers).data())
    #expect(map.lookup("Header7.h") == "/project/Dir1/Header7.h")
    #expect(map.lookup("HEADER39.H") == "/project/Dir0/Header39.h")
    // The first header with a name wins, as in Xcode.
    #expect(map.lookup("Header1.h") == "/project/Dir1/Header1.h")
    #expect(map.lookup("Missing.h") == nil)
}

@Test func clangFindsHeadersThroughTheHeaderMap() throws {
    let clang = ["/usr/bin/clang", "/usr/local/bin/clang"].first { FileManager.default.isExecutableFile(atPath: $0) }
    guard let clang else { return }
    let root = try makeTemporaryDirectory()
    let header = root.appendingPathComponent("Deep/Folder/Thing.h")
    try FileManager.default.createDirectory(at: header.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "#define THING 42\n".write(to: header, atomically: true, encoding: .utf8)
    let source = root.appendingPathComponent("main.c")
    try "#include \"Thing.h\"\nint value = THING;\n".write(to: source, atomically: true, encoding: .utf8)
    let map = root.appendingPathComponent("project.hmap")
    try HeaderMap(headers: [header]).data().write(to: map)

    let process = Process()
    process.executableURL = URL(fileURLWithPath: clang)
    process.arguments = ["-fsyntax-only", "-iquote", map.path, source.path]
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
}

/// Reads a header map the way clang does (clang/lib/Lex/HeaderMap.cpp).
private struct HeaderMapReader {
    var data: Data

    init(_ data: Data) throws {
        try #require(data.count >= 24)
        self.data = data
        try #require(u32(0) == 0x686D_6170)
        try #require(u16(4) == 1)
    }

    func u16(_ offset: Int) -> UInt16 {
        UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
    }

    func u32(_ offset: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(data[offset + $1]) << (8 * $1) }
    }

    func string(_ offset: UInt32) -> String {
        let start = Int(u32(8)) + Int(offset)
        let end = data[start...].firstIndex(of: 0) ?? data.endIndex
        return String(decoding: data[start..<end], as: UTF8.self)
    }

    func lookup(_ name: String) -> String? {
        let buckets = Int(u32(16))
        var index = Int(HeaderMap.hash(name)) & (buckets - 1)
        for _ in 0..<buckets {
            let base = 24 + 12 * index
            let key = u32(base)
            if key == 0 { return nil }
            if string(key).lowercased() == name.lowercased() {
                return string(u32(base + 4)) + string(u32(base + 8))
            }
            index = (index + 1) & (buckets - 1)
        }
        return nil
    }
}

private func swiftLiteral(_ string: String) -> String {
    XcodeProjectPlanner.literal(string)
}

// MARK: - Helpers

private final class WarningLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    var messages: [String] { lock.withLock { storage } }

    func append(_ message: String) {
        lock.withLock { storage.append(message) }
    }
}

private func readDictionary(_ path: String?) throws -> [String: Any] {
    let path = try #require(path)
    let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: URL(fileURLWithPath: path)), format: nil)
    return try #require(plist as? [String: Any])
}

private func makeTemporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("xtool-xcode-tests-\(UUID().uuidString)")
        .resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
