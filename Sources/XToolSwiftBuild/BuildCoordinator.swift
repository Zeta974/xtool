import PackLib
import Dependencies
import XCLIUtils
import XPIF
import Foundation
import XUtils
import SwiftBuild

public actor BuildCoordinator {
    let description: BuildDescription
    let sessionManager: BuildSessionManager
    let targetInfo: SWBBuildTargetInfo
    let runtimeResourcePath: FilePath
    /// Android: xtool's corrected Swift compiler for Apple targets (see DarwinFrontend).
    let darwinSwiftc: String?
    /// Compiled SDK modules, shared by all projects (see ``SharedModuleCache``).
    let moduleCache: URL?

    lazy private(set) var buildRequest: SWBBuildRequest = makeBuildRequest()

    private var buildDescriptionID: SWBBuildDescriptionID?

    init(description: BuildDescription) async throws {
        self.description = description

        Signposter.track("Creating BuildSessionManager")

        let sessionManager = try await withDependencies {
            $0.isHotReloadableBuild = description.hotReloadable
        } operation: {
            try await BuildSessionManager()
        }
        self.sessionManager = sessionManager

        do {
            Signposter.track("Sending PIF to build service")
            try await sessionManager.sendPIF(description.pif)
            self.targetInfo = try await sessionManager.session.buildTargetInfo(triple: description.triple)
            self.runtimeResourcePath = try await d.toolchain.runtimeResourcePath
            #if os(Android)
            self.darwinSwiftc = try await DarwinFrontend.toolsetForAppleTargets().map {
                $0.deletingLastPathComponent().appending(path: "bin/swiftc").path
            }
            #else
            self.darwinSwiftc = nil
            #endif
            #if os(macOS) || !canImport(Subprocess)
            self.moduleCache = nil
            #else
            // It's named after the compiler programs, and the iPhone app has a library instead.
            self.moduleCache = d.toolRunner.startsPrograms
                ? try await SharedModuleCache.directory(sdk: sessionManager.darwinSDK) : nil
            #endif
        } catch {
            await sessionManager.close()
            throw error
        }
    }

    /// OpenAppleMacros: under `toolset/` in xtool 2.0 SDKs, at the top in this fork's.
    /// XCODE_VERSION_* / XCODE_PRODUCT_BUILD_VERSION from the SDK's Xcode Info.plist keys.
    /// swb reads PLATFORM_PRODUCT_BUILD_VERSION (Info.plist DTPlatformBuild) from the
    /// platform's version.plist, which slim SDKs don't ship; Xcode's value is the SDK build.
    static func platformBuildSettings(_ sdk: DarwinSDK) -> [String: String] {
        var settings: [String: String] = [:]
        for (platform, name) in [("iPhoneOS", "iphoneos"), ("iPhoneSimulator", "iphonesimulator")] {
            if let build = sdk.infoPlistKeys(platform: platform)["DTPlatformBuild"] {
                settings["PLATFORM_PRODUCT_BUILD_VERSION[sdk=\(name)*]"] = build
            }
        }
        return settings
    }

    /// What swb only knows when it runs inside Xcode, from the SDK: the Xcode version, so
    /// Info.plist gets the same DTXcode/DTXcodeBuild (xtool 2.0 #517), and DEVELOPER_DIR for
    /// Run Scripts ("/" otherwise).
    static func xcodeSettings(_ sdk: DarwinSDK) -> [String: String] {
        xcodeVersionSettings(sdk.xcodeInfoPlistKeys())
            .merging(platformBuildSettings(sdk)) { $1 }
            .merging(["DEVELOPER_DIR": sdk.developerDirectory.path]) { $1 }
    }

    /// Clang prefers the C++ library headers next to it (`../include/c++/v1`) over the SDK's.
    /// Termux ships Android's there, whose symbols (`std::__ndk1`) don't exist on Apple
    /// platforms, so C++ code compiles but doesn't link. Xcode's clang has none and uses the SDK's.
    static let cxxHeaderSettings: [String: String] = {
        let flags = ["-nostdinc++", "-iwithsysroot/usr/include/c++/v1"]
        return [
            "OTHER_CPLUSPLUSFLAGS[__destination_platform=YES]": (["$(inherited)"] + flags).joined(separator: " "),
            // Swift only looks for C++ headers in targets with C++ interoperability; elsewhere
            // these would get in the way of the C library's. See `swiftCXXFlags`.
            "XTL_SWIFT_CXX_FLAGS_objcxx": flags.map { "-Xcc \($0)" }.joined(separator: " "),
        ]
    }()

    /// Expands to nothing unless the target uses C++ interoperability.
    static let swiftCXXFlags = "$(XTL_SWIFT_CXX_FLAGS_$(SWIFT_OBJC_INTEROP_MODE))"

    static func xcodeVersionSettings(_ xcode: [String: String]) -> [String: String] {
        var settings: [String: String] = [:]
        if let actual = xcode["DTXcode"], let number = Int(actual) {
            settings["XCODE_VERSION_ACTUAL"] = actual
            settings["XCODE_VERSION_MAJOR"] = String(format: "%04d", number / 100 * 100)
            settings["XCODE_VERSION_MINOR"] = String(format: "%04d", number / 10 * 10)
        }
        if let build = xcode["DTXcodeBuild"] {
            settings["XCODE_PRODUCT_BUILD_VERSION"] = build
        }
        return settings
    }

    static func macroServer(_ bundle: String) -> String {
        let new = "\(bundle)/toolset/bin/OpenAppleMacrosServer"
        return FileManager.default.fileExists(atPath: new) ? new : "\(bundle)/OpenAppleMacrosServer"
    }

    static func macroPlugins(_ bundle: String) -> String {
        let new = "\(bundle)/toolset/plugins"
        return FileManager.default.fileExists(atPath: new) ? new : "\(bundle)/OpenAppleMacrosPlugins"
    }

    #if !os(macOS)
    /// Turns off what needs tools that our toolset doesn't have.
    private var settingsWithoutMissingTools: [String: String] {
        // tapi, and macOS's sandbox-exec for Run Script phases
        var settings = [
            "ENABLE_USER_SCRIPT_SANDBOXING": "NO",
            "EAGER_LINKING": "NO",
            "GENERATE_TEXT_BASED_STUBS": "NO",
            "GENERATE_INTERMEDIATE_TEXT_BASED_STUBS": "NO",
            "SUPPORTS_TEXT_BASED_API": "NO",
        ]
        if !d.toolRunner.startsPrograms {
            // The compiler library has no dsymutil.
            settings["DEBUG_INFORMATION_FORMAT"] = "dwarf"
        }
        return settings
    }
    #endif

    /// Xcode's defaults, except that Xcode's DerivedData is the same for all projects.
    private var moduleCacheSettings: [String: String] {
        guard let moduleCache else { return [:] }
        return [
            "MODULE_CACHE_DIR": moduleCache.appending(path: "ModuleCache.noindex").path,
            "SDK_EXPLICIT_MODULES_OUTPUT_PATH": moduleCache.appending(path: "SDKExplicitPrecompiledModules").path,
        ]
    }

    func makeBuildRequest() -> SWBBuildRequest {
        // buildTargetInfo validates the triple's structure. Like SwiftPM's archName,
        // preserve the architecture spelling from its first component.
        let arch = String(description.triple.prefix { $0 != "-" })
        var parameters = SWBBuildParameters()
        parameters.activeRunDestination = SWBRunDestinationInfo(
            buildTarget: .toolchainSDK(
                platform: targetInfo.platformName,
                sdk: targetInfo.sdkName,
                sdkVariant: targetInfo.sdkVariant,
            ),
            targetArchitecture: arch,
            supportedArchitectures: [arch],
            disableOnlyActiveArch: false,
        )
        parameters.activeArchitecture = arch

        var overrides = moduleCacheSettings
        var targetLinkerFlags = "$(inherited)"
        var targetSwiftFlags = "$(inherited)"

        let xtoolDir = description.directory.appending(path: "xtool")
        // if you have a macOS Xcode project with a package dependency, and build in debug
        // mode, the Xcode targets will use [arm64, x86_64] but the package targets will
        // only declare [arm64], causing the build to fail
        overrides["ONLY_ACTIVE_ARCH"] = "YES"
        // force ad-hoc signing during the build process. we'll provision & re-sign
        // with the proper identity later.
        #if os(macOS)
        overrides["CODE_SIGN_IDENTITY"] = "-"
        #else
        // on Linux, host targets (eg macros) should not receive Darwin codesigning flags
        overrides["CODE_SIGN_IDENTITY[__destination_platform=YES]"] = "-"
        #endif
        overrides["AD_HOC_CODE_SIGNING_ALLOWED"] = "YES"
        // when LINKER_DRIVER=swiftc, LC_BUILD_VERSION.sdk is not set correctly by default.
        // specifically, it invokes the clang linker-driver with `--sysroot ...` but Clang
        // only looks at `-isysroot` to determine the SDK version. this primarily affects
        // SwiftPM targets since they use LINKER_DRIVER=auto (instead of `=clang`). fix
        // by explicitly passing `-isysroot` when the driver is swiftc.
        overrides["XTL_LDFLAGS_swiftc"] = #"-Xclang-linker -isysroot -Xclang-linker "$(SDKROOT)""#
        targetLinkerFlags += " $(XTL_LDFLAGS_$(LINKER_DRIVER))"
        if description.hotReloadable {
            // lets us ask for per-file compile commands via generatePreviewInfo
            overrides["ENABLE_XOJIT_PREVIEWS"] = "YES"
            // mutually exclusive with ENABLE_XOJIT_PREVIEWS
            overrides["ENABLE_PREVIEWS"] = "NO"
            // XOJIT previews would otherwise split the app into a stub executable + debug dylib
            overrides["ENABLE_DEBUG_DYLIB"] = "NO"
            // route calls through stubs so that reloaded symbols can be interposed
            targetLinkerFlags += " -Xlinker -interposable"
            // https://kyleye.top/posts/debugreplaceableview-multiple-type-erasers/
            // https://www.guardsquare.com/blog/behind-swiftui-previews
            overrides["SWIFT_ENABLE_OPAQUE_TYPE_ERASURE"] = "YES"
            targetSwiftFlags += " -Xfrontend -enable-private-imports"
        }
        // Only override deployment targets when the triple explicitly includes a version.
        // Otherwise each package retains the deployment targets from its manifest.
        if let setting = targetInfo.deploymentTargetSettingName, let version = targetInfo.deploymentTarget {
            overrides[setting] = version
        }

        switch description.configuration {
        case .debug:
            parameters.configurationName = "Debug"
            parameters.action = "build"
            if !description.hotReloadable {
                // Xcode turns on XOJIT previews for every Debug build, so apps ship as a stub
                // executable + <name>.debug.dylib + __preview.dylib; do the same for a 1:1 bundle.
                overrides.merge(["ENABLE_XOJIT_PREVIEWS": "YES", "ENABLE_PREVIEWS": "NO"]) { $1 }
            }
        case .release:
            parameters.configurationName = "Release"
            parameters.action = "install"
            overrides["DSTROOT"] = xtoolDir.appending(path: ".xtool-tmp/Install/\(description.triple)").path
            overrides["INSTALL_PATH"] = "/"
        }

        #if !os(macOS)
        let bundle = sessionManager.darwinSDK.bundle.path
        overrides.merge(settingsWithoutMissingTools) { $1 }
        // equivalent of our SwiftPM-era `toolset.json` config
        let bin = "\(bundle)/toolset/bin"
        let emulatedBin = "\(bundle)/toolset/xtool-emulated"
        overrides["PBXCP_BITCODE_STRIP_TOOL[__destination_platform=YES]"] = "\(emulatedBin)/bitcode_strip"
        overrides["ALTERNATE_LINKER[__destination_platform=YES]"] = "lld"
        // through LinkerTool, for what lld can't do yet (see there)
        overrides["ALTERNATE_LINKER_PATH[__destination_platform=YES]"] = "\(emulatedBin)/ld64.lld"
        overrides["AR[__destination_platform=YES]"] = "\(bin)/llvm-lib"
        overrides["LIBTOOL[__destination_platform=YES]"] = "\(bin)/llvm-lib"
        let developerDir = sessionManager.darwinSDK.developerDirectory.path
        let swiftResourceDir = "\(developerDir)/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift"
        overrides["SWIFT_RESOURCE_DIR[__destination_platform=YES]"] = swiftResourceDir
        overrides["SWIFT_LIBRARY_PATH[__destination_platform=YES]"] = "\(swiftResourceDir)/$(PLATFORM_NAME)"
        let hostClangResources = runtimeResourcePath.appending("clang")
        // Compile with the host's intrinsic headers...
        overrides["CLANG_RESOURCE_DIR[__destination_platform=YES]"] = hostClangResources.string
        // ...but at link time, point to Apple's Darwin compiler runtimes (incl OS availability helpers)
        // from the Xcode toolchain.
        overrides["CLANG_RESOURCE_DIR_CLANG[__destination_platform=YES]"] = "\(swiftResourceDir)/clang"
        overrides["CLANG_RESOURCE_DIR_SWIFTC[__destination_platform=YES]"] = "\(swiftResourceDir)/clang"
        // Use OpenAppleMacrosServer, which reimplements Apple's proprietary macros.
        // Also explicitly enable cross-import-overlays: they're on by default in Apple Swift
        // but off by default in OSS Swift.
        targetSwiftFlags += " " + """
        -external-plugin-path "\(Self.macroPlugins(bundle))#\(Self.macroServer(bundle))" \
        -Xfrontend -enable-cross-import-overlays \
        \(Self.swiftCXXFlags)
        """
        // projects can check this to determine that they're being built with xtool (xtool 2.0)
        overrides["XTL_BUILD"] = "YES"
        overrides.merge(Self.xcodeSettings(sessionManager.darwinSDK).merging(Self.cxxHeaderSettings) { $1 }) { $1 }
        #if os(Android)
        // Clang explicit modules scan dependencies through libclang's experimental scanner API,
        // which only Apple's/swiftlang's clang has; Termux's libclang.so is upstream LLVM.
        // Implicit modules compile the same objects.
        overrides["CLANG_ENABLE_EXPLICIT_MODULES"] = "NO"
        // Termux's compiler lays out iOS types the Android way; use xtool's corrected copy.
        if let darwinSwiftc {
            overrides["SWIFT_EXEC[__destination_platform=YES]"] = darwinSwiftc
        }
        #endif
        #endif

        overrides["OTHER_LDFLAGS[__destination_platform=YES]"] = targetLinkerFlags
        overrides["OTHER_SWIFT_FLAGS[__destination_platform=YES]"] = targetSwiftFlags

        var overridesTable = SWBSettingsTable()
        for (key, value) in overrides {
            overridesTable.set(value: value, for: key)
        }
        parameters.overrides.synthesized = overridesTable

        var request = SWBBuildRequest()
        request.parameters = parameters
        request.useImplicitDependencies = description.targetSelection?.buildImplicitDependencies ?? true
        request.configuredTargets = description.targetSelection?.buildTargets.map {
            SWBConfiguredTarget(guid: $0.value)
        } ?? []
        request.setDerivedDataPath(xtoolDir.appending(path: ".xtool-tmp/DerivedData"))
        return request
    }

    func close() async {
        if let buildDescriptionID {
            self.buildDescriptionID = nil
            await sessionManager.session.releaseBuildDescription(id: buildDescriptionID)
        }
        await sessionManager.close()
    }

    func mainProductGUID() throws -> String {
        if let targetSelection = description.targetSelection { return targetSelection.application.value }
        let apps = description.pif.workspace.projects.flatMap(\.targets).compactMap { base -> XPIF.Target? in
            guard case let .target(target) = base, target.productType == .application else { return nil }
            return target
        }
        guard apps.count == 1, let app = apps.first else {
            throw Console.Error("""
                Expected one application target in Xcode project or workspace, found \(apps.count). \
                Select an application with --scheme or 'scheme' in xtool.yml.
                """)
        }
        return app.id.value
    }

    // TODO: swb: use product info request
    func mainProductDetails() async throws -> (productName: String, bundleID: String, output: URL) {
        let guid = try mainProductGUID()
        // PBX product references can have stale names. Resolve the actual output with Swift Build,
        // including configuration, SDK conditions, xcconfigs, and build setting expressions.
        let fullProductName = try await sessionManager.session.evaluateMacroAsString(
            "FULL_PRODUCT_NAME", level: .target(guid),
            buildParameters: buildRequest.parameters,
            overrides: nil,
        )
        let bundleID = try await sessionManager.session.evaluateMacroAsString(
            "PRODUCT_BUNDLE_IDENTIFIER", level: .target(guid),
            buildParameters: buildRequest.parameters,
            overrides: nil,
        )
        let targetBuildDirectory = try await sessionManager.session.evaluateMacroAsString(
            "TARGET_BUILD_DIR", level: .target(guid),
            buildParameters: buildRequest.parameters,
            overrides: nil,
        )
        return (
            productName: fullProductName.withoutSuffix(".app"),
            bundleID: bundleID,
            output: URL(filePath: targetBuildDirectory).appending(path: fullProductName)
        )
    }

    /// A build setting of the main product (e.g. DEVELOPMENT_TEAM), as SwiftBuild resolves it.
    func mainProductSetting(_ name: String) async throws -> String {
        try await sessionManager.session.evaluateMacroAsString(
            name, level: .target(try mainProductGUID()),
            buildParameters: buildRequest.parameters,
            overrides: nil,
        )
    }

    func mainBuildRequest() throws -> SWBBuildRequest {
        var request = buildRequest
        if request.configuredTargets.isEmpty {
            request.configuredTargets = [SWBConfiguredTarget(guid: try mainProductGUID())]
        }
        return request
    }

    func createBuildOperation() async throws -> SWBBuildOperation {
        try await sessionManager.createBuildOperation(request: mainBuildRequest())
    }

    struct SourceFile: Sendable {
        var path: String
        var language: SWBSourceLanguage?
        var target: SWBConfiguredTargetIdentifier
        /// The toolchain used to build `target`, if known.
        var toolchain: String?
    }

    /// The source files of every target in the main build.
    func sourceFiles() async throws -> [SourceFile] {
        let buildDescription = try await retainedBuildDescription()
        let request = try mainBuildRequest()
        let targets = try await sessionManager.session.configuredTargets(
            buildDescription: buildDescription,
            buildRequest: request
        )
        let toolchains = Dictionary(
            targets.map { ($0.identifier, $0.toolchain?.pathString) },
            uniquingKeysWith: { first, _ in first }
        )
        return try await sessionManager.session.sources(
            of: targets.map(\.identifier),
            buildDescription: buildDescription,
            buildRequest: request
        ).flatMap { info in
            info.sourceFiles.map {
                SourceFile(
                    path: $0.path.pathString,
                    language: $0.language,
                    target: info.configuredTarget,
                    toolchain: toolchains[info.configuredTarget] ?? nil
                )
            }
        }
    }

    struct RecompileCommand: Sendable {
        /// The frontend invocation, starting with the frontend executable.
        var commandLine: [String]
        /// Where `commandLine` writes the object file.
        var objectFile: String
        /// The SDK and target triple to link `objectFile` against.
        var sdk: String
        var target: String
    }

    /// A frontend command that recompiles `file` in the context of its module in the main build.
    ///
    /// Requires `hotReloadable`.
    func recompileCommand(for file: SourceFile) async throws -> RecompileCommand {
        let guid = file.target.targetGUID.rawValue
        // XOJIT preview "thunks" are the original file compiled as the primary file of its module.
        let infos = try await sessionManager.generatePreviewInfo(
            request: mainBuildRequest(),
            targetID: guid,
            sourceFile: file.path,
            thunkVariantSuffix: "xtool"
        )
        guard let info = infos.first(where: { !$0.compileCommandLine.isEmpty }) else {
            throw Console.Error("Could not determine compile command for \(file.path)")
        }
        return RecompileCommand(
            commandLine: info.compileCommandLine,
            objectFile: info.thunkObjectFile,
            sdk: try await evaluate("SDKROOT", target: guid, arch: info.architecture),
            // what the Swift compiler spec passes as -target
            target: try await evaluate("SWIFT_TARGET_TRIPLE", target: guid, arch: info.architecture)
        )
    }

    private func evaluate(_ macro: String, target guid: String, arch: String) async throws -> String {
        try await sessionManager.session.evaluateMacroAsString(
            macro, level: .target(guid),
            buildParameters: buildRequest.parameters,
            // only set per-arch during task construction
            overrides: ["CURRENT_ARCH": arch],
        )
    }

    private func retainedBuildDescription() async throws -> SWBBuildDescriptionID {
        if let buildDescriptionID { return buildDescriptionID }
        // after a build, this is served from Swift Build's build description cache
        let operation = try await sessionManager.createRetainedBuildDescriptionOperation(
            request: mainBuildRequest()
        )
        var id: SWBBuildDescriptionID?
        for await event in try await operation.start() {
            if case .reportBuildDescription(let info) = event {
                id = SWBBuildDescriptionID(info.buildDescriptionID)
            }
        }
        await operation.waitForCompletion()
        guard operation.state == .succeeded, let id else {
            throw Console.Error("Failed to compute build description")
        }
        // a concurrent call may have beaten us to it
        if let buildDescriptionID {
            await sessionManager.session.releaseBuildDescription(id: id)
            return buildDescriptionID
        }
        buildDescriptionID = id
        return id
    }
}

extension SWBBuildRequest {
    fileprivate mutating func setDerivedDataPath(_ derivedDataPath: URL) {
        let arenaInfo = SWBArenaInfo(
            derivedDataPath: derivedDataPath.path,
            buildProductsPath: derivedDataPath.appendingPathComponent("Products").path,
            buildIntermediatesPath: derivedDataPath.appendingPathComponent("Intermediates.noindex").path,
            pchPath: derivedDataPath.path,
            indexRegularBuildProductsPath: nil,
            indexRegularBuildIntermediatesPath: nil,
            indexPCHPath: derivedDataPath.path,
            indexDataStoreFolderPath: derivedDataPath.path,
            indexEnableDataStore: parameters.arenaInfo?.indexEnableDataStore ?? false
        )

        parameters.arenaInfo = arenaInfo
        configuredTargets = configuredTargets.map { configuredTarget in
            var configuredTarget = configuredTarget
            configuredTarget.parameters?.arenaInfo = arenaInfo
            return configuredTarget
        }
    }
}
