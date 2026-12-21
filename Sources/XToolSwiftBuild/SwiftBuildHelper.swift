#if canImport(Android)
import Android
#endif
import ArgumentParser
import Dependencies
import Foundation
import PackLib
import XCLIUtils
import XEmulatedTools
import XUtils

/// `xtool-swb`: builds Xcode projects with SwiftBuild for `xtool dev build --swiftbuild`.
///
/// SwiftBuild (and its llbuild) is most of xtool's compile time and rarely changes, so it
/// lives in this separate executable, which CI builds only when its sources change. Xcode
/// also runs its build service (SWBBuildService) as a process of its own.
public enum SwiftBuildHelper {
    public static func main() async {
        TemporaryDirectory.prepare()
        let task = Task {
            do {
                @Dependency(\.shutdownRegistry) var shutdownRegistry
                defer { await shutdownRegistry.shutdown() }
                var command = try HelperCommand.parseAsRoot()
                if var asyncCommand = command as? AsyncParsableCommand {
                    try await asyncCommand.run()
                } else {
                    try command.run()
                }
            } catch where error is CancellationError || Task.isCancelled {
                d.out.print("Cancelled.", stream: .stderr)
                HelperCommand.exit()
            } catch {
                HelperCommand.exit(withError: error)
            }
        }
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT)
        source.setEventHandler { task.cancel() }
        source.resume()
        await task.value
    }

    /// Builds the app of an .xcodeproj or .xcworkspace with SwiftBuild, in this process
    /// (what `xtool-swb build` runs; an iOS xtool, which can't spawn helpers, can call it).
    public static func build(
        project: URL,
        root: URL,
        scheme: String?,
        configuration: BuildConfiguration,
        triple: String,
        output: URL
    ) async throws -> Result {
        let project = XToolProject.Xcode(base: .init(rootDirectory: root), container: project)
        let (pif, targetSelection) = try await XcodeBuildDescriber(
            project: project,
            scheme: scheme
        ).describe()
        let description = BuildDescription(
            directory: root,
            pif: pif,
            configuration: configuration,
            triple: triple,
            targetSelection: targetSelection
        )

        let coordinator = try await BuildCoordinator(description: description)
        let built: ProjectBuildResult
        do {
            built = try await ProjectBuildOperation(
                buildCoordinator: coordinator,
                verbose: ProcessInfo.processInfo.environment["XTL_VERBOSE"] == "1",
                outputDirectory: output
            ).run()
        } catch {
            await coordinator.close()
            throw error
        }
        let teamID = try? await coordinator.mainProductSetting("DEVELOPMENT_TEAM")
        await coordinator.close()
        return Result(app: built.url.path, teamID: teamID.flatMap { $0.isEmpty ? nil : $0 })
    }

    /// What `build` writes to `--result`.
    public struct Result: Codable, Sendable {
        public var app: String
        public var teamID: String?
    }
}

private struct HelperCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "xtool-swb",
        abstract: "SwiftBuild helper of xtool (run through `xtool dev build --swiftbuild`)",
        subcommands: [HelperBuildCommand.self, HelperEmulateToolCommand.self]
    )
}

private struct HelperBuildCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "build",
        abstract: "Build the app of an .xcodeproj or .xcworkspace",
    )

    @Option(help: "The .xcodeproj or .xcworkspace to build")
    var project: String

    @Option(help: "The project's root directory")
    var root: String

    @Option var scheme: String?

    @Option var configuration: String = BuildConfiguration.debug.rawValue

    @Option var triple: String

    @Option(help: "Where the built app is copied")
    var output: String

    @Option(help: "Where to write the result (JSON)")
    var result: String

    func run() async throws {
        guard let configuration = BuildConfiguration(rawValue: configuration) else {
            throw Console.Error("Unknown configuration '\(configuration)'")
        }
        let summary = try await SwiftBuildHelper.build(
            project: URL(fileURLWithPath: project),
            root: URL(fileURLWithPath: root, isDirectory: true),
            scheme: scheme,
            configuration: configuration,
            triple: triple,
            output: URL(fileURLWithPath: output, isDirectory: true)
        )
        try JSONEncoder().encode(summary).write(to: URL(fileURLWithPath: result))
    }
}

/// Tools SwiftBuild runs from disk (`strip`, `bitcode_strip`) reach the helper through
/// shims that run `$XTL_LOOPBACK_PATH _emulate <tool>`.
private struct HelperEmulateToolCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "_emulate",
        abstract: "Emulate a build tool",
        shouldDisplay: false,
    )

    @Argument var toolName: String

    @Argument(parsing: .captureForPassthrough)
    var arguments: [String] = []

    func run() async throws {
        #if !os(macOS)
        if let command = try ScriptTools.command(tool: toolName, arguments: arguments) {
            try ScriptTools.become(command)
        }
        #endif
        try await d.emulatedTools.runAsCommand(toolName: toolName, arguments: arguments)
    }
}
