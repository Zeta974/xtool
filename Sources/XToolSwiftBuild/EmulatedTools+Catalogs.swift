#if !os(macOS)
import AssetKit
import Foundation
import XEmulatedTools
import PackLib

/// Compiles asset catalogs with AssetKit in place of Xcode's `actool` (as xtool 2.0's
/// `AssetCatalogTool`). `--compile` goes through PackLib's ``AssetCatalogBuilder``, the
/// same compiler as the converter path, so both paths produce the same `Assets.car`.
struct AssetCatalogTool: EmulatedTool {
    var name: String { "actool" }

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        let directory = URL(
            fileURLWithPath: workingDirectory ?? FileManager.default.currentDirectoryPath,
            isDirectory: true
        )
        // Like actool, ACTool reports everything (including errors) on stdout.
        do {
            var tool = try ACTool(arguments: Array(commandLine.dropFirst()))
            tool.compiler = BuilderCompiler()
            let stdout = try await tool.run(workingDirectory: directory)
            return .result(status: .exit(0), stdout: stdout, stderr: Data())
        } catch {
            return .result(status: .exit(error.exitCode), stdout: error.output, stderr: Data())
        }
    }
}

private struct BuilderCompiler: ACToolCompiler {
    func compile(
        catalogs: [URL],
        appIcon: String?,
        deploymentTarget: String,
        targetDevices: Set<TargetDevice>,
        outputDirectory: URL
    ) async throws -> ACToolCompileResult {
        let warnings = WarningCollector()
        let builder = AssetCatalogBuilder(
            deploymentTarget: deploymentTarget,
            targetDevices: targetDevices,
            includeAppIcon: appIcon != nil,
            appIconName: appIcon,
            warn: { warnings.add($0) }
        )
        var output = try await builder.compile(catalogs: catalogs, into: outputDirectory)
        // ACTool adds these from --accent-color / --widget-background-color, as actool does;
        // the builder guesses them for the converter path, which has no such flags.
        output.infoPlistAdditions["NSAccentColorName"] = nil
        output.infoPlistAdditions["NSWidgetBackgroundColorName"] = nil
        return ACToolCompileResult(
            infoPlistAdditions: output.infoPlistAdditions,
            outputFiles: output.outputFiles,
            warnings: warnings.all
        )
    }
}

private final class WarningCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var warnings: [String] = []

    func add(_ warning: String) {
        lock.withLock { warnings.append(warning) }
    }

    var all: [String] {
        lock.withLock { warnings }
    }
}
#endif

#if !os(macOS)
import StringCatalogs

/// Xcode's `xcstringstool` (string catalogs), as in xtool 2.0.
struct XCStringsEmulatedTool: EmulatedTool {
    var name: String { "xcstringstool" }

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        let result = try await XCStringsTool().execute(
            commandLine: commandLine,
            workingDirectory: workingDirectory,
            environment: environment
        )
        return .result(status: .exit(result.status), stdout: result.stdout, stderr: result.stderr)
    }
}
#endif

#if !os(macOS)
/// Xcode's `appintentsmetadataprocessor`: writes `Metadata.appintents` from the compiler's
/// `.swiftconstvalues`, with the converter path's generator.
struct AppIntentsMetadataTool: EmulatedTool {
    var name: String { "appintentsmetadataprocessor" }

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        let directory = URL(
            fileURLWithPath: workingDirectory ?? FileManager.default.currentDirectoryPath,
            isDirectory: true
        )
        do {
            let processor = try AppIntentsMetadataProcessor(
                arguments: Array(commandLine.dropFirst()),
                workingDirectory: directory
            )
            let result = try processor.run()
            let stderr = result.warnings.map { "warning: \($0)\n" }.joined()
            return .result(status: .exit(0), stdout: Data(), stderr: Data(stderr.utf8))
        } catch {
            return .result(status: .exit(1), stdout: Data(), stderr: Data("error: \(error)\n".utf8))
        }
    }
}

/// Xcode's `appshortcutstringsprocessor` only checks that `AppShortcuts.xcstrings` matches
/// the App Shortcuts in `Metadata.appintents` (it writes nothing); not checked yet.
struct AppShortcutStringsTool: EmulatedTool {
    var name: String { "appshortcutstringsprocessor" }

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        // SwiftBuild reads the validation results as a JSON array from stdout.
        .result(status: .exit(0), stdout: Data("[\n]\n".utf8), stderr: Data())
    }
}

/// Xcode's `appintentsnltrainingprocessor`: writes the App Shortcut phrases
/// (`root.ssu.yaml`); Siri's compiled `nlu.appintents` isn't generated yet.
struct AppIntentsTrainingTool: EmulatedTool {
    var name: String { "appintentsnltrainingprocessor" }

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        let directory = URL(
            fileURLWithPath: workingDirectory ?? FileManager.default.currentDirectoryPath,
            isDirectory: true
        )
        do {
            let processor = try AppIntentsTrainingProcessor(
                arguments: Array(commandLine.dropFirst()),
                workingDirectory: directory
            )
            let stderr = try processor.run().warnings.map { "warning: \($0)\n" }.joined()
            return .result(status: .exit(0), stdout: Data(), stderr: Data(stderr.utf8))
        } catch {
            return .result(status: .exit(1), stdout: Data(), stderr: Data("error: \(error)\n".utf8))
        }
    }
}
#endif
