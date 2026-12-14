import Foundation
import XcodeProjects
import XUtils

/// Builds Xcode projects with xtool's SwiftPM-based pipeline.
///
/// An app target of an Xcode project (with the extensions it embeds and the frameworks it
/// links) is turned into a generated Swift package: one library target per Xcode target, whose
/// sources are symlinks to the project's files, with the target's packages, Swift settings
/// and linked frameworks. It comes with the equivalent of an `xtool.yml` (bundle IDs, Info.plists
/// built from the target's build settings, entitlements and resources), so `Planner` and
/// `Packer` build, bundle and sign it like any xtool project.
public struct XcodeProjectPlanner: Sendable {
    public var graph: XcodeBuildGraph
    /// Where the Swift package is generated. Its `.build` and `Package.resolved` are kept
    /// between runs; everything else is rewritten.
    public var outputDirectory: URL
    public var warn: @Sendable (String) -> Void

    public init(
        graph: XcodeBuildGraph,
        outputDirectory: URL,
        warn: (@Sendable (String) -> Void)? = nil
    ) {
        self.graph = graph
        self.outputDirectory = outputDirectory.standardizedFileURL
        self.warn = warn ?? { stderrPrint("warning: \($0)") }
    }

    public struct Result: Sendable {
        /// The generated Swift package.
        public var packageDirectory: URL
        /// The xtool.yml-equivalent configuration for the package.
        public var schema: PackSchema
        /// The Xcode target being built.
        public var appTarget: String
        /// The targets' Run Script phases.
        public var scripts: XcodeBuildScripts
        /// Where the built app goes (`BUILT_PRODUCTS_DIR`), relative to which `Packer` puts
        /// it when run in `packageDirectory`.
        public var builtProductsDirectory: URL
    }

    /// Picks the app target to build: the one a scheme runs, a target named explicitly, or
    /// the project's only application target.
    public static func selectAppTarget(
        in graph: XcodeBuildGraph,
        scheme schemeName: String?,
        target targetName: String?
    ) throws -> XcodeBuildGraph.Target {
        let apps = graph.targets.filter { $0.kind == .application }
        if let targetName {
            guard let target = graph.target(named: targetName) else {
                throw StringError("""
                \(graph.url.lastPathComponent) has no target named '\(targetName)'. \
                Targets: \(graph.targets.map(\.name).joined(separator: ", ")).
                """)
            }
            guard target.kind == .application else {
                throw StringError("Target '\(targetName)' is not an iOS app, so it can't be built and installed on its own.")
            }
            return target
        }
        if let schemeName {
            guard let scheme = graph.schemes.first(where: { $0.name == schemeName }) else {
                throw StringError("""
                \(graph.url.lastPathComponent) has no shared scheme named '\(schemeName)'. \
                Schemes: \(graph.schemes.map(\.name).joined(separator: ", ")). \
                You can also pick a target with --target.
                """)
            }
            let candidates = [scheme.runTarget].compactMap { $0 } + scheme.buildTargets
            guard let app = candidates.lazy.compactMap({ graph.target(named: $0) }).first(where: { $0.kind == .application })
            else {
                throw StringError("Scheme '\(schemeName)' doesn't build an iOS app.")
            }
            return app
        }
        switch apps.count {
        case 0:
            throw StringError("\(graph.url.lastPathComponent) has no iOS app target.")
        case 1:
            return apps[0]
        default:
            throw StringError("""
            \(graph.url.lastPathComponent) has several app targets (\(apps.map(\.name).joined(separator: ", "))). \
            Pick one with --target or --scheme.
            """)
        }
    }

