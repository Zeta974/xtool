import XCLIUtils
import CustomDump
import Dependencies
import Foundation
import Testing
import XPIF
import XUtils
@testable import PackLib
@testable import XToolSwiftBuild

struct SwiftPMBuildDescriberTests {
    @Test(arguments: [nil, "org.example.widget"] as [String?])
    func generatesAppAndExtensionWithSchemaSettings(extensionBundleID: String?) async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appending(path: "Assets"), withIntermediateDirectories: true)
        let absoluteResource = root.appending(path: "Shared.txt").path
        try Data().write(to: URL(filePath: absoluteResource))
        try writePlist(["UIDeviceFamily": [2], "CFBundleVersion": "42"], to: root.appending(path: "App.plist"))
        try writePlist(["NSExtension": ["NSExtensionPointIdentifier": "com.apple.widgetkit-extension"]],
                       to: root.appending(path: "Widget.plist"))
        let schema = try PackSchema(validating: .init(
            version: .v1,
            bundleID: "org.example.custom",
            product: "App",
            infoPath: "App.plist",
            entitlementsPath: "App.entitlements",
            iconPath: "Icon.png",
            resources: ["Assets", "Icon.png", absoluteResource],
            extensions: [
                .init(product: "Widget", bundleID: extensionBundleID, infoPath: "Widget.plist", resources: ["Assets"],
                      entitlementsPath: root.appending(path: "Widget.entitlements").path),
            ],
            metalSources: ["Shaders.metal"],
        ))
        let describer = describer(schema: schema, root: root)
        let description = try describer.describe(basePIF: pif(root: root, products: ["App", "Widget"]))
        let umbrellaTarget = try #require(description.workspace.projects.flatMap(\.targets).first {
            $0.id == "xtool:UMBRELLA"
        })
        guard case .aggregate(let aggregate) = umbrellaTarget else {
            Issue.record("Expected an aggregate indexing target")
            return
        }
        expectNoDifference(aggregate.common.dependencies.map(\.targetId), [
            "PACKAGE-PRODUCT:App", "PACKAGE-PRODUCT:Widget", "xtool:main-app", "xtool:extension:Widget",
        ])
        expectNoDifference(aggregate.common.buildConfigs.map(\.name), ["Debug", "Release"])
        let targets = description.workspace.projects.flatMap(\.targets)
        let app = try #require(targets.first { $0.id == "xtool:main-app" })
        let widget = try #require(targets.first { $0.id == "xtool:extension:Widget" })
        let appSettings = try #require(app.common.buildConfigs.first).settings
        let widgetSettings = try #require(widget.common.buildConfigs.first).settings
        #expect(appSettings[.PRODUCT_BUNDLE_IDENTIFIER] == "org.example.custom")
        #expect(widgetSettings[.PRODUCT_BUNDLE_IDENTIFIER] == extensionBundleID ?? "org.example.custom.Widget")
        #expect(appSettings[single: "TARGETED_DEVICE_FAMILY[sdk=iphone*]"] == "2")
        #expect(appSettings[single: "CODE_SIGN_ENTITLEMENTS"] == root.appending(path: "App.entitlements").path)
        #expect(widgetSettings[.APPLICATION_EXTENSION_API_ONLY] == "YES")
        let appPlist = try readPlist(root.appending(path: "xtool/.xtool-tmp/App-App/Info.plist"))
        #expect(appPlist["CFBundleVersion"] as? String == "42")
        #expect(appPlist["CFBundleIconFile"] as? String == "Icon")
        // The shader is compiled with the app's sources, into default.metallib.
        #expect(appSettings[single: "MTL_FAST_MATH"] == "YES")
        guard case .sources(let sources) = try #require(app.common.buildPhases.first) else {
            Issue.record("Expected a sources phase")
            return
        }
        #expect(sources.files.count == 2)
    }

    @Test func describesSwiftPackage() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("""
        // swift-tools-version:6.0
        import PackageDescription
        let package = Package(
            name: "Sample", platforms: [.iOS(.v15)],
            products: [.library(name: "Sample", targets: ["Sample"]),
                       .library(name: "DynamicHelper", type: .dynamic, targets: ["Sample"]),
                       .executable(name: "Tool", targets: ["Tool"])],
            targets: [.target(name: "Sample"), .executableTarget(name: "Tool")]
        )
        """.utf8).write(to: root.appending(path: "Package.swift"))
        try FileManager.default.createDirectory(at: root.appending(path: "Sources/Sample"), withIntermediateDirectories: true)
        try Data("public struct Sample {}".utf8).write(to: root.appending(path: "Sources/Sample/Sample.swift"))
        try FileManager.default.createDirectory(at: root.appending(path: "Sources/Tool"), withIntermediateDirectories: true)
        try Data("print(42)".utf8).write(to: root.appending(path: "Sources/Tool/main.swift"))
        try await withDependencies {
            $0.out = .liveValue
        } operation: {
            let describer = describer(schema: .default, root: root)
            let description = try await describer.describe()
            let app = try #require(description.workspace.projects.flatMap(\.targets).first { $0.id == "xtool:main-app" })
            expectNoDifference(app.common.name, "Sample-App")
        }
    }

    /// Catalogs of the app's own target and of xtool.yml go into the app; a dependency's don't.
    @Test(arguments: [false, true])
    func compilesCatalogsIntoTheApp(hasIconFile: Bool) async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let files = [
            "Package.swift": """
            // swift-tools-version:6.0
            import PackageDescription
            let package = Package(
                name: "Sample", platforms: [.iOS(.v17)],
                products: [.library(name: "Sample", targets: ["Sample"])],
                targets: [
                    .target(name: "Sample", dependencies: ["Helper"], resources: [.process("Media.xcassets")]),
                    .target(name: "Helper", resources: [.process("Helper.xcassets")]),
                ]
            )
            """,
            "Sources/Sample/Sample.swift": "public struct Sample {}",
            "Sources/Sample/Media.xcassets/Brand.appiconset/Contents.json": "{}",
            "Sources/Sample/Media.xcassets/Night.appiconset/Contents.json": "{}",
            "Sources/Helper/Helper.swift": "public struct Helper {}",
            "Sources/Helper/Helper.xcassets/AppIcon.appiconset/Contents.json": "{}",
            "Colors.xcassets/AccentColor.colorset/Contents.json": "{}",
            "Notes.txt": "",
            "Icon.png": "",
        ]
        for (path, contents) in files {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: url)
        }
        let schema = try PackSchema(validating: .init(
            version: .v1, orgID: "com.example", iconPath: hasIconFile ? "Icon.png" : nil,
            resources: ["Colors.xcassets", "Notes.txt"],
            appIcons: .init(primary: "Brand", alternates: ["Night"])
        ))
        let description = try await withDependencies {
            $0.out = .liveValue
        } operation: {
            try await describer(schema: schema, root: root).describe()
        }
        let project = try #require(description.workspace.projects.first { $0.id != "AGGREGATE" })
        let app = try #require(project.targets.first { $0.id == "xtool:main-app" })
        func names(_ files: [XPIF.BuildFile]) -> [String] {
            files.compactMap { file in
                project.mainGroup.subitems.compactMap { item -> String? in
                    guard case .file(let reference) = item, file.ref == .reference(id: reference.common.id) else { return nil }
                    return "\(URL(filePath: reference.common.path).lastPathComponent) \(reference.fileType)"
                }.first
            }
        }
        var compiled: [String] = []
        var copied: [String] = []
        for phase in app.common.buildPhases {
            if case .copyBundleResources(let resources) = phase { compiled += names(resources.files) }
            if case .copyFiles(let resources) = phase { copied += names(resources.files) }
        }
        expectNoDifference(compiled, ["Colors.xcassets folder.assetcatalog", "Media.xcassets folder.assetcatalog"])
        expectNoDifference(copied.map { $0.split(separator: " ")[0] }, hasIconFile ? ["Notes.txt", "Icon.png"] : ["Notes.txt"])
        let settings = try #require(app.common.buildConfigs.first).settings
        #expect(settings[single: "ASSETCATALOG_COMPILER_APPICON_NAME"] == (hasIconFile ? nil : "Brand"))
        #expect(settings[multiple: "ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES"] == (hasIconFile ? nil : ["Night"]))
        #expect(settings[single: "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME"] == "AccentColor")
    }

    @Test(arguments: [nil, "App"] as [String?])
    func selectsPrimaryProductAndPreservesDynamicVariant(expected: String?) async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let schema = try PackSchema(validating: .init(version: .v1, orgID: "com.example", product: expected))
        let describer = describer(schema: schema, root: root)
        var pif = pif(root: root, products: [])
        var product = XPIF.Target(id: "PACKAGE-PRODUCT:App", productType: .packageProduct,
                                  name: "App-product", productName: "App")
        let variant = XPIF.Target(id: "PACKAGE-PRODUCT:Variant", productType: .framework,
                                  name: "App-product", productName: "AppDynamic")
        product.dynamicTargetVariantId = variant.id
        // Put the variant first so explicit product selection cannot accidentally pick it.
        pif.workspace.projects[0].targets = [.target(variant), .target(product)]
        let description = try describer.describe(basePIF: pif)
        let targets = description.workspace.projects[0].targets
        expectNoDifference(Array(targets.prefix(2)), pif.workspace.projects[0].targets)
        let app = try #require(targets.first { $0.id == "xtool:main-app" })
        expectNoDifference(app.common.dependencies.map(\.targetId), [product.id])
        let umbrellaTarget = try #require(targets.first { $0.id == "xtool:UMBRELLA" })
        expectNoDifference(umbrellaTarget.common.dependencies.map(\.targetId), [product.id, app.id])

        // Separately declared dynamic libraries remain in the graph as dependencies, but
        // must not make app selection ambiguous or be selectable as apps themselves.
        let other = XPIF.Target(id: "PACKAGE-PRODUCT:Other", productType: .framework,
                                name: "Other-product", productName: "Other")
        let dylib = XPIF.Target(id: "PACKAGE-PRODUCT:Dylib", productType: .dynamicLibrary,
                                name: "Dylib-product", productName: "Dylib")
        pif.workspace.projects[0].targets.append(contentsOf: [.target(other), .target(dylib)])
        let automatic = self.describer(schema: .default, root: root)
        let descriptionWithDependencies = try automatic.describe(basePIF: pif)
        expectNoDifference(Array(descriptionWithDependencies.workspace.projects[0].targets.prefix(4)),
                           pif.workspace.projects[0].targets)
        for name in ["Other", "Dylib"] {
            let schema = try PackSchema(validating: .init(version: .v1, orgID: "com.example", product: name))
            let explicit = self.describer(schema: schema, root: root)
            #expect(throws: Console.Error.self) { try explicit.describe(basePIF: pif) }
        }
        pif.workspace.projects[0].targets = [.target(other), .target(dylib)]
        #expect(throws: Console.Error.self) { try automatic.describe(basePIF: pif) }
    }

    @Test(arguments: [0, 2])
    func rejectsMissingOrAmbiguousProducts(count: Int) async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let describer = describer(schema: .default, root: root)
        let pif = pif(root: root, products: (0..<count).map { "Product\($0)" })
        #expect(throws: Console.Error.self) { try describer.describe(basePIF: pif) }
    }

    @Test func rejectsUnknownExtensionProduct() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let schema = try PackSchema(validating: .init(
            version: .v1, orgID: "com.example", product: "App",
            extensions: [.init(product: "Missing", infoPath: "Widget.plist")]
        ))
        let describer = describer(schema: schema, root: root)
        #expect(throws: Console.Error.self) {
            try describer.describe(basePIF: pif(root: root, products: ["App"]))
        }
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "xtool").path))
    }

    @Test(arguments: [nil, "App", "Tool"] as [String?])
    func selectsLibrariesAlongsideExecutables(expected: String?) async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let schema = try PackSchema(validating: .init(version: .v1, orgID: "com.example", product: expected))
        let describer = describer(schema: schema, root: root)
        var pif = pif(root: root, products: ["App"])
        pif.workspace.projects[0].targets.append(.target(.init(
            id: "PACKAGE-PRODUCT:Tool", productType: .executable, name: "Tool-product", productName: "Tool"
        )))
        if expected == "Tool" {
            #expect(throws: Console.Error.self) { try describer.describe(basePIF: pif) }
        } else {
            let description = try describer.describe(basePIF: pif)
            let app = try #require(description.workspace.projects[0].targets.first { $0.id == "xtool:main-app" })
            expectNoDifference(app.common.name, "App-App")
        }
    }

    @Test(arguments: ["", "-linux-x86_64"])
    func relocatesPluginToolsIntoBuildArena(hostSuffix: String) {
        let root = URL(filePath: "/work/Package")
        let swiftPMProducts = "/work/Package/.build/out/Products/Debug\(hostSuffix)"
        let output = "/work/Package/.build/plugins/outputs/package/App/destination/Plugin/Generated.swift"
        var pif = pif(root: root, products: ["App"])
        pif.workspace.projects[0].targets[0].common.customTasks = [.init(
            commandLine: ["/usr/bin/sandbox-exec", "\(swiftPMProducts)/Tool", "--tool=\(swiftPMProducts)/Tool", output],
            environment: [.init("TOOL", "\(swiftPMProducts)/Tool")],
            workingDirectory: "/work/Package/.build/plugins/outputs",
            executionDescription: "Generate Generated.swift",
            // A sibling package's .build is not SwiftPM's products directory.
            inputFilePaths: ["\(swiftPMProducts)/Tool", "/work/Other/.build/out/Products/Debug/Tool"],
            outputFilePaths: [output],
            enableSandboxing: false,
            preparesForIndexing: true
        )]

        let task = pif.relocatingPluginTools().workspace.projects[0].targets[0].common.customTasks[0]

        let tool = "$(BUILD_DIR)/$(CONFIGURATION)\(hostSuffix)/Tool"
        expectNoDifference(task.commandLine, ["/usr/bin/sandbox-exec", tool, "--tool=\(tool)", output])
        expectNoDifference(task.environment, [.init("TOOL", tool)])
        expectNoDifference(task.workingDirectory, "/work/Package/.build/plugins/outputs")
        expectNoDifference(task.inputFilePaths, [tool, "/work/Other/.build/out/Products/Debug/Tool"])
        expectNoDifference(task.outputFilePaths, [output])
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func describer(schema: PackSchema, root: URL) -> SwiftPMBuildDescriber {
        SwiftPMBuildDescriber(project: .init(
            base: .init(rootDirectory: root),
            schema: schema,
            manifest: root.appending(path: "Package.swift")
        ))
    }

    private func pif(root: URL, products: [String]) -> XPIF.Container {
        var settings = XPIF.BuildSettings()
        settings[.IPHONEOS_DEPLOYMENT_TARGET] = "16.0"
        let project = XPIF.Project(
            id: "package", path: root.appending(path: "Package.swift").path, projectDir: root.path, name: "Package",
            buildConfigs: [.init(id: "debug", name: "Debug", settings: settings)],
            targets: products.map { name in
                .target(.init(id: .init("PACKAGE-PRODUCT:\(name)"), productType: .packageProduct,
                              name: "\(name)-product", productName: name))
            }
        )
        return XPIF.Container(workspace: .init(id: "workspace", name: "Package", path: root.path, projects: [project]))
    }

    private func writePlist(_ plist: [String: Any], to url: URL) throws {
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: url)
    }

    private func readPlist(_ url: URL) throws -> [String: Any] {
        try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
    }
}
