#if !os(macOS)
import Dependencies
import Foundation
import PackLib
import XCLIUtils
import XEmulatedTools
import XPIF
#if canImport(Android)
import Android
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

// What Run Script phases need off macOS. SwiftBuild runs the phases itself, like Xcode; it only
// lacks macOS's shells and tools here.

/// macOS's `lipo`.
struct LipoTool: EmulatedTool {
    var name: String { "lipo" }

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
            let output = try Lipo().run(arguments: Array(commandLine.dropFirst()), directory: directory)
            return .result(status: .exit(0), stdout: Data(output.utf8), stderr: Data())
        } catch {
            let message = "\(error)"
            return .result(
                status: .exit(1),
                stdout: Data(),
                stderr: Data((message.isEmpty ? "" : "error: lipo: \(message)\n").utf8)
            )
        }
    }
}

/// macOS's `ditto`.
struct DittoTool: EmulatedTool {
    var name: String { "ditto" }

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
            try Ditto().run(arguments: Array(commandLine.dropFirst()), directory: directory)
            return .result(status: .exit(0), stdout: Data(), stderr: Data())
        } catch {
            return .result(status: .exit(1), stdout: Data(), stderr: Data("ditto: \(error)\n".utf8))
        }
    }
}

/// `carthage copy-frameworks`, the only Carthage command a build runs: embeds the script
/// phase's input frameworks, without the architectures the app isn't built for, and signs them.
struct CarthageTool: EmulatedTool {
    var name: String { "carthage" }

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        guard commandLine.dropFirst().first == "copy-frameworks" else {
            return Self.failure("""
            xtool only stands in for `carthage copy-frameworks`. Build the frameworks on a Mac \
            and copy its Carthage/Build folder here.
            """)
        }
        do {
            return try await copyFrameworks(environment: environment)
        } catch {
            return Self.failure("\(error)")
        }
    }

    private static func failure(_ message: String) -> EmulatedToolResult {
        .result(status: .exit(1), stdout: Data(), stderr: Data("error: carthage: \(message)\n".utf8))
    }

    private func copyFrameworks(environment: [String: String]) async throws -> EmulatedToolResult {
        func setting(_ name: String) throws -> String {
            guard let value = environment[name], !value.isEmpty else {
                throw Console.Error("\(name) isn't set; run copy-frameworks from a Run Script phase")
            }
            return value
        }
        func paths(_ kind: String) throws -> [String] {
            func list(_ prefix: String) -> [String] {
                (0..<(Int(environment["\(prefix)_COUNT"] ?? "") ?? 0)).compactMap { environment["\(prefix)_\($0)"] }
            }
            return try list("SCRIPT_\(kind)_FILE") + list("SCRIPT_\(kind)_FILE_LIST").flatMap {
                try String(contentsOf: URL(fileURLWithPath: $0), encoding: .utf8)
                    .split(whereSeparator: \.isNewline).map(String.init)
            }
        }
        let folder = URL(fileURLWithPath: try setting("BUILT_PRODUCTS_DIR"), isDirectory: true)
            .appendingPathComponent(try setting("FRAMEWORKS_FOLDER_PATH"), isDirectory: true)
        let architectures = Set((environment["VALID_ARCHS"] ?? environment["ARCHS"] ?? "").split(separator: " ").map(String.init))
            .union(try setting("ARCHS").split(separator: " ").map(String.init))
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        for input in try paths("INPUT") {
            let source = URL(fileURLWithPath: input)
            let name = source.deletingPathExtension().lastPathComponent
            let target = folder.appendingPathComponent(source.lastPathComponent, isDirectory: true)
            let binary = target.appendingPathComponent(name)
            try? fileManager.removeItem(at: target)
            try fileManager.copyItem(at: source.resolvingSymlinksInPath(), to: target)

            let info = try Lipo().run(arguments: ["-archs", binary.path], directory: folder)
            let present = info.split(whereSeparator: \.isWhitespace).map(String.init)
            let unwanted = present.filter { !architectures.contains($0) }
            if unwanted.count < present.count, !unwanted.isEmpty {
                let arguments = unwanted.flatMap { ["-remove", $0] } + ["-output", binary.path, binary.path]
                _ = try Lipo().run(arguments: arguments, directory: folder)
            }
            for headers in ["Headers", "PrivateHeaders", "Modules"] {
                try? fileManager.removeItem(at: target.appendingPathComponent(headers))
            }

            if environment["CODE_SIGNING_ALLOWED"] != "NO",
               let identity = environment["EXPANDED_CODE_SIGN_IDENTITY"], !identity.isEmpty {
                let signed = try await EmulatedTools.live.execute(
                    commandLine: [
                        "codesign", "--force", "--sign", identity,
                        "--preserve-metadata=identifier,entitlements", target.path,
                    ],
                    workingDirectory: nil,
                    environment: environment
                )
                if case .result(let status, _, _) = signed, case .exit(0) = status { continue }
                return signed
            }
        }
        return .result(status: .exit(0), stdout: Data(), stderr: Data())
    }
}

/// Tools that take over the process, so scripts can pipe into and out of them.
enum ScriptTools {
    /// The command to become for `tool` (a name or path), or `nil` if it isn't one of these.
    static func command(tool: String, arguments: [String]) throws -> [String]? {
        let environment = ProcessInfo.processInfo.environment
        let name = URL(fileURLWithPath: tool).lastPathComponent
        switch name {
        case "xcrun", "PlistBuddy":
            guard let xtool = environment["XTL_XTOOL_PATH"] else {
                throw Console.Error("\(name): XTL_XTOOL_PATH isn't set (xtool-swb runs from xtool)")
            }
            return [xtool, "script-tool", name] + arguments
        case MacScript.runnerName:
            guard let file = arguments.first else { throw Console.Error("\(name) needs a script") }
            return try MacScript.command(
                file: file,
                arguments: Array(arguments.dropFirst()),
                searchPath: environment["PATH"] ?? ""
            )
        default:
            return nil
        }
    }

    static func become(_ command: [String]) throws -> Never {
        let argv = command.map { strdup($0) } + [nil]
        execv(command[0], argv)
        throw Console.Error("Could not run \(command[0]): \(String(cString: strerror(errno)))")
    }
}

extension XPIF.Project {
    /// The project with Run Script phases and build rules that work without macOS's shells and
    /// tool paths (see `MacScript`).
    func withAdaptedScripts(searchPath: String) throws -> XPIF.Project {
        @Dependency(\.toolRunner) var toolRunner
        var project: XPIF.Project = self
        project.targets = try project.targets.map { base in
            var base = base
            base.common.buildPhases = try base.common.buildPhases.map { phase in
                guard case .shellScript(var script) = phase else { return phase }
                guard toolRunner.startsPrograms else {
                    throw Console.Error("""
                    '\(base.common.name)' has the Run Script '\(script.name)', which can't run on an iPhone.
                    """)
                }
                guard let interpreter = MacScript.interpreter(shebang: script.shellPath, path: searchPath) else {
                    throw Console.Error("""
                    Run Script '\(script.name)' of '\(base.common.name)' needs \(script.shellPath), \
                    which isn't installed.
                    """)
                }
                script.shellPath = interpreter.joined(separator: " ")
                if MacScript.isShell(interpreter[0]) {
                    script.scriptContents = MacScript.adapt(script.scriptContents)
                }
                return .shellScript(script)
            }
            return base
        }
        return project
    }
}
#endif
