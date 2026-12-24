import Dependencies
import Foundation
import PackLib
import XEmulatedTools
import XUtils

// MARK: - Tools

extension EmulatedTools {
    /// The tools `xtool-swb` emulates.
    static let live = {
        #if canImport(Subprocess)
        var tools: [any EmulatedTool] = [MetalTool()]
        #if !os(macOS)
        tools += [
            ChmodTool(),
            // XKit's signer lives in xtool, not in this helper.
            XToolForwardedTool(name: "codesign"),
        ]
        #endif
        return EmulatedTools(common + tools)
        #else
        return withoutPrograms
        #endif
    }()

    /// The tools for a ``ToolRunner`` that only has compilers. They include those of the system,
    /// except signing and permissions: the app signs what comes out of the build.
    static let withoutPrograms = EmulatedTools(common + [
        MakeDirectoryTool(), TouchTool(), LinkFileTool(),
        IgnoredPermissionsTool(name: "chmod"), IgnoredPermissionsTool(name: "chown"),
        IgnoredSigningTool(name: "codesign"), IgnoredSigningTool(name: "true"),
        MetalLibraryTool(),
    ])

    private static let common: [any EmulatedTool] = {
        var tools: [any EmulatedTool] = [
            SwiftCompilerTool(),
        ]
        #if !os(macOS)
        tools += [
            LSRegisterTool(),
            EmbeddedBinaryValidationTool(),
            ObjcopyTool(mode: .strip),
            ObjcopyTool(mode: .bitcodeStrip),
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
    }()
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

#if canImport(Subprocess)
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
        return try await d.toolRunner(
            xtool, arguments: ["_emulate", name] + commandLine.dropFirst(),
            workingDirectory: workingDirectory, environment: environment
        )
    }
}
#endif

/// `codesign`: without signatures there's nothing to redo when the app signs the result.
private struct IgnoredSigningTool: EmulatedTool {
    /// `codesign`, or the `true` that xtool's SDK has in its place
    let name: String

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        .success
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
        return try await d.toolRunner(
            "llvm-objcopy", name: name, arguments: remaining,
            workingDirectory: workingDirectory, environment: environment
        )
    }
}

/// Apple's Metal compiler and linker, where the ``ToolRunner`` has them.
struct MetalLibraryTool: EmulatedTool {
    var name: String { "metal" }

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        try await d.toolRunner(
            commandLine[0], name: name,
            arguments: Self.arguments(Array(commandLine.dropFirst()), sdk: environment["SDKROOT"]),
            workingDirectory: workingDirectory, environment: environment
        )
    }

    /// Xcode's MetalLink only names the SDK in the environment, which belongs to the whole app here.
    static func arguments(_ arguments: [String], sdk: String?) -> [String] {
        guard let sdk, sdk.hasPrefix("/"), !arguments.contains("-isysroot") else { return arguments }
        return arguments + ["-isysroot", sdk]
    }
}

#if canImport(Subprocess)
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
        return try await d.toolRunner(
            "chmod", arguments: remaining,
            workingDirectory: workingDirectory, environment: environment
        )
    }
}
#endif
