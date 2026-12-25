import XCLIUtils
import Foundation
import ArgumentParser
import PackLib
import XcodeProjects
import XKit
import Dependencies
import XUtils

struct PackOperation {
    struct BuildOptions: ParsableArguments {
        @Option(
            name: .shortAndLong,
            help: "Build with configuration"
        ) var configuration: BuildConfiguration = .debug

        @Option(
            help: ArgumentHelp(
                "Xcode project to build: an .xcodeproj, an .xcworkspace or an XcodeGen project.yml",
                discussion: """
                By default, xtool builds the Swift package in the current directory if it has an \
                xtool.yml, and otherwise the Xcode project it finds there.
                """,
                valueName: "path"
            )
        ) var project: String?

        @Option(help: "Build the app that this Xcode scheme runs")
        var scheme: String?

        @Flag(help: ArgumentHelp(
            "Build with SwiftBuild, Xcode's own build engine (experimental)",
            discussion: """
            Instead of turning an Xcode project into a Swift package. Also on with XTL_XCODE_BUILD=swiftbuild. \
            Supports .xcodeproj, .xcworkspace, XcodeGen's project.yml and Package.swift.
            """
        ))
        var swiftbuild = false

        var usesSwiftBuild: Bool {
            swiftbuild || ProcessInfo.processInfo.environment["XTL_XCODE_BUILD"] == "swiftbuild"
        }

        @Option(help: "Build this app target of the Xcode project")
        var target: String?

        @Option(
            help: ArgumentHelp(
                "Build like this Xcode version does, e.g. 26.3",
                discussion: """
                iOS decides parts of an app's look (e.g. how the tab bar draws a search tab) from \
                the SDK version recorded in the app. xtool records the iOS SDK version that this \
                Xcode ships instead of the installed SDK's. By default it comes from the project: \
                an .xcode-version file, XcodeGen's options.xcodeVersion, the .xcodeproj, or \
                xcodeVersion in xtool.yml. The XTOOL_XCODE_VERSION environment variable sets it too.
                """,
                valueName: "version"
            )
        ) var xcodeVersion: String?

        @Option(
            help: ArgumentHelp(
                "Record this iOS SDK version in the app (e.g. 26.2) instead of the installed SDK's",
                valueName: "version"
            )
        ) var sdkVersion: String?

        init() {}

        init(configuration: BuildConfiguration) {
            self.configuration = configuration
        }
    }

    static let defaultTriple = "arm64-apple-ios"

    var triple: String?
    var buildOptions = BuildOptions(configuration: .debug)
    var xcode = false

    /// What to build in the current directory.
    enum Source {
        case package
        case xcodeProject(URL)
    }

    func source() throws -> Source {
        if let project = buildOptions.project {
            return .xcodeProject(URL(fileURLWithPath: project))
        }

        // TODO: support running inside a child directory
        let contents = try FileManager.default.contentsOfDirectory(atPath: ".").sorted()
        let hasPackage = contents.contains("Package.swift")
            || contents.contains(where: { $0.hasPrefix("Package@") && $0.hasSuffix(".swift") })
        if hasPackage && (contents.contains("xtool.yml") || xcode) {
            return .package
        }

        // An XcodeGen spec is the source of truth for the .xcodeproj it generates.
        if let spec = ["project.yml", "project.yaml"].first(where: contents.contains) {
            return .xcodeProject(URL(fileURLWithPath: spec))
        }
        for ext in ["xcworkspace", "xcodeproj"] {
            let matches = contents.filter { $0.hasSuffix(".\(ext)") }
            if matches.count > 1 {
                throw Console.Error("""
                Found several .\(ext) files (\(matches.joined(separator: ", "))). \
                Pick one with --project.
                """)
            }
            if let match = matches.first {
                return .xcodeProject(URL(fileURLWithPath: match))
            }
        }
        if hasPackage {
            return .package
        }
        throw Console.Error("Could not find Package.swift or an Xcode project in this directory.")
    }

