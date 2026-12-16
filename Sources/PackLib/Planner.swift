#if canImport(Android)
import Android
#endif
import Foundation
import XUtils
import Subprocess

public struct Planner: Sendable {
    public var buildSettings: BuildSettings
    public var schema: PackSchema

    public init(
        buildSettings: BuildSettings,
        schema: PackSchema
    ) {
        self.buildSettings = buildSettings
        self.schema = schema
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    // anything older than this requires bundling the stdlib which
    // is doable but probably not worth the effort
    private static let minSupportedIOSVersion = "13.0"

    private func buildGraph() async throws -> PackageGraph {
        let dependencyRoot = try await dumpDependencies()

        let packages = try await withThrowingTaskGroup(
            of: (PackageDependency, PackageDump).self,
            returning: [String: PackageDump].self
        ) { group in
            var visited: Set<String> = []
            var dependencies: [PackageDependency] = [dependencyRoot]
            while let dependencyNode = dependencies.popLast() {
                guard visited.insert(dependencyNode.identity).inserted else { continue }
                dependencies.append(contentsOf: dependencyNode.dependencies)
                group.addTask { (dependencyNode, try await dumpPackage(at: dependencyNode.path)) }
            }

            var packages: [String: PackageDump] = [:]
            while let result = await group.nextResult() {
                switch result {
                case .success((let dependency, let dump)):
                    packages[dependency.identity] = dump
                case .failure(_ as CancellationError):
                    // continue loop
                    break
                case .failure(let error):
                    group.cancelAll()
                    throw error
                }
            }

            return packages
        }

        var packagesByProductName: [String: String] = [:]
        for (packageID, package) in packages {
            for product in package.products ?? [] {
                packagesByProductName[product.name] = packageID
            }
        }

        let rootPackage = packages[dependencyRoot.identity]!

        return PackageGraph(
            root: rootPackage,
            packages: packages,
            packagesByProductName: packagesByProductName
        )
    }

    public func createPlan() async throws -> Plan {
        // TODO: cache plan using (Package.swift+Package.resolved) as the key?

        let graph = try await buildGraph()

        let app = try await product(
            from: graph,
            matching: schema.product,
            type: .application,
            plist: schema.infoPath,
            idSpecifier: schema.idSpecifier,
            iconPath: schema.iconPath,
            rootResources: schema.resources,
            entitlementsPath: schema.entitlementsPath,
            metalSources: schema.metalSources,
            metalFlags: schema.metalFlags
        )

        let extensionProducts: [Plan.Product]
        if let extensions = schema.extensions, !extensions.isEmpty {
            extensionProducts = try await withThrowingTaskGroup(of: Plan.Product.self) { group in
                for ext in extensions {
                    group.addTask {
                        try await product(
                            from: graph,
                            matching: ext.product,
                            type: .appExtension,
                            plist: ext.infoPath,
                            idSpecifier: ext.bundleID.flatMap(PackSchema.IDSpecifier.bundleID) ?? .orgID(app.bundleID),
                            iconPath: nil,
                            rootResources: ext.resources,
                            entitlementsPath: ext.entitlementsPath,
                            parentInfoPlist: app.infoPlist,
                            metalSources: ext.metalSources,
                            metalFlags: ext.metalFlags
                        )
                    }
                }
                return try await group.reduce(into: []) { $0.append($1) }
            }
        } else {
            extensionProducts = []
        }

        var frameworkProducts: [Plan.Product] = []
        for framework in schema.frameworks ?? [] {
            frameworkProducts.append(try await product(
                from: graph,
                matching: framework.product,
                type: .framework,
                plist: framework.infoPath,
                idSpecifier: framework.bundleID.flatMap(PackSchema.IDSpecifier.bundleID)
                    ?? .orgID(app.bundleID),
                iconPath: nil,
                rootResources: framework.resources,
                entitlementsPath: nil,
                metalSources: framework.metalSources,
                metalFlags: framework.metalFlags
            ))
        }

        return Plan(app: app, extensions: extensionProducts, frameworks: frameworkProducts)
    }

    // swiftlint:disable cyclomatic_complexity function_parameter_count function_body_length
    private func product(
        from graph: PackageGraph,
        matching name: String?,
        type: Plan.ProductType,
        plist: String?,
        idSpecifier: PackSchema.IDSpecifier,
        iconPath: String?,
        rootResources: [String]?,
        entitlementsPath: String?,
        parentInfoPlist: [String: any Sendable]? = nil,
        metalSources: [String]? = nil,
        metalFlags: [String]? = nil
    ) async throws -> Plan.Product {
        // A framework is a dynamic library product of a package the app depends on.
        let (package, library) = if type == .framework, let name {
            try graph.product(name: name)
        } else {
            (graph.root, try selectLibrary(
                from: graph.root.products?.filter { $0.type == .autoLibrary } ?? [],
                matching: name
            ))
        }
        let frameworkNames = Set((schema.frameworks ?? []).map(\.product))
        var resources: [Plan.Resource] = []
        var visited: Set<String> = []
        var targets = library.targets.map { (package, $0) }
        while let (targetPackage, targetName) = targets.popLast() {
            guard let target = targetPackage.targets?.first(where: { $0.name == targetName }) else {
                throw StringError("Could not find target '\(targetName)' in package '\(targetPackage.name)'")
            }
            guard visited.insert(targetName).inserted else { continue }
            // Macro targets are compiler plugins that run on the host, not code
            // linked into the iOS app. Skip them to avoid resolving their
            // host-only dependencies (e.g. SwiftSyntaxMacros).
            if target.type == "macro" { continue }
            if target.moduleType == "BinaryTarget" {
                resources.append(.binaryTarget(name: targetName))
            }
            if target.resources?.isEmpty == false {
                resources.append(.bundle(package: targetPackage.name, target: targetName))
            }
            for targetName in (target.targetDependencies ?? []) {
                targets.append((targetPackage, targetName))
            }
            // Frameworks are embedded in the app on their own, with their own resources.
            for productName in (target.productDependencies ?? []) where !frameworkNames.contains(productName) {
                let (package, product) = try graph.product(name: productName)
                if product.type == .dynamicLibrary {
                    resources.append(.library(name: productName))
                }
                targets.append(contentsOf: product.targets.map { (package, $0) })
            }
        }

        if let rootResources {
            resources += rootResources.map { .root(source: $0) }
        }

        let bundleID = idSpecifier.formBundleID(product: library.name)
        let deploymentTarget = package.platforms?.first { $0.name == "ios" }?.version
            ?? Self.minSupportedIOSVersion

        var infoPlist: [String: Sendable] = [
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleDevelopmentRegion": "en",
            "CFBundleVersion": "1",
            "CFBundleShortVersionString": "1.0.0",
            "MinimumOSVersion": deploymentTarget,
            "CFBundleIdentifier": bundleID,
            "CFBundleName": library.name,
            "CFBundleExecutable": library.name,
            "CFBundlePackageType": type.fourCharCode,
        ]
        if type != .framework {
            infoPlist["CFBundleDisplayName"] = library.name
        }

        switch type {
        case .application:
            infoPlist["UIDeviceFamily"] = [1, 2]
            infoPlist["UISupportedInterfaceOrientations"] = ["UIInterfaceOrientationPortrait"]
            infoPlist["UISupportedInterfaceOrientations~ipad"] = [
                "UIInterfaceOrientationPortrait",
                "UIInterfaceOrientationPortraitUpsideDown",
                "UIInterfaceOrientationLandscapeLeft",
                "UIInterfaceOrientationLandscapeRight",
            ]
            infoPlist["UILaunchScreen"] = [:] as [String: Sendable]
        case .appExtension:
            // Should set default parameters?
            infoPlist["NSExtension"] = [:] as [String: Sendable]
            // An extension's versions must match its app's (Xcode keeps them in sync
            // through MARKETING_VERSION / CURRENT_PROJECT_VERSION).
            for key in ["CFBundleShortVersionString", "CFBundleVersion"] {
                if let value = parentInfoPlist?[key] {
                    infoPlist[key] = value
                }
            }
        case .framework:
            break
        }

        if let plist {
            let data = try await Data(reading: URL(fileURLWithPath: plist))
            let info = try PropertyListSerialization.propertyList(from: data, format: nil)
            if let info = info as? [String: Sendable] {
                infoPlist.merge(info, uniquingKeysWith: { $1 })
                // Like Xcode, no generated launch screen for an app with a launch storyboard.
                if info["UILaunchScreen"] == nil, info.keys.contains(where: { $0.hasPrefix("UILaunchStoryboardName") }) {
                    infoPlist["UILaunchScreen"] = nil
                }
                // Like Xcode, iPad orientations only for an app that runs on iPad.
                if info["UISupportedInterfaceOrientations~ipad"] == nil,
                   let families = infoPlist["UIDeviceFamily"] as? [Int], !families.contains(2) {
                    infoPlist["UISupportedInterfaceOrientations~ipad"] = nil
                }
            } else {
                throw StringError("Info.plist has invalid format: expected a dictionary.")
            }
        }

        infoPlist = try Self.finalize(
            infoPlist: infoPlist,
            type: type,
            library: library,
            bundleID: bundleID,
            deploymentTarget: deploymentTarget,
            parentInfoPlist: parentInfoPlist
        )

        return Plan.Product(
            type: type,
            product: library.name,
            deploymentTarget: deploymentTarget,
            bundleID: bundleID,
            infoPlist: infoPlist,
            resources: resources,
            iconPath: iconPath,
            entitlementsPath: entitlementsPath,
            mainResourceBundles: library.targets.map { "\(package.name)_\($0).bundle" },
            modules: library.targets, metalSources: metalSources ?? [], metalFlags: metalFlags
        )
    }

    private static func finalize(
        infoPlist: [String: any Sendable],
        type: Plan.ProductType,
        library: PackageDump.Product,
        bundleID: String,
        deploymentTarget: String,
        parentInfoPlist: [String: any Sendable]?
    ) throws -> [String: any Sendable] {
        var infoPlist = infoPlist
        // Info.plist files from Xcode projects refer to build settings, e.g.
        // $(PRODUCT_BUNDLE_IDENTIFIER) or $(PRODUCT_MODULE_NAME).ShareViewController.
        let buildSettings: [String: String] = [
            "PRODUCT_BUNDLE_IDENTIFIER": bundleID,
            "PRODUCT_NAME": library.name,
            "PRODUCT_MODULE_NAME": library.targets.first ?? library.name,
            "TARGET_NAME": library.name,
            "EXECUTABLE_NAME": library.name,
            "PRODUCT_BUNDLE_PACKAGE_TYPE": type.fourCharCode,
            "DEVELOPMENT_LANGUAGE": "en",
            "MARKETING_VERSION": parentInfoPlist?["CFBundleShortVersionString"] as? String ?? "1.0.0",
            "CURRENT_PROJECT_VERSION": parentInfoPlist?["CFBundleVersion"] as? String ?? "1",
            "IPHONEOS_DEPLOYMENT_TARGET": deploymentTarget,
        ]
        infoPlist = InfoPlistVariables.expand(infoPlist, settings: buildSettings)
        if type == .appExtension {
            let ext = infoPlist["NSExtension"] as? [String: any Sendable] ?? [:]
            if ext["NSExtensionPointIdentifier"] == nil && infoPlist["EXAppExtensionAttributes"] == nil {
                throw StringError("""
                App extension '\(library.name)' doesn't say what kind of extension it is. Add \
                NSExtension > NSExtensionPointIdentifier to its Info.plist (the 'infoPath' in xtool.yml), \
                e.g. com.apple.widgetkit-extension for widgets and Live Activities.
                """)
            }
        }

        return infoPlist
    }

    private func dumpDependencies() async throws -> PackageDependency {
        let tempDir = try TemporaryDirectory(name: "xtool-dump")
        let tempFileURL = tempDir.url.appendingPathComponent("dump.json")

        // SwiftPM sometimes prints extraneous data to stdout, so ask
        // it to write the JSON to a temp file instead. See:
        // https://github.com/xtool-org/xtool/pull/97#discussion_r2203618825
        _ = try await _dumpAction(
            arguments: ["-q", "show-dependencies", "--format", "json", "-o", tempFileURL.path],
            path: buildSettings.packagePath
        )

        return try Self.decoder.decode(
            PackageDependency.self,
            from: Data(contentsOf: tempFileURL)
        )
    }

    private func dumpPackage(at path: String) async throws -> PackageDump {
        let data = try await _dumpAction(arguments: ["-q", "describe", "--type", "json"], path: path)
        try Task.checkCancellation()

        // As in dumpDependencies, we may end up with extraneous data, but `describe`
        // doesn't have a `-o` flag for a clean workaround. Resort to a heuristic,
        // looking for the opening brace.
        let fromBrace = data.drop(while: { $0 != Character("{").asciiValue })
        return try Self.decoder.decode(PackageDump.self, from: fromBrace)
    }

    private func _dumpAction(arguments: [String], path: String) async throws -> Data {
        let dumpConfig = try await buildSettings.withPackagePath(path).swiftPMInvocation(
            forTool: "package",
            arguments: arguments,
        )
        return try await Subprocess.run(
            dumpConfig,
            output: .data(limit: .max),
            error: .currentStandardError,
        )
        .checkSuccess(dumpConfig)
        .standardOutput
    }

    private func selectLibrary(
        from products: [PackageDump.Product],
        matching name: String?
    ) throws -> PackageDump.Product {
        switch products.count {
        case 0:
            throw StringError("No library products were found in the package")
        case 1:
            let product = products[0]
            if let name, product.name != name {
                throw StringError("""
                Product name ('\(product.name)') does not match the 'product' value in the schema ('\(name)')
                """)
            }
            return product
        default:
            guard let name else {
                throw StringError("""
                Multiple library products were found (\(products.map(\.name))). Please either:
                1) Expose exactly one library product, or
                2) Specify the product you want via the 'product' key in xtool.yml.
                """)
            }
            guard let product = products.first(where: { $0.name == name }) else {
                throw StringError("""
                Schema declares a 'product' name of '\(name)' but no matching product was found.
                Found: \(products.map(\.name)).
                """)
            }
            return product
        }
    }
}

public struct Plan: Sendable {
    public var app: Product
    public var extensions: [Product]
    /// Frameworks embedded in the app (`Frameworks/<product>.framework`).
    public var frameworks: [Product] = []

