#if canImport(Subprocess)
import Crypto
import Foundation
import XUtils
import Subprocess

public struct Packer: Sendable {
    public let buildSettings: BuildSettings
    public let plan: Plan

    public init(buildSettings: BuildSettings, plan: Plan) {
        self.plan = plan
        self.buildSettings = buildSettings
    }

    private static let packageDir = URL(fileURLWithPath: "xtool").appendingPathComponent(".xtool-tmp")

    func writeBuilderPackage(
        of rootPackage: URL = URL(fileURLWithPath: ".", isDirectory: true),
        in packageDir: URL = Self.packageDir
    ) throws {
        // Everything written below. Only that: SwiftBuild keeps its build folder here too.
        let names = ["Package.swift", "Package.resolved", "Packages", "Sources", AppIntentsPackStep.protocolsFileName]
        try GeneratedFiles.regenerate(names, in: packageDir) {
            try writeBuilderPackageFiles(of: rootPackage, in: packageDir)
        }
    }

    private func writeBuilderPackageFiles(of rootPackage: URL, in packageDir: URL) throws {
        if rootPackage.appendingPathComponent("Packages").dirExists {
            try FileManager.default.createSymbolicLink(
                atPath: packageDir.appendingPathComponent("Packages").path,
                withDestinationPath: "../../Packages"
            )
        }

        // We build without resolving again (see below). For packages pinned to a branch, SwiftPM
        // then insists on a lockfile, so give the builder package the root package's.
        let lockfile = rootPackage.appendingPathComponent("Package.resolved")
        if lockfile.exists {
            try FileManager.default.copyItem(
                at: lockfile,
                to: packageDir.appendingPathComponent("Package.resolved")
            )
        }

        let packageSwift = packageDir.appendingPathComponent("Package.swift")
        let platformFlags = Dictionary(uniqueKeysWithValues: plan.allProducts.map {
            let flags = Packer.platformVersionFlags(
                triple: buildSettings.triple,
                deploymentTarget: $0.deploymentTarget,
                sdkVersion: buildSettings.sdkOverride?.sdkVersion,
                sdk: buildSettings.darwinSDK
            )
            return ($0.targetName, flags)
        })
        // SwiftPM only looks for new files in this package, and otherwise builds the files it knows.
        // This file changes when any package's files do, which makes it look again.
        let files = SHA256.hash(data: Data(plan.files.joined(separator: "\n").utf8))
            .map { String(format: "%02x", $0) }.joined()
        let contents = """
        // swift-tools-version: 6.0
        // files: \(files)
        import PackageDescription
        let package = Package(
            name: "\(plan.app.product)-Builder",
            platforms: [
                .iOS("\(plan.app.deploymentTarget)"),
            ],
            dependencies: [
                .package(name: "RootPackage", path: "../.."),
            ],
            targets: [
                \(
                    plan.allProducts.map {
                        """
                        .executableTarget(
                            name: "\($0.targetName)",
                            dependencies: [
                                .product(name: "\($0.product)", package: "RootPackage"),
                            ],
                            linkerSettings: \($0.linkerSettings(extraFlags: platformFlags[$0.targetName] ?? []))
                        )
                        """
                    }
                    .joined(separator: ",\n")
                )
            ]
        )\n
        """
        try Data(contents.utf8).write(to: packageSwift)

        for product in plan.allProducts {
            let sources: URL = packageDir.appendingPathComponent("Sources/\(product.targetName)", isDirectory: true)
            try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
            try Data().write(to: sources.appendingPathComponent("stub.c", isDirectory: false))
        }

        if buildSettings.buildSystem == .swiftPM {
            try AppIntentsMetadata.constValueProtocolsFile.write(
                to: packageDir.appendingPathComponent(AppIntentsPackStep.protocolsFileName)
            )
        }
    }