    public func generate(appTarget app: XcodeBuildGraph.Target) throws -> Result { // swiftlint:disable:this function_body_length
        for warning in graph.warnings { warn(warning) }

        // The app, the extensions it embeds and the frameworks/libraries they all use.
        var extensions: [XcodeBuildGraph.Target] = []
        var libraries: [XcodeBuildGraph.Target] = []
        var visited: Set<String> = [app.name]
        func collect(_ target: XcodeBuildGraph.Target, embedsExtensions: Bool) {
            for name in target.dependencies where visited.insert(name).inserted {
                guard let dependency = graph.target(named: name) else {
                    warn("Target '\(target.name)' depends on '\(name)', which isn't in the project; skipping it.")
                    continue
                }
                switch dependency.kind {
                case .appExtension where embedsExtensions:
                    extensions.append(dependency)
                    collect(dependency, embedsExtensions: false)
                case .framework, .staticLibrary:
                    libraries.append(dependency)
                    collect(dependency, embedsExtensions: false)
                default:
                    warn("Skipping '\(name)' (\(dependency.kind)): only app extensions and frameworks are built with the app.")
                }
            }
        }
        collect(app, embedsExtensions: true)

        let modules = try ([app] + extensions + libraries).map(module(for:))
        let scripts = buildScripts(for: modules)
        let scriptContext = XcodeBuildScripts.Context(sdk: nil, builtProductsDirectory: builtProductsDirectory)
        var seenNames: [String: String] = [:]
        for module in modules {
            if let other = seenNames.updateValue(module.target.name, forKey: module.name) {
                throw StringError("Targets '\(other)' and '\(module.target.name)' have the same module name '\(module.name)'.")
            }
        }

        let fileManager = FileManager.default
        try fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        for generated in ["Sources", "Support", "Libraries", "Package.swift"] {
            try? fileManager.removeItem(at: outputDirectory.appendingPathComponent(generated))
        }
        try fileManager.createDirectory(at: supportDirectory, withIntermediateDirectories: true)

        // Files that scripts before Compile Sources generate may not exist yet.
        var generated: [String: Set<String>] = [:]
        for target in scripts.targets {
            generated[target.target.name] = Set(
                scripts.declaredOutputs(of: target, stage: .beforeCompile, context: scriptContext).map(\.path)
            )
        }
        let appModule = modules[0]
        let extensionModules = Array(modules.dropFirst().filter { $0.target.kind == .appExtension })
        let libraryModules = modules.filter { $0.target.kind == .framework || $0.target.kind == .staticLibrary }
        for module in libraryModules where !module.isDynamicFramework && !module.target.resources.isEmpty {
            warn("Resources of static library '\(module.target.name)' aren't bundled; only its code is linked into the app.")
        }

        // Like Xcode, each framework is its own dynamic library, embedded in the app as
        // `Frameworks/<Name>.framework`. A target can only link a dynamic library product of
        // another package, so every library target gets a package of its own.
        let libraryPackages = Dictionary(
            libraryModules.map { ($0.target.name, libraryPackageDirectory(for: $0)) },
            uniquingKeysWith: { first, _ in first }
        )
        for module in [appModule] + extensionModules {
            try writeSources(
                of: module,
                into: sourcesDirectory.appendingPathComponent(module.name),
                generated: generated[module.target.name] ?? []
            )
        }
        for module in libraryModules {
            let directory = libraryPackages[module.target.name]!
            try writeSources(
                of: module,
                into: directory.appendingPathComponent("Sources/\(module.name)"),
                generated: generated[module.target.name] ?? []
            )
            try Data(packageManifest(
                name: directory.lastPathComponent,
                deploymentTarget: module.settings["IPHONEOS_DEPLOYMENT_TARGET"] ?? "16.0",
                modules: [module],
                products: [module.isDynamicFramework
                    ? ".library(name: \(Self.literal(module.name)), type: .dynamic, targets: [\(Self.literal(module.name))])"
                    : ".library(name: \(Self.literal(module.name)), targets: [\(Self.literal(module.name))])"],
                all: modules,
                libraryPackages: libraryPackages
            ).utf8).write(to: directory.appendingPathComponent("Package.swift"))
        }

        try Data(packageManifest(
            name: Self.packageName(for: graph),
            deploymentTarget: appModule.settings["IPHONEOS_DEPLOYMENT_TARGET"] ?? "16.0",
            modules: [appModule] + extensionModules,
            products: ([appModule] + extensionModules).map {
                ".library(name: \(Self.literal($0.name)), targets: [\(Self.literal($0.name))])"
            },
            all: modules,
            libraryPackages: libraryPackages
        ).utf8).write(to: outputDirectory.appendingPathComponent("Package.swift"))
        try seedPackageResolved()

        var frameworkSchemas: [PackSchemaBase.Framework] = []
        for module in libraryModules where module.isDynamicFramework {
            frameworkSchemas.append(PackSchemaBase.Framework(
                product: module.name,
                bundleID: module.bundleID,
                infoPath: try writeInfoPlist(for: module),
                resources: try resources(of: module, generated: generated[module.target.name] ?? []),
                metalSources: metalSources(of: module),
                metalFlags: metalFlags(of: module)
            ))
        }

        let appInfo = try writeInfoPlist(for: appModule)
        var extensionSchemas: [PackSchemaBase.Extension] = []
        for module in extensionModules {
            extensionSchemas.append(PackSchemaBase.Extension(
                product: module.name,
                bundleID: module.bundleID,
                infoPath: try writeInfoPlist(for: module),
                resources: try resources(of: module, generated: generated[module.target.name] ?? []),
                entitlementsPath: try writeEntitlements(for: module),
                metalSources: metalSources(of: module),
                metalFlags: metalFlags(of: module)
            ))
        }

        let base = PackSchemaBase(
            version: .v1,
            bundleID: appModule.bundleID,
            product: appModule.name,
            infoPath: appInfo,
            entitlementsPath: try writeEntitlements(for: appModule),
            resources: try resources(of: appModule, generated: generated[appModule.target.name] ?? []),
            extensions: extensionSchemas.isEmpty ? nil : extensionSchemas,
            frameworks: frameworkSchemas.isEmpty ? nil : frameworkSchemas,
            metalSources: metalSources(of: appModule),
            metalFlags: metalFlags(of: appModule),
            skipLSP: true,
            teamID: appModule.settings["DEVELOPMENT_TEAM"].flatMap { $0.isEmpty ? nil : $0 }
        )
        return Result(
            packageDirectory: outputDirectory,
            schema: try PackSchema(validating: base),
            appTarget: app.name,
            scripts: scripts,
            builtProductsDirectory: builtProductsDirectory
        )
    }