    public var allProducts: [Product] {
        [app] + extensions
    }

    public enum Resource: Codable, Sendable, Hashable {
        case bundle(package: String, target: String)
        case binaryTarget(name: String)
        case library(name: String)
        case root(source: String)
    }

    public struct Product: Sendable {
        public var type: ProductType
        public var product: String
        public var deploymentTarget: String
        public var bundleID: String
        public var infoPlist: [String: any Sendable]
        public var resources: [Resource]
        public var iconPath: String?
        public var entitlementsPath: String?
        /// SwiftPM resource bundles of the product's own targets (not its dependencies).
        /// Like resources of an Xcode app target, their asset and string catalogs are also
        /// compiled into the product's main bundle, so `Image("name")` and `Text("key")`
        /// find them without `bundle: .module`.
        public var mainResourceBundles: [String] = []
        /// Swift modules of the product's own targets (not its dependencies), whose App
        /// Intents go into its `Metadata.appintents`, like an Xcode target's sources.
        public var modules: [String] = []
        /// Metal shaders to compile into the product's `default.metallib`.
        public var metalSources: [String] = []
        /// Flags for `metalSources`; `nil` means Xcode's defaults for the configuration.
        public var metalFlags: [String]?

        public var targetName: String {
            "\(self.product)-\(self.type.targetSuffix)"
        }