    private func build() async throws {
        try writeBuilderPackage()

        var arguments: [String] = []
        var settings = buildSettings.withPackagePath(Self.packageDir.path)
        if buildSettings.buildSystem == .swiftPM {
            // Have the compiler record App Intents for the metadata step, as Xcode does.
            let protocolsFile = Self.packageDir.appendingPathComponent(AppIntentsPackStep.protocolsFileName)
            arguments += AppIntentsPackStep.compilerArguments(protocolsFile: protocolsFile.absoluteURL)
            // Debug builds index the code as they compile it, for editors. Nothing reads that
            // index: sourcekit-lsp keeps its own in .build/index-build (see BuildSettings).
            arguments.append("--disable-index-store")
            // Where SwiftPM's native build system looks for another module cache than the project's.
            if let cache = try await SharedModuleCache.directory(sdk: buildSettings.darwinSDK) {
                settings.sdkEnvironment["SWIFTPM_TESTS_MODULECACHE"] = cache.path
            }
        }

        let buildConfig = try await settings
            .swiftPMInvocation(
                forTool: "build",
                arguments: arguments + [
                    "--scratch-path", ".build",
                    // resolving can cause SwiftPM to overwrite the root package deps
                    // with just the deps needed for the builder package (which is to
                    // say, any "dev dependencies" of the root package may be removed.)
                    // fortunately we've already resolved the root package by this point
                    // in order to dump the plan, so we can skip resolution here to skirt
                    // the issue.
                    "--disable-automatic-resolution",
                ],
            )
        try await Subprocess.run(
            buildConfig,
            output: .currentStandardOutput,
            error: .currentStandardError,
        )
        .checkSuccess(buildConfig)
    }