    /// The package a library target is built in, `Libraries/<module>-xtool`.
    func libraryPackageDirectory(for module: Module) -> URL {
        outputDirectory.appendingPathComponent("Libraries/\(module.name.lowercased())-xtool", isDirectory: true)
    }

    /// Where `Packer`, run in the generated package, leaves the app.
    var builtProductsDirectory: URL {
        outputDirectory.appendingPathComponent("xtool", isDirectory: true)
    }

    /// The modules' scripts, in build order: a target after the targets it depends on.
    func buildScripts(for modules: [Module]) -> XcodeBuildScripts {
        let byName = Dictionary(modules.map { ($0.target.name, $0) }, uniquingKeysWith: { first, _ in first })
        var ordered: [Module] = []
        var visited: Set<String> = []
        func visit(_ module: Module) {
            guard visited.insert(module.target.name).inserted else { return }
            for dependency in module.target.dependencies {
                if let other = byName[dependency] { visit(other) }
            }
            ordered.append(module)
        }
        modules.forEach(visit)
        return XcodeBuildScripts(
            targets: ordered.map {
                XcodeBuildScripts.TargetScripts(target: $0.target, moduleName: $0.name, settings: $0.settings)
            },
            projectName: graph.name,
            configuration: graph.configuration,
            intermediatesDirectory: outputDirectory.appendingPathComponent("Intermediates", isDirectory: true),
            log: { stderrPrint($0) },
            warn: warn
        )
    }

    /// The generated package's name. It must differ from the name of every package the
    /// project uses: SwiftPM treats a dependency with the root package's name as an override
    /// of the root (XcodeGen projects often use their own repository as a local package).
    static func packageName(for graph: XcodeBuildGraph) -> String {
        "\(graph.name)-xtool-build"
    }

    /// The entitlements file a target is signed with (`CODE_SIGN_ENTITLEMENTS`, with build
    /// settings expanded), if it has one.
    public func entitlementsFile(of target: XcodeBuildGraph.Target) throws -> URL? {
        try module(for: target).path("CODE_SIGN_ENTITLEMENTS")
    }

    // MARK: - Modules

    struct Module {
        var target: XcodeBuildGraph.Target
        /// Swift module (and SwiftPM target/product) name.
        var name: String
        /// Fully expanded build settings.
        var settings: [String: String]

        var bundleID: String {
            settings["PRODUCT_BUNDLE_IDENTIFIER"] ?? "com.example.\(name)"
        }

        /// A framework that's linked dynamically and embedded, unless it's built as a static
        /// library (`MACH_O_TYPE = staticlib`).
        var isDynamicFramework: Bool {
            target.kind == .framework && settings["MACH_O_TYPE"] != "staticlib"
        }

        func path(_ setting: String) -> URL? {
            guard let value = settings[setting], !value.isEmpty else { return nil }
            return URL(fileURLWithPath: value, relativeTo: target.sourceRoot).standardizedFileURL
        }
    }

    func module(for target: XcodeBuildGraph.Target) throws -> Module {
        let root = target.sourceRoot.path
        let (packageType, wrapper) = switch target.kind {
        case .application: ("APPL", "app")
        case .appExtension: ("XPC!", "appex")
        default: ("FMWK", "framework")
        }
        var settings: [String: String] = [
            "TARGET_NAME": target.name,
            "PROJECT_NAME": graph.name,
            "SRCROOT": root,
            "SOURCE_ROOT": root,
            "PROJECT_DIR": root,
            "PROJECT_FILE_PATH": graph.url.path,
            "CONFIGURATION": graph.configuration,
            "PLATFORM_NAME": "iphoneos",
            "SDK_NAME": "iphoneos",
            "SDKROOT": "iphoneos",
            "EFFECTIVE_PLATFORM_NAME": "-iphoneos",
            "DEVELOPMENT_LANGUAGE": "en",
            "PRODUCT_NAME": "$(TARGET_NAME)",
            "PRODUCT_MODULE_NAME": "$(PRODUCT_NAME:c99extidentifier)",
            "PRODUCT_BUNDLE_PACKAGE_TYPE": packageType,
            "WRAPPER_EXTENSION": wrapper,
            "IPHONEOS_DEPLOYMENT_TARGET": "16.0",
            "TARGETED_DEVICE_FAMILY": "1,2",
        ]
        settings.merge(target.settings, uniquingKeysWith: { $1 })
        settings = Self.expand(settings)

        let name = Self.identifier(settings["PRODUCT_MODULE_NAME"] ?? target.name)
        // The executable is named after the module, as SwiftPM builds it.
        settings["EXECUTABLE_NAME"] = name
        settings["FULL_PRODUCT_NAME"] = "\(settings["PRODUCT_NAME"] ?? name).\(wrapper)"
        if settings["PRODUCT_BUNDLE_IDENTIFIER"]?.isEmpty ?? true {
            warn("Target '\(target.name)' has no PRODUCT_BUNDLE_IDENTIFIER; using com.example.\(name).")
            settings["PRODUCT_BUNDLE_IDENTIFIER"] = "com.example.\(name)"
        }
        return Module(target: target, name: name, settings: settings)
    }