        public func directory(inApp baseDir: URL) -> URL {
            switch type {
            case .application:
                baseDir
                    .appendingPathComponent(".", isDirectory: true)
            case .appExtension:
                baseDir
                    .appendingPathComponent("PlugIns", isDirectory: true)
                    .appendingPathComponent(product, isDirectory: true)
                    .appendingPathExtension("appex")
            case .framework:
                baseDir
                    .appendingPathComponent("Frameworks", isDirectory: true)
                    .appendingPathComponent(product, isDirectory: true)
                    .appendingPathExtension("framework")
            }
        }
    }

    public enum ProductType: Sendable {
        case application
        case appExtension
        case framework

        fileprivate var targetSuffix: String {
            switch self {
            case .application: "App"
            case .appExtension: "Extension"
            case .framework: "Framework"
            }
        }

        fileprivate var fourCharCode: String {
            switch self {
            case .application: "APPL"
            case .appExtension: "XPC!"
            case .framework: "FMWK"
            }
        }
    }
}

private struct PackageDependency: Decodable {
    let identity: String
    let name: String
    let path: String // on disk
    let dependencies: [PackageDependency]
}

private struct PackageDump: Decodable {
    enum ProductType: Decodable {
        case executable
        case dynamicLibrary
        case staticLibrary
        case autoLibrary
        case other