    struct Output {
        /// The built .app (or the generated .xcodeproj).
        var url: URL
        /// The team the project asks to sign with (DEVELOPMENT_TEAM or xtool.yml teamID).
        var teamID: String?
    }

    @discardableResult
    func run() async throws -> Output {
        switch try source() {
        case .package:
            try await EnsureSDKOperation(quiet: true).run()
            return try await runPackage()
        case .xcodeProject(let url):
            if xcode {
                throw Console.Error("\(url.lastPathComponent) is already an Xcode project.")
            }
            return try await runXcodeProject(url)
        }
    }

    private func runPackage() async throws -> Output {
        d.out.print("Planning...")

        let schema: PackSchema
        let configPath = URL(fileURLWithPath: "xtool.yml")
        if FileManager.default.fileExists(atPath: configPath.path) {
            schema = try await PackSchema(url: configPath)
        } else {
            schema = .default
            d.out.print("""
            warning: Could not locate configuration file '\(configPath.path)'. Using default \
            configuration with 'com.example' organization ID.
            """)
        }

        await LSPConfig.tryEnsure(using: schema)

        if buildOptions.usesSwiftBuild && !xcode {
            return try await runWithSwiftBuild(URL(fileURLWithPath: "Package.swift"))
        }

        let sdk = chooseSDK(schema: schema, graph: nil, directory: URL(fileURLWithPath: "."))
        return Output(url: try await pack(schema: schema, sdk: sdk), teamID: schema.teamID)
    }

    /// Builds an app target of an Xcode project by turning it into a Swift package
    /// (in `xtool/.xtool-xcode`) and building that like any xtool project.
    private func runXcodeProject(_ url: URL) async throws -> Output {
        if buildOptions.usesSwiftBuild {
            return try await runWithSwiftBuild(url)
        }
        let configuration = buildOptions.configuration == .debug ? "Debug" : "Release"
        d.out.print("Reading \(url.lastPathComponent)...")
        let graph = try XcodeBuildGraph(contentsOf: url, configuration: configuration)
        let app = try XcodeProjectPlanner.selectAppTarget(
            in: graph,
            scheme: buildOptions.scheme,
            target: buildOptions.target
        )

        let projectRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let xtoolDir = projectRoot.appendingPathComponent("xtool", isDirectory: true)
        try FileManager.default.createDirectory(at: xtoolDir, withIntermediateDirectories: true)
        // Keep build products out of the project's git repository.
        let gitignore = xtoolDir.appendingPathComponent(".gitignore")
        if !FileManager.default.fileExists(atPath: gitignore.path) {
            try? Data("*\n".utf8).write(to: gitignore)
        }

        d.out.print("Planning \(app.name) (\(graph.configuration)) from \(url.lastPathComponent)...")
        let generated = try XcodeProjectPlanner(
            graph: graph,
            outputDirectory: xtoolDir.appendingPathComponent(".xtool-xcode", isDirectory: true),
            warn: { d.out.print("warning: \($0)") }
        ).generate(appTarget: app)

        try await EnsureSDKOperation(quiet: true).run()
        let sdk = chooseSDK(schema: nil, graph: graph, directory: projectRoot)

        // Planner and Packer work on the package in the current directory.
        let fileManager = FileManager.default
        guard fileManager.changeCurrentDirectoryPath(generated.packageDirectory.path) else {
            throw Console.Error("Could not enter \(generated.packageDirectory.path)")
        }
        defer { _ = fileManager.changeCurrentDirectoryPath(projectRoot.path) }

        let bundle = try await pack(
            schema: generated.schema,
            sdk: sdk,
            scripts: (generated.scripts, generated.builtProductsDirectory)
        )
        let destination = xtoolDir.appendingPathComponent(bundle.lastPathComponent)
        try? fileManager.removeItem(at: destination)
        try fileManager.moveItem(at: bundle.absoluteURL, to: destination)
        return Output(url: destination, teamID: generated.schema.teamID)
    }