    /// Asset catalogs and Metal shaders don't depend on the code, so they compile alongside it.
    private func buildAndCompileResources(
        with resourceCompilers: [ResourceCompiler],
        metalOutput: URL
    ) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await StepTimer.measure("Compile and link code") { try await build() }
            }
            for resourceCompiler in resourceCompilers {
                let product = resourceCompiler.product
                group.addTask {
                    await StepTimer.measure("Compile asset catalogs of \(product.product)") {
                        await resourceCompiler.prepareAssetCatalogs()
                    }
                }
                guard !product.metalSources.isEmpty else { continue }
                group.addTask {
                    let directory = metalOutput.appendingPathComponent(product.targetName, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try await StepTimer.measure("Compile Metal shaders of \(product.product)") {
                        try await compileMetal(for: product, into: directory)
                    }
                }
            }
            // Throwing out of the group cancels the other steps.
            for try await _ in group {}
        }
    }

    /// Where SwiftPM leaves what it builds.
    public var binDirectory: URL {
        let binPath: String
        switch buildSettings.buildSystem {
        case .swiftPM:
            binPath = "\(buildSettings.triple)/\(buildSettings.configuration.rawValue)"
        case .swiftBuild:
            let platformName = buildSettings.triple.contains("simulator") ? "iphonesimulator" : "iphoneos"
            binPath = "out/Products/\(buildSettings.configuration.swiftBuildValue)-\(platformName)"
        }
        return URL(
            fileURLWithPath: ".build/\(binPath)",
            isDirectory: true
        )
    }

    public func pack() async throws -> URL {
        let assetCache = AssetCatalogCache(
            directory: URL(fileURLWithPath: "xtool/.xtool-assets", isDirectory: true).absoluteURL
        )
        let resourceCompilers = (plan.frameworks + plan.allProducts).map { ResourceCompiler(product: $0, assetCache: assetCache) }
        let metalOutput = try TemporaryDirectory(name: "metal-output")
        try await buildAndCompileResources(with: resourceCompilers, metalOutput: metalOutput.url)

        let output = try TemporaryDirectory(name: "\(plan.app.product).app")

        let outputURL = output.url

        let binDir = binDirectory

        try await withThrowingTaskGroup(of: Void.self) { group in
            for product in plan.allProducts + plan.frameworks {
                try pack(
                    product: product,
                    binDir: binDir,
                    outputURL: product.directory(inApp: outputURL),
                    &group
                )
            }

            while !group.isEmpty {
                do {
                    try await group.next()
                } catch is CancellationError {
                    // continue
                } catch {
                    group.cancelAll()
                    throw error
                }
            }
        }

        // Compile asset catalogs and string catalogs, now that every resource is in place.
        for resourceCompiler in resourceCompilers {
            let product = resourceCompiler.product
            let productDir = product.directory(inApp: outputURL)
            let additions = try await StepTimer.measure("Compile resources of \(product.product)") {
                try await resourceCompiler.compile(productDir: productDir)
            }
            try Self.mergeInfoPlist(additions, at: productDir.appendingPathComponent("Info.plist"))
            if !product.metalSources.isEmpty {
                let library = "\(product.targetName)/default.metallib"
                let destination = productDir.appendingPathComponent("default.metallib")
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.copyItem(at: metalOutput.url.appendingPathComponent(library), to: destination)
            }
            try AppIntentsPackStep(
                product: product,
                buildSystem: buildSettings.buildSystem,
                configuration: buildSettings.configuration
            )
                .run(productDir: productDir, buildDir: binDir)
        }

        let dest = URL(fileURLWithPath: "xtool").appendingPathComponent(outputURL.lastPathComponent)
        try? FileManager.default.removeItem(at: dest)
        try output.persist(at: dest)
        return dest
    }

    /// Compiles the product's Metal shaders into `default.metallib`, like Xcode.
    private func compileMetal(for product: Plan.Product, into productDir: URL) async throws {
        guard !product.metalSources.isEmpty else { return }
        let simulator = buildSettings.triple.contains("simulator")
        let platform = simulator ? "iPhoneSimulator" : "iPhoneOS"
        var sdk: URL?
        #if !os(macOS)
        if let darwinSDK = try buildSettings.darwinSDK ?? DarwinSDK.current() {
            let sdks = darwinSDK.bundle.appendingPathComponent("Developer/Platforms/\(platform).platform/Developer/SDKs")
            let names = (try? FileManager.default.contentsOfDirectory(atPath: sdks.path)) ?? []
            if let name = names.filter({ $0.hasPrefix(platform) && $0.hasSuffix(".sdk") }).max() {
                sdk = sdks.appendingPathComponent(name)
            }
        }
        #endif
        let compiler = MetalCompiler(
            deploymentTarget: product.deploymentTarget,
            simulator: simulator,
            sdk: sdk,
            sdkVersionOverride: sdk == nil ? nil : buildSettings.sdkOverride?.sdkVersion,
            cacheDirectory: URL(fileURLWithPath: "xtool/.xtool-metal", isDirectory: true)
                .appendingPathComponent("\(buildSettings.triple)-\(buildSettings.configuration.rawValue)")
                .appendingPathComponent(product.targetName)
                .standardizedFileURL
        )
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        try await compiler.compile(
            sources: product.metalSources.map { URL(fileURLWithPath: $0, relativeTo: cwd).standardizedFileURL },
            flags: product.metalFlags ?? MetalCompiler.defaultFlags(configuration: buildSettings.configuration),
            into: productDir
        )
    }

    @Sendable private func pack(
        product: Plan.Product,
        binDir: URL,
        outputURL: URL,
        _ group: inout ThrowingTaskGroup<Void, Error>
    ) throws {
        @Sendable func packFileToRoot(srcName: String) async throws {
            let srcURL = URL(fileURLWithPath: srcName)
            let destURL = outputURL.appendingPathComponent(srcURL.lastPathComponent)
            try FileManager.default.copyItem(at: srcURL, to: destURL)

            try Task.checkCancellation()
        }

        @Sendable func packFile(srcName: String, dstName: String? = nil, sign: Bool = false) async throws {
            let srcURL = URL(fileURLWithPath: srcName, relativeTo: binDir)
            let dstURL = URL(fileURLWithPath: dstName ?? srcURL.lastPathComponent, relativeTo: outputURL)
            try? FileManager.default.createDirectory(at: dstURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: srcURL, to: dstURL)

            try Task.checkCancellation()
        }

        // Ensure output directory is available
        try? FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)

        for command in product.resources {
            group.addTask {
                switch command {
                case .bundle(let package, let target):
                    try await packFile(srcName: "\(package)_\(target).bundle")
                case .binaryTarget(let name):
                    let src = URL(fileURLWithPath: "\(name).framework/\(name)", relativeTo: binDir)
                    let magic = Data("!<arch>\n".utf8)
                    let thinMagic = Data("!<thin>\n".utf8)
                    guard let bytes = try? FileHandle(forReadingFrom: src).read(upToCount: magic.count) else {
                        // if we can't find the binary, it might be a static framework that SwiftPM
                        // did not copy into the .build directory. we don't need to pack it anyway.
                        break
                    }
                    // if the magic matches one of these it's a static archive; don't embed it.
                    // https://github.com/apple/llvm-project/blob/e716ff14c46490d2da6b240806c04e2beef01f40/llvm/include/llvm/Object/Archive.h#L33
                    // swiftlint:disable:previous line_length
                    if bytes != magic && bytes != thinMagic {
                        try await packFile(srcName: "\(name).framework", dstName: "Frameworks/\(name).framework", sign: true)
                    }
                case .library(let name):
                    try await packFile(srcName: "lib\(name).dylib", dstName: "Frameworks/lib\(name).dylib", sign: true)
                case .root(let source):
                    try await packFileToRoot(srcName: source)
                }
            }
        }
        if let iconPath = product.iconPath {
            group.addTask {
                try await packFileToRoot(srcName: iconPath)
            }
        }
        group.addTask {
            // A framework's binary is its dynamic library product.
            let binary = product.type == .framework ? "lib\(product.product).dylib" : product.targetName
            try await packFile(srcName: binary, dstName: product.product)
        }
        group.addTask {
            let info = Packer.bundleInfoPlist(
                for: product,
                triple: buildSettings.triple,
                sdkOverride: buildSettings.sdkOverride,
                sdk: buildSettings.darwinSDK
            )
            if product.type == .application {
                // Like Xcode: the bundle's type and creator code.
                let type = (info["CFBundlePackageType"] as? String) ?? "APPL"
                let creator = (info["CFBundleSignature"] as? String) ?? "????"
                try Data((type + creator).utf8).write(to: outputURL.appendingPathComponent("PkgInfo"))
            }

            let infoPath = outputURL.appendingPathComponent("Info.plist")
            let encodedPlist = try PropertyListSerialization.data(
                fromPropertyList: info,
                format: .xml,
                options: 0
            )
            try encodedPlist.write(to: infoPath)
        }
    }

    /// The product's Info.plist with the keys Xcode adds when it builds a bundle.
    static func bundleInfoPlist(
        for product: Plan.Product,
        triple: String,
        sdkOverride: SDKVersionOverride? = nil,
        sdk: DarwinSDK? = nil
    ) -> [String: any Sendable] {
        var info = product.infoPlist
        // Like Xcode, record the SDK the product was built with.
        for (key, value) in sdkInfoPlistKeys(triple: triple, sdkOverride: sdkOverride, sdk: sdk) where info[key] == nil {
            info[key] = value
        }

        // Xcode adds these to apps and their extensions alike.
        if product.type == .application {
            info["UIRequiredDeviceCapabilities"] = ["arm64"]
            info["LSRequiresIPhoneOS"] = true
        } else if product.type == .appExtension && info["UIRequiredDeviceCapabilities"] == nil {
            info["UIRequiredDeviceCapabilities"] = ["arm64"]
        }
        info["CFBundleSupportedPlatforms"] = cfBundleSupportedPlatforms(for: triple)

        if let iconPath = product.iconPath {
            info["CFBundleIconFile"] = URL(fileURLWithPath: iconPath).deletingPathExtension().lastPathComponent
        }
        return info
    }

    /// Adds keys produced by resource compilation to an Info.plist. App icon keys from the
    /// asset catalog replace existing ones; anything else the user set is left alone.
    static func mergeInfoPlist(_ additions: [String: any Sendable], at url: URL) throws {
        guard !additions.isEmpty else { return }
        let data = try Data(contentsOf: url)
        guard var info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw StringError("Info.plist has invalid format: expected a dictionary.")
        }
        for (key, value) in additions where key.hasPrefix("CFBundleIcon") || info[key] == nil {
            info[key] = value
        }
        if additions["CFBundleIcons"] != nil {
            // the catalog's app icon supersedes a loose icon file
            info["CFBundleIconFile"] = nil
        }
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: url)
    }

    static func cfBundleSupportedPlatforms(for triple: String) -> [String] {
        let components = triple.split(separator: "-").map(String.init)
        guard let appleIndex = components.firstIndex(of: "apple"),
              components.indices.contains(appleIndex + 1) else {
            return ["iPhoneOS"]
        }

        let os = components[appleIndex + 1].prefix { !$0.isNumber }
        switch os {
        case "ios" where components.contains("simulator"):
            return ["iPhoneSimulator"]
        case "ios":
            return ["iPhoneOS"]
        case "macos", "macosx":
            return ["MacOSX"]
        default:
            return ["iPhoneOS"]
        }
    }
}