        private enum CodingKeys: String, CodingKey {
            case executable
            case library
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if container.contains(.executable) {
                self = .executable
            } else if let library = try container.decodeIfPresent([String].self, forKey: .library) {
                if library.count == 1 {
                    switch library[0] {
                    case "dynamic":
                        self = .dynamicLibrary
                    case "static":
                        self = .staticLibrary
                    case "automatic":
                        self = .autoLibrary
                    default:
                        self = .other
                    }
                } else {
                    self = .other
                }
            } else {
                self = .other
            }
        }
    }

    struct Product: Decodable {
        let name: String
        let targets: [String]
        let type: ProductType
    }

    struct Target: Decodable {
        let name: String
        let moduleType: String
        let type: String?
        let productDependencies: [String]?
        let targetDependencies: [String]?
        let resources: [Resource]?
    }

    struct Resource: Decodable {
        let path: String
    }

    struct Platform: Decodable {
        let name: String
        let version: String
    }

    let name: String
    let products: [Product]?
    let targets: [Target]?
    let platforms: [Platform]?
}

private struct PackageGraph {
    let root: PackageDump
    let packages: [String: PackageDump]
    let packagesByProductName: [String: String]

    func product(name productName: String) throws -> (PackageDump, PackageDump.Product) {
        guard let packageID = packagesByProductName[productName] else {
            throw StringError("Could not find package containing product '\(productName)'")
        }
        guard let package = packages[packageID] else {
            throw StringError("Could not find package by id '\(packageID)'")
        }
        guard let product = package.products?.first(where: { $0.name == productName }) else {
            throw StringError("Could not find product '\(productName)' in package '\(packageID)'")
        }
        return (package, product)
    }
}