    private func pack(
        schema: PackSchema,
        sdk: SDKChoice,
        scripts: (XcodeBuildScripts, builtProductsDirectory: URL)? = nil
    ) async throws -> URL {
        var buildSettings = try await BuildSettings(
            configuration: buildOptions.configuration,
            triple: triple ?? Self.defaultTriple,
            options: [],
            darwinSDK: sdk.sdk
        )
        buildSettings.sdkOverride = sdk.override

        // An Xcode project's Run Script phases, at their place in the build.
        let runScripts = xcode ? nil : scripts.flatMap { $0.0.isEmpty ? nil : $0 }
        var scriptContext: XcodeBuildScripts.Context?
        if let runScripts {
            let context = XcodeBuildScripts.Context(
                sdk: buildSettings.darwinSDK ?? (try? DarwinSDK.current()),
                builtProductsDirectory: runScripts.builtProductsDirectory,
                xtoolExecutable: Self.xtoolExecutable()
            )
            try await runScripts.0.run(.beforeCompile, context: context)
            scriptContext = context
        }

        let planner = Planner(
            buildSettings: buildSettings,
            schema: schema
        )
        let plan = try await StepTimer.measure("Plan") { try await planner.createPlan() }

        if xcode {
            return try await XcodePacker(plan: plan).createProject()
        }

        let packer = Packer(
            buildSettings: buildSettings,
            plan: plan
        )
        let bundle = try await packer.pack()
        if let runScripts, var context = scriptContext {
            context.appBundle = bundle.absoluteURL
            context.compiledModulesDirectory = packer.binDirectory.absoluteURL
            try await runScripts.0.run(.afterCompile, context: context)
        }

        let productsWithEntitlements = plan
            .allProducts
            .compactMap { p in p.entitlementsPath.map { (p, $0) } }
        if !productsWithEntitlements.isEmpty {
            let mapping = try await withThrowingTaskGroup(of: (URL, Data).self) { group in
                for (product, path) in productsWithEntitlements {
                    group.addTask {
                        let entitlements = try await Data(reading: URL(fileURLWithPath: path))
                        return (product.directory(inApp: bundle), entitlements)
                    }
                }
                return try await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
            }
            d.out.print("Applying entitlements...")
            try await d.signer.sign(
                app: bundle,
                identity: .adhoc,
                entitlementMapping: mapping,
                deep: true,
                progress: { _ in }
            )
        }

        return bundle
    }
}