extension Packer {
    /// `-platform_version` for the linker, naming the SDK the app is built against.
    ///
    /// iOS decides how an app looks and behaves (e.g. the iOS 26 design) from the SDK version in
    /// its `LC_BUILD_VERSION`. Off macOS, nothing reads the SDK's SDKSettings.json at link time, so
    /// that version ends up equal to the deployment target, and the app gets the old look. Apple's
    /// ld and lld both let the last `-platform_version` for a platform win.
    /// `sdkVersion` replaces the installed SDK's version (see ``SDKVersionOverride``).
    static func platformVersionFlags(
        triple: String,
        deploymentTarget: String,
        sdkVersion: String? = nil,
        sdk: DarwinSDK? = nil
    ) -> [String] {
        #if os(macOS)
        // Xcode's toolchain reads the SDK's version itself.
        guard let sdkVersion else { return [] }
        let platform = cfBundleSupportedPlatforms(for: triple).first ?? "iPhoneOS"
        #else
        guard let platform = cfBundleSupportedPlatforms(for: triple).first,
              let sdkVersion = sdkVersion ?? (sdk ?? (try? DarwinSDK.current()))?.platformSDKVersion(platform: platform)
        else { return [] }
        #endif
        let name = switch platform {
        case "iPhoneSimulator": "ios-simulator"
        case "MacOSX": "macos"
        default: "ios"
        }
        return ["-platform_version", name, deploymentTarget, sdkVersion].flatMap { ["-Xlinker", $0] }
    }
}