    /// Expands references between settings, e.g. `$(PRODUCT_NAME:c99extidentifier)` where
    /// `PRODUCT_NAME` is `$(TARGET_NAME)`. A referenced setting is expanded before modifiers
    /// apply to it. Unknown settings are left as they are; `$()` expands to nothing.
    static func expand(_ settings: [String: String]) -> [String: String] {
        var resolved: [String: String] = ["": ""]
        var visiting: Set<String> = []
        func resolve(_ key: String) -> String? {
            if let value = resolved[key] { return value }
            guard let raw = settings[key] else { return nil }
            guard visiting.insert(key).inserted else { return raw }
            defer { visiting.remove(key) }
            var lookup: [String: String] = ["": ""]
            for name in referencedSettings(in: raw) {
                lookup[name] = resolve(name)
            }
            let value = InfoPlistVariables.expand(string: raw, settings: lookup)
            resolved[key] = value
            return value
        }
        for key in settings.keys {
            _ = resolve(key)
        }
        return resolved
    }

    /// Names of the settings that `$(NAME)`, `${NAME}` or `$(NAME:modifier)` refer to.
    static func referencedSettings(in value: String) -> [String] {
        var names: [String] = []
        var rest = Substring(value)
        while let dollar = rest.firstIndex(of: "$") {
            let open = rest.index(after: dollar)
            guard open < rest.endIndex, let close: Character = ["(": ")", "{": "}"][rest[open]],
                  let end = rest[open...].firstIndex(of: close)
            else {
                rest = rest[open...]
                continue
            }
            let reference = rest[rest.index(after: open)..<end]
            names.append(String(reference.prefix { $0 != ":" }))
            rest = rest[rest.index(after: end)...]
        }
        return names
    }

    static func identifier(_ string: String) -> String {
        var result = String(string.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") ? $0 : "_" })
        if result.first?.isNumber ?? true { result = "_" + result }
        return result
    }

    private var sourcesDirectory: URL { outputDirectory.appendingPathComponent("Sources") }
    private var supportDirectory: URL { outputDirectory.appendingPathComponent("Support") }

    /// Links the target's Swift files into `directory`, keeping their paths relative to
    /// the project so files with the same name in different folders don't collide.
    /// Files in `generated` (made by build scripts) are linked even if they don't exist yet.
    private func writeSources(of module: Module, into directory: URL, generated generatedPaths: Set<String> = []) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var skipped: [String: [String]] = [:]
        var swiftFiles = 0
        for source in module.target.sources {
            guard source.pathExtension == "swift" else {
                // Shaders of bundles are compiled after the build (see metalSources(of:)).
                if source.pathExtension == "metal" && (module.target.kind != .staticLibrary && module.target.kind != .framework
                    || module.isDynamicFramework) { continue }
                skipped[source.pathExtension, default: []].append(source.lastPathComponent)
                continue
            }
            guard FileManager.default.fileExists(atPath: source.path)
                    || generatedPaths.contains(source.standardizedFileURL.path) else {
                warn("Source file \(source.path) of '\(module.target.name)' doesn't exist; skipping it.")
                continue
            }
            var relative = Self.relativePath(of: source, in: module.target.sourceRoot)
                ?? "External/\(source.lastPathComponent)"
            if relative.hasPrefix("xtool/") { continue }
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent(relative).path) {
                relative = "Duplicates/\(swiftFiles)/\(source.lastPathComponent)"
            }
            let link = directory.appendingPathComponent(relative)
            try FileManager.default.createDirectory(
                at: link.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
            swiftFiles += 1
        }
        swiftFiles += try writeCoreDataClasses(of: module, into: directory.appendingPathComponent("CoreDataGenerated"))
        for (ext, files) in skipped.sorted(by: { $0.key < $1.key }) {
            let reason = switch ext {
            case "metal": "shaders of static libraries aren't compiled"
            case "m", "mm", "c", "cc", "cpp", "cxx": "mixing C or Objective-C with Swift in a target isn't supported yet"
            default: "xtool can't compile .\(ext) files"
            }
            warn("Skipping \(files.count) .\(ext) file(s) of '\(module.target.name)' (\(reason)): \(Self.list(files)).")
        }
        guard swiftFiles > 0 else {
            throw StringError("""
            Target '\(module.target.name)' has no Swift sources. xtool builds Swift targets of Xcode projects; \
            Objective-C-only targets aren't supported yet.
            """)
        }
    }

    /// Writes the classes Xcode generates for the entities of the target's Core Data models
    /// (codegen "Class Definition" and "Category/Extension"). Returns the number of files.
    private func writeCoreDataClasses(of module: Module, into directory: URL) throws -> Int {
        var count = 0
        for resource in module.target.resources {
            let url = resource.source
            let model: CoreDataModel
            let modelName = url.deletingPathExtension().lastPathComponent
            do {
                switch url.pathExtension.lowercased() {
                case "xcdatamodeld":
                    let bundle = try CoreDataModelBundle(url: url)
                    model = try bundle.model(bundle.currentVersion)
                case "xcdatamodel":
                    model = try CoreDataModel(contentsOf: url)
                default:
                    continue
                }
            } catch {
                warn("Can't read the Core Data model \(url.lastPathComponent) of '\(module.target.name)': \(error)")
                continue
            }
            let files = CoreDataCodegen(model: model, modelName: modelName).files()
            guard !files.isEmpty else { continue }
            if let language = model.attributes["sourceLanguage"], language != "Swift" {
                warn("""
                \(url.lastPathComponent) of '\(module.target.name)' generates \(language) classes, which xtool \
                can't build; generating Swift classes instead.
                """)
            }
            let modelDirectory = directory.appendingPathComponent(modelName)
            try FileManager.default.createDirectory(at: modelDirectory, withIntermediateDirectories: true)
            for file in files {
                try Data(file.contents.utf8).write(to: modelDirectory.appendingPathComponent(file.name))
                count += 1
            }
        }
        return count
    }

