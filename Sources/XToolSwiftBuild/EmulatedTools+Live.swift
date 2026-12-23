import Dependencies
import Foundation
import PackLib
import Subprocess
import XEmulatedTools
import XUtils

// MARK: - Tools

extension EmulatedTools {
    /// The tools `xtool-swb` emulates.
    static let live = EmulatedTools({
        var tools: [any EmulatedTool] = [
            SwiftCompilerTool(),
            MetalTool(),
        ]
        #if !os(macOS)
        tools += [
            LSRegisterTool(),
            EmbeddedBinaryValidationTool(),
            ObjcopyTool(mode: .strip),
            ObjcopyTool(mode: .bitcodeStrip),
            ChmodTool(),
            // XKit's signer lives in xtool, not in this helper.
            XToolForwardedTool(name: "codesign"),
            DerqTool(),
            AssetCatalogTool(),
            XCStringsEmulatedTool(),
            StoryboardTool(),
            DataModelCompilerTool(),
            AppIntentsMetadataTool(),
            AppIntentsTrainingTool(),
            AppShortcutStringsTool(),
            LinkerTool(),
            LipoTool(),
            DittoTool(),
            CarthageTool(),
        ]
        #endif
        return tools
    }())
}

private enum EmulatedToolsKey: DependencyKey {
    static let liveValue = EmulatedTools.live
    static let testValue = EmulatedTools([])
}

extension DependencyValues {
    var emulatedTools: EmulatedTools {
        get { self[EmulatedToolsKey.self] }
        set { self[EmulatedToolsKey.self] = newValue }
    }
}

/// A tool that xtool emulates (`xtool _emulate <tool>`), for tools that need parts of xtool
/// this helper doesn't link. xtool passes its path in `XTL_XTOOL_PATH`.
private struct XToolForwardedTool: EmulatedTool {
    let name: String

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        guard let xtool = ProcessInfo.processInfo.environment["XTL_XTOOL_PATH"] else {
            return .result(
                status: .exit(1),
                stdout: Data(),
                stderr: Data("\(name): XTL_XTOOL_PATH isn't set (xtool-swb runs from xtool)\n".utf8)
            )
        }
        return try await Subprocess.run(
            .path(FilePath(xtool)),
            arguments: Arguments(["_emulate", name] + commandLine.dropFirst()),
            environment: Environment(environment),
            workingDirectory: workingDirectory.map { FilePath($0) },
            output: .data(limit: .max),
            error: .data(limit: .max),
        )
        .emulatedToolResult
    }
}

private struct LSRegisterTool: EmulatedTool {
    var name: String { "lsregister" }

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        .result(status: .exit(0), stdout: Data(), stderr: Data())
    }
}

private struct EmbeddedBinaryValidationTool: EmulatedTool {
    var name: String { "embeddedBinaryValidationUtility" }

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        .result(status: .exit(0), stdout: Data(), stderr: Data())
    }
}

private struct ObjcopyTool: EmulatedTool {
    enum Mode {
        case strip
        case bitcodeStrip

        var name: String {
            switch self {
            case .strip: "strip"
            case .bitcodeStrip: "bitcode_strip"
            }
        }
    }

    let mode: Mode
    var name: String { mode.name }

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        let remaining = commandLine.dropFirst().filter { $0 != "-no_atom_info" }
        return try await Subprocess.run(
            .name("llvm-objcopy"),
            arguments: Arguments(
                executablePathOverride: name,
                remainingValues: remaining,
            ),
            environment: Environment(environment),
            workingDirectory: workingDirectory.map { FilePath($0) },
            output: .data(limit: .max),
            error: .data(limit: .max),
        )
        .emulatedToolResult
    }
}

/// Apple's Metal compiler and linker, see ``MetalToolchain``.
private struct MetalTool: EmulatedTool {
    var name: String { "metal" }

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        do {
            let result = try await MetalInvocation(
                arguments: Array(commandLine.dropFirst()),
                workingDirectory: workingDirectory.map { URL(fileURLWithPath: $0, isDirectory: true) },
                sdkRoot: environment["SDKROOT"]
            ).run()
            return .result(
                status: result.status.emulatedToolExitStatus,
                stdout: Data(),
                stderr: Data(result.output.utf8)
            )
        } catch {
            return .result(status: .exit(1), stdout: Data(), stderr: Data("error: \(error)\n".utf8))
        }
    }
}

private struct ChmodTool: EmulatedTool {
    var name: String { "chmod" }

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        var remaining = Array(commandLine.dropFirst())
        // SetAttributesSpec conditions the -H flag on whether the target is Darwin, rather
        // than whether the host is Darwin
        if let index = remaining.firstIndex(of: "-RH") {
            remaining[index] = "-R"
        }
        return try await Subprocess.run(
            .name("chmod"),
            arguments: Arguments(remaining),
            environment: Environment(environment),
            workingDirectory: workingDirectory.map { FilePath($0) },
            output: .data(limit: .max),
            error: .data(limit: .max),
        )
        .emulatedToolResult
    }
}

extension Environment {
    init(_ dictionary: [String: String]) {
        self = .custom([]).updating(
            Dictionary(uniqueKeysWithValues: dictionary.map {
                (Environment.Key(stringLiteral: $0.key), $0.value)
            })
        )
    }
}

extension ExecutionResult where Output == DataOutput, Error == DataOutput {
    var emulatedToolResult: EmulatedToolResult {
        .result(
            status: terminationStatus.emulatedToolExitStatus,
            stdout: standardOutput,
            stderr: standardError
        )
    }
}

extension TerminationStatus {
    var emulatedToolExitStatus: EmulatedToolExitStatus {
        switch self {
        case .exited(let code): .exit(numericCast(code))
        case .signaled(let signal): .uncaughtSignal(numericCast(signal))
        }
    }
}