extension Packer {
    /// The `DT*` Info.plist keys Xcode adds for the SDK of `triple`.
    static func sdkInfoPlistKeys(
        triple: String,
        sdkOverride: SDKVersionOverride? = nil,
        sdk: DarwinSDK? = nil
    ) -> [String: String] {
        guard let platform = cfBundleSupportedPlatforms(for: triple).first else { return [:] }
        if let sdkOverride {
            return sdkOverride.infoPlistKeys(platform: platform)
        }
        guard let sdk = sdk ?? (try? DarwinSDK.current()) else { return [:] }
        return sdk.infoPlistKeys(platform: platform)
    }
}

extension Plan.Product {
    fileprivate func linkerSettings(extraFlags: [String]) -> String {
        let extra = extraFlags.map { "\"\($0)\", " }.joined()
        return switch self.type {
        case .application: """
        [
            .unsafeFlags([
                "-Xlinker", "-rpath", "-Xlinker", "@executable_path/Frameworks",
                \(extra)
            ]),
        ]
        """
        case .appExtension: """
        [
            // Link to Foundation framework which implements the _NSExtensionMain entrypoint
            .linkedFramework("Foundation"),
            .unsafeFlags([
                // Set the entry point to Foundation`_NSExtensionMain
                "-Xlinker", "-e", "-Xlinker", "_NSExtensionMain",
                // Include frameworks that the host app may use
                "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../../Frameworks",
                // ...as well as our own
                "-Xlinker", "-rpath", "-Xlinker", "@executable_path/Frameworks",
                \(extra)
            ]),
        ]
        """
        case .framework: "[]"
        }
    }
}
#endif