    static func relativePath(of url: URL, in directory: URL) -> String? {
        let base = directory.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(base + "/") else { return nil }
        return String(path.dropFirst(base.count + 1))
    }

    private static func list(_ names: [String]) -> String {
        names.count <= 5 ? names.joined(separator: ", ") : names.prefix(5).joined(separator: ", ") + ", ..."
    }

}

// MARK: - Package.swift

extension XcodeProjectPlanner {

    /// A package holding `modules`. Dependencies on library targets go to their own
    /// packages (`libraryPackages`, by target name).
    private func packageManifest( // swiftlint:disable:this cyclomatic_complexity
        name: String,
        deploymentTarget: String,
        modules: [Module],
        products productLines: [String],
        all allModules: [Module],
        libraryPackages: [String: URL]
    ) throws -> String {
        var libraryDependencies: [URL] = []
        var usedPackages: [XcodeBuildGraph.SwiftPackage] = []
        func package(for product: XcodeBuildGraph.PackageProduct, of module: Module) throws -> XcodeBuildGraph.SwiftPackage {
            let candidates = graph.packages.filter { $0.identity == product.package }
            if let package = candidates.first ?? (graph.packages.count == 1 ? graph.packages.first : nil) {
                if !usedPackages.contains(package) { usedPackages.append(package) }
                return package
            }
            throw StringError("""
            Target '\(module.target.name)' uses the package product '\(product.name)', but xtool couldn't tell \
            which of the project's packages provides it.
            """)
        }

        var targets: [String] = []
        for module in modules {
            var dependencies: [String] = []
            for name in module.target.dependencies {
                guard let directory = libraryPackages[name],
                      let library = allModules.first(where: { $0.target.name == name })
                else { continue }
                if !libraryDependencies.contains(directory) { libraryDependencies.append(directory) }
                dependencies.append(
                    ".product(name: \(Self.literal(library.name)), package: \(Self.literal(directory.lastPathComponent)))"
                )
            }
            for product in module.target.packageProducts {
                let package = try package(for: product, of: module)
                dependencies.append(".product(name: \(Self.literal(product.name)), package: \(Self.literal(package.identity)))")
            }
            let swiftSettings = swiftSettings(for: module)
            var linkerSettings = module.target.linkedFrameworks.map { ".linkedFramework(\(Self.literal($0)))" }
            if module.isDynamicFramework {
                // Xcode's install name and runpath search paths for an iOS framework.
                let flags = [
                    "-Xlinker", "-install_name", "-Xlinker", "@rpath/\(module.name).framework/\(module.name)",
                    "-Xlinker", "-rpath", "-Xlinker", "@executable_path/Frameworks",
                    "-Xlinker", "-rpath", "-Xlinker", "@loader_path/Frameworks",
                ]
                linkerSettings.append(".unsafeFlags(\(Self.array(flags.map(Self.literal), indent: 16)))")
            }
            var arguments = [
                "name: \(Self.literal(module.name))",
                "dependencies: \(Self.array(dependencies, indent: 12))",
                "path: \(Self.literal("Sources/\(module.name)"))",
            ]
            if !swiftSettings.isEmpty {
                arguments.append("swiftSettings: \(Self.array(swiftSettings, indent: 12))")
            }
            if !linkerSettings.isEmpty {
                arguments.append("linkerSettings: \(Self.array(linkerSettings, indent: 12))")
            }
            targets.append(".target(\n            \(arguments.joined(separator: ",\n            "))\n        )")
        }

        var dependencyLines = libraryDependencies.map { ".package(path: \(Self.literal($0.path)))" }
        dependencyLines += usedPackages.map { package in
            switch package.location {
            case .local(let url):
                return ".package(path: \(Self.literal(url.path)))"
            case .remote(let url, let requirement):
                let requirementCode = switch requirement {
                case .upToNextMajor(let version): "from: \(Self.literal(version))"
                case .upToNextMinor(let version): ".upToNextMinor(from: \(Self.literal(version)))"
                case .exact(let version): "exact: \(Self.literal(version))"
                case .range(let from, let to): "\(Self.literal(from))..<\(Self.literal(to))"
                case .branch(let branch): "branch: \(Self.literal(branch))"
                case .revision(let revision): "revision: \(Self.literal(revision))"
                }
                return ".package(url: \(Self.literal(url)), \(requirementCode))"
            }
        }

        return """
        // swift-tools-version: 6.2
        // Generated by xtool from \(graph.url.lastPathComponent) (\(graph.configuration)). \
        Rewritten on every build: edit the Xcode project instead.
        import PackageDescription

        let package = Package(
            name: \(Self.literal(name)),
            platforms: [.iOS(\(Self.literal(deploymentTarget)))],
            products: \(Self.array(productLines, indent: 4)),
            dependencies: \(Self.array(dependencyLines, indent: 4)),
            targets: \(Self.array(targets, indent: 4))
        )

        """
    }