extension PackOperation {
    /// The running xtool executable, which build scripts reach through the `xcrun`,
    /// `PlistBuddy` and `ditto` stand-ins.
    static func xtoolExecutable() -> URL? {
        if let url = Bundle.main.executableURL, FileManager.default.isExecutableFile(atPath: url.path) {
            return url
        }
        let argument = ProcessInfo.processInfo.arguments.first ?? "xtool"
        if argument.contains("/") {
            return URL(fileURLWithPath: argument).standardizedFileURL
        }
        return (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map { URL(fileURLWithPath: String($0)).appendingPathComponent(argument) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// The SDK version the project in the current directory asks for, if there is a project
    /// and it names one. For commands other than builds (`xtool doctor`, `xtool sdk get`).
    static func projectSDKRequest() async -> (SDKVersionOverride, String)? {
        guard let options = try? BuildOptions.parse([]) else { return nil }
        return await PackOperation(buildOptions: options).projectSDKRequest()
    }

    private func projectSDKRequest() async -> (SDKVersionOverride, String)? {
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        switch try? source() {
        case .package:
            let config = URL(fileURLWithPath: "xtool.yml")
            let schema = FileManager.default.fileExists(atPath: config.path) ? try? await PackSchema(url: config) : nil
            return requestedSDK(schema: schema, graph: nil, directory: directory)
        case .xcodeProject(let url):
            let graph = try? XcodeBuildGraph(contentsOf: url, configuration: "Debug")
            return requestedSDK(schema: nil, graph: graph, directory: directory)
        case nil:
            return requestedSDK(schema: nil, graph: nil, directory: directory)
        }
    }

    /// The SDK version the project asks for, and where that comes from.
    func requestedSDK(schema: PackSchema?, graph: XcodeBuildGraph?, directory: URL) -> (SDKVersionOverride, String)? {
        let environment = ProcessInfo.processInfo.environment["XTOOL_XCODE_VERSION"].flatMap { $0.isEmpty ? nil : $0 }
        if let version = buildOptions.sdkVersion {
            return (SDKVersionOverride(sdkVersion: version, xcodeVersion: buildOptions.xcodeVersion), "--sdk-version")
        } else if let version = buildOptions.xcodeVersion {
            return (SDKVersionOverride(xcodeVersion: version), "--xcode-version")
        } else if let version = schema?.sdkVersion {
            return (SDKVersionOverride(sdkVersion: version, xcodeVersion: schema?.xcodeVersion), "sdkVersion in xtool.yml")
        } else if let version = schema?.xcodeVersion {
            return (SDKVersionOverride(xcodeVersion: version), "xcodeVersion in xtool.yml")
        } else if let version = environment {
            return (SDKVersionOverride(xcodeVersion: version), "XTOOL_XCODE_VERSION")
        } else if let version = ProjectXcodeVersion.fromFile(in: directory) {
            return (SDKVersionOverride(xcodeVersion: version), ".xcode-version")
        } else if let graph, let version = graph.xcodeVersion {
            let isXcodeFile = graph.url.pathExtension == "xcodeproj" || graph.url.pathExtension == "xcworkspace"
            let place = isXcodeFile
                ? "\(graph.url.lastPathComponent) (open it in that Xcode)"
                : "options.xcodeVersion in \(graph.url.lastPathComponent)"
            return (SDKVersionOverride(xcodeVersion: version), place)
        }
        return nil
    }

    /// The SDK a build uses, and the SDK version to record in the app if no installed SDK
    /// is the project's.
    struct SDKChoice {
        /// `nil` for the default SDK.
        var sdk: DarwinSDK?
        var override: SDKVersionOverride?
    }

    /// Picks the installed SDK of the project's Xcode version, without moving any SDK, so
    /// builds of projects that use different SDKs can run at the same time. When none is
    /// installed, the default SDK builds the app and the project's SDK version is recorded in it.
    func chooseSDK(schema: PackSchema?, graph: XcodeBuildGraph?, directory: URL) -> SDKChoice {
        #if os(macOS)
        // Xcode's own SDK is used on macOS.
        return SDKChoice(override: requestedSDK(schema: schema, graph: graph, directory: directory)?.0)
        #else
        let installedSDKs = ((try? DarwinSDK.installed()) ?? []).filter { $0.isActive || $0.isUpToDate() }
        let active = installedSDKs.first { $0.isActive }
        guard let (override, source) = requestedSDK(schema: schema, graph: graph, directory: directory) else {
            // Without a version, build with the newest SDK.
            let newest = installedSDKs.max { DarwinSDK.isOlder($0.iOSVersion ?? "0", than: $1.iOSVersion ?? "0") }
            if graph != nil, let chosen = newest ?? active {
                d.out.print("""
                warning: This project doesn't say which Xcode version builds it, so the app is built with \
                the SDK \(chosen.displayName). If you build it with another Xcode elsewhere, iOS may \
                draw parts of it differently (e.g. the tab bar). Fix it with one of these:
                  - name your Xcode version in the project:  echo <version> > .xcode-version
                  - or install the SDK of your Xcode:  xtool sdk install /path/to/Xcode_<version>.xip
                """)
            }
            return SDKChoice(sdk: newest)
        }
        let wanted = override.xcodeVersion.map { "Xcode \($0)" } ?? "iOS SDK \(override.sdkVersion)"
        if let match = installedSDKs.first(where: { $0.iOSVersion == override.sdkVersion }) {
            d.out.print("Building with the SDK \(match.displayName) (\(wanted), from \(source)).")
            return SDKChoice(sdk: match)
        }
        let xip = override.xcodeVersion.map { "Xcode_\($0).xip" } ?? "Xcode_<version>.xip"
        let newer = active?.xcodeVersion ?? active?.iOSVersion ?? "<version>"
        let others = installedSDKs.filter { !$0.isActive }.map(\.displayName)
        let otherList = others.isEmpty ? "" : " (also installed: \(others.joined(separator: ", ")))"
        d.out.print("""
        warning: This project uses \(wanted) (from \(source)), but no installed SDK matches: the default \
        SDK is \(active?.displayName ?? "unknown")\(otherList). xtool records iOS SDK \(override.sdkVersion) in \
        the app so iOS draws it like that Xcode's build, but the code is still compiled against the default \
        SDK. Fix it with one of these:
          - install that Xcode's SDK for an exact match:  xtool sdk install /path/to/\(xip)
          - or move the project to the default SDK: set the Xcode version in \(source) to \(newer)
        """)
        return SDKChoice(override: override)
        #endif
    }
}

struct DevXcodeCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "generate-xcode-project",
        abstract: "Generate Xcode project"
    )

    func run() async throws {
        let result = try await PackOperation(xcode: true).run()
        d.out.print("Wrote to \(result.url.path)")
    }
}

struct DevBuildCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "build",
        abstract: "Build app with SwiftPM",
        discussion: """
        This command builds the iOS app in the current directory: a SwiftPM-based app \
        (with an xtool.yml), or an app target of an Xcode project (.xcodeproj, .xcworkspace \
        or XcodeGen project.yml).
        """
    )

    @OptionGroup var packOptions: PackOperation.BuildOptions

    @Flag(
        name: .shortAndLong,
        help: "Codesign the built app",
    ) var sign = false

    @Flag(
        name: .shortAndLong,
        help: "Output a .ipa file instead of a .app"
    ) var ipa = false

    @Option(
        help: ArgumentHelp(
            "Custom target triple to build for",
            discussion: "Defaults to '\(PackOperation.defaultTriple)'"
        )
    ) var triple: String?

    @OptionGroup var teamOptions: SigningTeamOptions

    func run() async throws {
        let signingAuthToken: AuthToken?
        if sign {
            guard let token = try AuthToken.savedIfPresent() else {
                throw Console.Error("`build --sign` requires logging in with `xtool auth`")
            }
            signingAuthToken = token
        } else {
            signingAuthToken = nil
        }

        let output = try await PackOperation(
            triple: triple,
            buildOptions: packOptions
        ).run()
        let url = output.url

        if let signingAuthToken {
            let signing = try await SigningTeam.resolve(
                signingAuthToken,
                requested: teamOptions.team,
                project: output.teamID
            )
            await signing.warnAboutPaidEntitlements(in: url)
            let installDelegate = XToolInstallerDelegate()
            let installer = IntegratedInstaller(
                auth: signing.token.authData(),
                delegate: installDelegate
            )
            do {
                defer { d.out.print() }
                try await installer.signInPlace(app: url)
            } catch let error as CancellationError {
                throw error
            } catch {
                d.out.print("Error: \(error)")
                throw ExitCode.failure
            }
        }

        let finalURL: URL
        if ipa {
            @Dependency(\.zipCompressor) var compressor
            finalURL = url.deletingPathExtension().appendingPathExtension("ipa")
            let tmpDir = try TemporaryDirectory(name: "Payload")
            let payloadDir = tmpDir.url
            try FileManager.default.moveItem(at: url, to: payloadDir.appendingPathComponent(url.lastPathComponent))
            let ipaURL = try await compressor.compress(directory: payloadDir) { progress in
                if let progress {
                    let percent = Int(progress * 100)
                    d.out.print("\rPackaging... \(percent)%", terminator: "")
                } else {
                    d.out.print("\rPackaging...", terminator: "")
                }
            }
            d.out.print()
            try? FileManager.default.removeItem(at: finalURL)
            try FileManager.default.moveItem(at: ipaURL, to: finalURL)
        } else {
            finalURL = url
        }

        d.out.print("Wrote to \(finalURL.path)")
    }
}

