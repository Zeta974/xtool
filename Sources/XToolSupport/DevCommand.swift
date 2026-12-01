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

        @Option(help: "Build this app target of the Xcode project")
        var target: String?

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

        return Output(url: try await pack(schema: schema), teamID: schema.teamID)
    }

    /// Builds an app target of an Xcode project by turning it into a Swift package
    /// (in `xtool/.xtool-xcode`) and building that like any xtool project.
    private func runXcodeProject(_ url: URL) async throws -> Output {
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

        // Planner and Packer work on the package in the current directory.
        let fileManager = FileManager.default
        guard fileManager.changeCurrentDirectoryPath(generated.packageDirectory.path) else {
            throw Console.Error("Could not enter \(generated.packageDirectory.path)")
        }
        defer { _ = fileManager.changeCurrentDirectoryPath(projectRoot.path) }

        let bundle = try await pack(schema: generated.schema)
        let destination = xtoolDir.appendingPathComponent(bundle.lastPathComponent)
        try? fileManager.removeItem(at: destination)
        try fileManager.moveItem(at: bundle.absoluteURL, to: destination)
        return Output(url: destination, teamID: generated.schema.teamID)
    }

    private func pack(schema: PackSchema) async throws -> URL {
        let buildSettings = try await BuildSettings(
            configuration: buildOptions.configuration,
            triple: triple ?? Self.defaultTriple,
            options: []
        )

        let planner = Planner(
            buildSettings: buildSettings,
            schema: schema
        )
        let plan = try await planner.createPlan()

        if xcode {
            return try await XcodePacker(plan: plan).createProject()
        }

        let packer = Packer(
            buildSettings: buildSettings,
            plan: plan
        )
        let bundle = try await packer.pack()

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

        let client = try await connectionOptions.client()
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