    func swiftSettings(for module: Module) -> [String] {
        let settings = module.settings
        var result: [String] = []
        let version = settings["SWIFT_VERSION"] ?? "5.0"
        let swift6 = version.hasPrefix("6")
        let mode = swift6 ? ".v6" : version.hasPrefix("4.2") ? ".v4_2" : version.hasPrefix("4") ? ".v4" : ".v5"
        result.append(".swiftLanguageMode(\(mode))")

        for condition in Self.words(settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] ?? "")
        where condition == Self.identifier(condition) {
            result.append(".define(\(Self.literal(condition)))")
        }

        if settings["SWIFT_DEFAULT_ACTOR_ISOLATION"] == "MainActor" {
            result.append(".defaultIsolation(MainActor.self)")
        }

        var upcoming: [String] = []
        if settings["SWIFT_APPROACHABLE_CONCURRENCY"] == "YES" {
            upcoming += ["NonisolatedNonsendingByDefault", "InferIsolatedConformances"]
            if !swift6 {
                upcoming += ["DisableOutwardActorInference", "GlobalActorIsolatedTypesUsability", "InferSendableFromCaptures"]
            }
        }
        if !swift6, settings["SWIFT_STRICT_CONCURRENCY"] == "complete" {
            upcoming.append("StrictConcurrency")
        }
        let renamed = [
            "DISABLE_OUTWARD_ACTOR_ISOLATION": "DisableOutwardActorInference",
            "IMPORT_OBJC_FORWARD_DECLS": "ImportObjcForwardDeclarations",
        ]
        for (key, value) in settings.sorted(by: { $0.key < $1.key })
        where key.hasPrefix("SWIFT_UPCOMING_FEATURE_") && value == "YES" {
            let feature = String(key.dropFirst("SWIFT_UPCOMING_FEATURE_".count))
            upcoming.append(renamed[feature] ?? feature.split(separator: "_").map {
                $0.prefix(1) + $0.dropFirst().lowercased()
            }.joined())
        }
        var seen: Set<String> = []
        for feature in upcoming where seen.insert(feature).inserted {
            result.append(".enableUpcomingFeature(\(Self.literal(feature)))")
        }

        var flags = Self.words(settings["OTHER_SWIFT_FLAGS"] ?? "")
        if let header = module.path("SWIFT_OBJC_BRIDGING_HEADER") {
            flags += ["-import-objc-header", header.path]
        }
        if !flags.isEmpty {
            result.append(".unsafeFlags(\(Self.array(flags.map(Self.literal), indent: 16)))")
        }
        return result
    }

    /// Splits a build setting into words, honoring quotes.
    static func words(_ value: String) -> [String] {
        var words: [String] = []
        var current = ""
        var quote: Character?
        var inWord = false
        for char in value {
            if let open = quote {
                if char == open { quote = nil } else { current.append(char) }
            } else if char == "\"" || char == "'" {
                quote = char
                inWord = true
            } else if char.isWhitespace {
                if inWord { words.append(current) }
                current = ""
                inWord = false
            } else {
                current.append(char)
                inWord = true
            }
        }
        if inWord { words.append(current) }
        return words
    }

    static func literal(_ string: String) -> String {
        "\"" + string
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n") + "\""
    }

    private static func array(_ items: [String], indent: Int) -> String {
        guard !items.isEmpty else { return "[]" }
        let pad = String(repeating: " ", count: indent + 4)
        let close = String(repeating: " ", count: indent)
        return "[\n" + items.map { pad + $0 + ",\n" }.joined() + close + "]"
    }

    /// SwiftPM uses the package's own `Package.resolved`. Start from the project's, so the
    /// versions Xcode pinned are the ones built.
    private func seedPackageResolved() throws {
        let destination = outputDirectory.appendingPathComponent("Package.resolved")
        let source = graph.packageResolved ?? graph.packages.lazy.compactMap { package -> URL? in
            guard case .local(let url) = package.location else { return nil }
            let resolved = url.appendingPathComponent("Package.resolved")
            return FileManager.default.fileExists(atPath: resolved.path) ? resolved : nil
        }.first
        guard let source else { return }
        let fileManager = FileManager.default
        if graph.packageResolved == nil && fileManager.fileExists(atPath: destination.path) {
            // A local package's pins are only a starting point; keep what SwiftPM resolved since.
            return
        }
        try? fileManager.removeItem(at: destination)
        try fileManager.copyItem(at: source, to: destination)
    }

}

// MARK: - Info.plist, entitlements, resources

extension XcodeProjectPlanner {

