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
    #expect(app.sources.map(\.lastPathComponent).sorted() == ["ContentView.swift", "DemoApp.swift"])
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