struct DevRunCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "run",
        abstract: "Build and run app with SwiftPM",
        discussion: """
        This command deploys the iOS app in the current directory: a SwiftPM-based app \
        (with an xtool.yml), or an app target of an Xcode project (.xcodeproj, .xcworkspace \
        or XcodeGen project.yml).
        """
    )

    @OptionGroup var packOptions: PackOperation.BuildOptions

    #if os(macOS)
    @Flag(
        name: .shortAndLong,
        help: "Target the iOS Simulator"
    ) var simulator = false

    var triple: String? {
        if simulator {
            #if arch(arm64)
            return "arm64-apple-ios-simulator"
            #elseif arch(x86_64)
            return "x86_64-apple-ios-simulator"
            #else
            #error("Unsupported architecture")
            #endif
        }
        return nil
    }
    #else
    var triple: String? { nil }
    #endif

    @OptionGroup var connectionOptions: ConnectionOptions

    @OptionGroup var teamOptions: SigningTeamOptions

    @Flag(
        name: .shortAndLong,
        help: "Launch the app once it is installed (on iOS 17+, through the CoreDevice tunnel)"
    ) var launch = false

    func run() async throws {
        #if os(macOS)
        if !simulator { connectionOptions.searchEarly() }
        #else
        connectionOptions.searchEarly()
        #endif

        let built = try await PackOperation(triple: triple, buildOptions: packOptions).run()
        let output = built.url

        #if os(macOS)
        if simulator {
            try await SimInstallOperation(path: output).run()
            return
        }
        #endif

        let signing = try await SigningTeam.resolve(
            try AuthToken.saved(),
            requested: teamOptions.team,
            project: built.teamID
        )
        await signing.warnAboutPaidEntitlements(in: output)

        let client = try await StepTimer.measure("Find the device") {
            try await connectionOptions.client()
        }
        d.out.print("Installing to device: \(client.deviceName) (udid: \(client.udid))")

        let installDelegate = XToolInstallerDelegate()
        let installer = IntegratedInstaller(
            auth: signing.token.authData(),
            delegate: installDelegate
        )

        defer { d.out.print() }

        // Shared with the installer (connections are pooled): keeps the device connection and
        // its Wi-Fi heartbeat up from install through launch instead of tearing it down between.
        let heartbeat: Connection? = if launch { try await CoreDeviceSupport.heartbeat(for: client) } else { nil }
        defer { withExtendedLifetime(heartbeat) {} }

        let bundleID: String
        do {
            bundleID = try await installer.install(
                app: output,
                udid: client.udid,
                lookupMode: .only(client.connectionType),
                configureDevice: false,
                handover: .toXTool,
            )
        } catch let error as CancellationError {
            throw error
        } catch {
            d.out.print("\nError: \(error)")
            throw ExitCode.failure
        }

        if launch {
            d.out.print()
            try await LaunchCommand.launch(bundleID: bundleID, on: client)
        }
    }
}

struct DevCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "dev",
        abstract: "Build and run an xtool SwiftPM project",
        subcommands: [
            DevXcodeCommand.self,
            DevBuildCommand.self,
            DevRunCommand.self,
            CapabilitiesCommand.self,
            DevBSPCommand.self,
        ],
        defaultSubcommand: DevRunCommand.self
    )
}

extension BuildConfiguration: ExpressibleByArgument {}

#if os(macOS)
import Subprocess

struct SimInstallOperation {
    var path: URL

    // TODO: allow customizing this
    var simulator = "booted"

    func run() async throws {
        try await Subprocess.run(
            .path("/usr/bin/xcrun"),
            arguments: ["simctl", "install", simulator, path.path],
            output: .discarded
        )
        .checkSuccess()
        d.out.print("Installed to simulator")
    }
}
#endif