    // swiftlint:disable:next cyclomatic_complexity
    func infoPlist(for module: Module) throws -> [String: any Sendable] {
        let settings = module.settings
        var plist: [String: any Sendable] = [:]

        if settings["GENERATE_INFOPLIST_FILE"] == "YES" {
            for (key, value) in settings where key.hasPrefix("INFOPLIST_KEY_") {
                var name = String(key.dropFirst("INFOPLIST_KEY_".count))
                if name.hasSuffix("_Generation") {
                    guard value == "YES" else { continue }
                    switch name.dropLast("_Generation".count) {
                    case "UILaunchScreen":
                        // Xcode writes the generated launch screen nested in itself.
                        plist["UILaunchScreen"] = ["UILaunchScreen": [String: any Sendable]()]
                    case "UIApplicationSceneManifest":
                        plist["UIApplicationSceneManifest"] = ["UIApplicationSupportsMultipleScenes": true]
                    case "UIApplicationSupportsIndirectInputEvents":
                        plist["UIApplicationSupportsIndirectInputEvents"] = true
                    default:
                        break
                    }
                    continue
                }
                for (suffix, replacement) in [("_iPad", "~ipad"), ("_iPhone", "~iphone")] where name.hasSuffix(suffix) {
                    name = String(name.dropLast(suffix.count)) + replacement
                }
                if name.hasPrefix("UISupportedInterfaceOrientations") || name == "UIRequiredDeviceCapabilities" {
                    plist[name] = Self.words(value)
                } else if value == "YES" || value == "NO" {
                    plist[name] = value == "YES"
                } else {
                    plist[name] = value
                }
            }
            if let version = settings["MARKETING_VERSION"] { plist["CFBundleShortVersionString"] = version }
            if let build = settings["CURRENT_PROJECT_VERSION"] { plist["CFBundleVersion"] = build }
        }

        if let file = module.path("INFOPLIST_FILE") {
            // XcodeGen writes this file from the spec; it may not exist until then.
            if FileManager.default.fileExists(atPath: file.path) && module.target.infoPlist == nil {
                let data = try Data(contentsOf: file)
                guard let contents = try PropertyListSerialization.propertyList(from: data, format: nil)
                    as? [String: any Sendable] else {
                    throw StringError("\(file.path) has an invalid format: expected a dictionary.")
                }
                plist.merge(contents, uniquingKeysWith: { $1 })
            } else if module.target.infoPlist == nil {
                warn("Info.plist \(file.path) of '\(module.target.name)' doesn't exist.")
            }
        }
        if let inline = module.target.infoPlist {
            plist.merge(inline, uniquingKeysWith: { $1 })
        }

        plist = InfoPlistVariables.expand(plist, settings: settings)

        plist["CFBundleIdentifier"] = module.bundleID
        plist["CFBundleExecutable"] = module.name
        if plist["CFBundleName"] == nil, let productName = settings["PRODUCT_NAME"] {
            plist["CFBundleName"] = productName
        }
        if plist["CFBundleDisplayName"] == nil && !module.isDynamicFramework {
            plist["CFBundleDisplayName"] = plist["CFBundleName"] ?? module.name
        }
        if plist["CFBundleDevelopmentRegion"] == nil, let language = settings["DEVELOPMENT_LANGUAGE"] {
            plist["CFBundleDevelopmentRegion"] = language
        }
        let isBundle = module.target.kind == .application || module.target.kind == .appExtension
            || module.isDynamicFramework
        if isBundle && plist["UIDeviceFamily"] == nil {
            let families = (settings["TARGETED_DEVICE_FAMILY"] ?? "1,2")
                .split(separator: ",")
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if !families.isEmpty { plist["UIDeviceFamily"] = families }
        }

        // Storyboards need Apple's interface compiler. A launch screen storyboard that isn't
        // there would show a black screen, so fall back to a plain launch screen.
        for key in ["UILaunchStoryboardName", "UIMainStoryboardFile", "UILaunchStoryboardName~ipad",
                    "UIMainStoryboardFile~ipad", "UILaunchStoryboardName~iphone", "UIMainStoryboardFile~iphone"] {
            guard let name = plist[key] as? String else { continue }
            if !name.isEmpty {
                warn("'\(module.target.name)' uses the storyboard '\(name)' (\(key)), which xtool can't compile; removing it.")
            }
            plist[key] = nil
            if key.hasPrefix("UILaunchStoryboardName") && plist["UILaunchScreen"] == nil {
                plist["UILaunchScreen"] = [String: any Sendable]()
            }
        }
        return plist
    }

    private func writeInfoPlist(for module: Module) throws -> String {
        let url = supportDirectory.appendingPathComponent("\(module.name)-Info.plist")
        let data = try PropertyListSerialization.data(fromPropertyList: infoPlist(for: module), format: .xml, options: 0)
        try data.write(to: url)
        return url.path
    }

    private func writeEntitlements(for module: Module) throws -> String? {
        var entitlements: [String: any Sendable]
        if let inline = module.target.entitlements {
            entitlements = inline
        } else if let file = module.path("CODE_SIGN_ENTITLEMENTS") {
            guard FileManager.default.fileExists(atPath: file.path) else {
                warn("Entitlements file \(file.path) of '\(module.target.name)' doesn't exist; signing without it.")
                return nil
            }
            let data = try Data(contentsOf: file)
            guard let contents = try PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: any Sendable] else {
                throw StringError("\(file.path) has an invalid format: expected a dictionary.")
            }
            entitlements = contents
        } else {
            return nil
        }
        entitlements = InfoPlistVariables.expand(entitlements, settings: module.settings)
        let url = supportDirectory.appendingPathComponent("\(module.name).entitlements")
        let data = try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0)
        try data.write(to: url)
        return url.path
    }

    /// The target's Metal shaders (Sources phase), compiled into `default.metallib` like Xcode.
    func metalSources(of module: Module) -> [String]? {
        let sources = module.target.sources
            .filter { $0.pathExtension == "metal" && FileManager.default.fileExists(atPath: $0.path) }
            .map(\.standardizedFileURL.path)
        return sources.isEmpty ? nil : sources
    }

    /// metal flags from the target's MTL_* build settings, as Xcode passes them.
    func metalFlags(of module: Module) -> [String]? {
        guard metalSources(of: module) != nil else { return nil }
        let settings = module.settings
        var flags: [String] = []
        switch settings["MTL_ENABLE_DEBUG_INFO"] {
        case "INCLUDE_SOURCE": flags += ["-gline-tables-only", "-frecord-sources"]
        case "YES": flags += ["-gline-tables-only"]
        default: break
        }
        if let revision = settings["MTL_LANGUAGE_REVISION"],
           let match = revision.wholeMatch(of: /Metal(\d)(\d)/) {
            flags.append("-std=metal\(match.1).\(match.2)")
        } else if let revision = settings["MTL_LANGUAGE_REVISION"], revision.hasPrefix("iOSMetal") {
            flags.append("-std=ios-metal\(revision.dropFirst("iOSMetal".count).map(String.init).joined(separator: "."))")
        }
        for definition in Self.words(settings["MTL_PREPROCESSOR_DEFINITIONS"] ?? "") where definition != "$(inherited)" {
            flags.append("-D\(definition)")
        }
        for path in Self.words(settings["MTL_HEADER_SEARCH_PATHS"] ?? "") where path != "$(inherited)" {
            let url = URL(fileURLWithPath: path, relativeTo: module.target.sourceRoot).standardizedFileURL
            flags.append("-I\(url.path)")
        }
        flags += Self.words(settings["MTL_COMPILER_FLAGS"] ?? "").filter { $0 != "$(inherited)" }
        flags.append(settings["MTL_FAST_MATH"] == "NO" ? "-fno-fast-math" : "-ffast-math")
        return flags
    }

    /// Paths to copy into the product's bundle root. Files that go into a subfolder of the
    /// bundle (localized `xx.lproj` files) are staged in `Support/<Module>-Resources` first.
    func resources(of module: Module, generated: Set<String> = []) throws -> [String]? {
        var paths: [String] = []
        var staged: Set<String> = []
        var skipped: [String: [String]] = [:]
        let stagingRoot = supportDirectory.appendingPathComponent("\(module.name)-Resources")
        let fileManager = FileManager.default
        for resource in module.target.resources {
            let ext = resource.source.pathExtension.lowercased()
            switch ext {
            case "storyboard", "xib", "xcmappingmodel", "mlmodel", "mlpackage",
                 "intentdefinition", "rcproject", "metal":
                skipped[ext, default: []].append(resource.source.lastPathComponent)
                continue
            default:
                break
            }
            let isGenerated = generated.contains(resource.source.standardizedFileURL.path)
            guard isGenerated || fileManager.fileExists(atPath: resource.source.path) else {
                warn("Resource \(resource.source.path) of '\(module.target.name)' doesn't exist; skipping it.")
                continue
            }
            let components = resource.destination.split(separator: "/")
            if components.count <= 1 {
                paths.append(resource.source.path)
                continue
            }
            guard fileManager.fileExists(atPath: resource.source.path) else {
                warn("Resource \(resource.destination) of '\(module.target.name)' is made by a build script; skipping it.")
                continue
            }
            let destination = stagingRoot.appendingPathComponent(resource.destination)
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fileManager.removeItem(at: destination)
            try fileManager.copyItem(at: resource.source, to: destination)
            let top = String(components[0])
            if staged.insert(top).inserted {
                paths.append(stagingRoot.appendingPathComponent(top).path)
            }
        }
        for (ext, files) in skipped.sorted(by: { $0.key < $1.key }) {
            let reason = switch ext {
            case "storyboard", "xib": "storyboards and XIBs need Apple's interface compiler"
            case "xcmappingmodel": "Core Data mapping models aren't compiled yet"
            case "metal": "Metal shaders need Apple's Metal compiler"
            default: "xtool can't compile .\(ext) files yet"
            }
            warn("Skipping \(files.count) .\(ext) resource(s) of '\(module.target.name)' (\(reason)): \(Self.list(files)).")
        }
        // Resources with the same name would overwrite each other in the bundle.
        var seen: Set<String> = []
        paths = paths.filter { seen.insert(URL(fileURLWithPath: $0).lastPathComponent).inserted }
        return paths.isEmpty ? nil : paths
    }
}
