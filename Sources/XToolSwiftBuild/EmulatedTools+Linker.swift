#if !os(macOS)
import Foundation
import Subprocess
import XEmulatedTools
import XUtils

/// Runs the SDK toolset's `ld64.lld`, working around what it doesn't support yet.
///
/// Debug builds link the code into `<name>.debug.dylib` and alias the entry point to
/// `___debug_main_executable_dylib_entry_point`. For app extensions the entry point is
/// `_NSExtensionMain` from Foundation, and lld can't alias a symbol from another dylib
/// ("TODO: support aliasing to symbols of kind 3"). This links a trampoline under that
/// name instead (`b _NSExtensionMain`), which the previews stub executor calls the same way.
struct LinkerTool: EmulatedTool {
    var name: String { "ld64.lld" }

    static let debugEntryPoint = "___debug_main_executable_dylib_entry_point"

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        // The shim sits in <toolset>/xtool-emulated; the real linker in <toolset>/bin.
        let shim = URL(fileURLWithPath: commandLine[0])
        let linker = shim.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("bin/ld64.lld")
        var arguments = Array(commandLine.dropFirst())

        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("xtool-ld-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        if let (index, target) = Self.dylibAlias(in: arguments) {
            arguments.removeSubrange(index..<index + 3)
            let object = try await Self.trampoline(
                to: target, triple: Self.triple(arguments), in: temporary, environment: environment
            )
            arguments.append(object.path)
        }

        // __preview.dylib links no code: lld leaves it without sections (ld64 keeps an empty
        // __text), and the signer then finds no room for its signature. lld's own ad-hoc
        // signature reserves it; xtool re-signs the bundle anyway.
        if Self.output(of: arguments)?.lastPathComponent == "__preview.dylib" {
            // (lld only signs macOS and simulator binaries by default)
            arguments.removeAll { $0 == "-no_adhoc_codesign" }
            arguments.append("-adhoc_codesign")
        }

        let merged = Self.mergedObjects(in: arguments, workingDirectory: workingDirectory)
        var linkMap: URL?
        if !merged.isEmpty {
            if let index = arguments.lastIndex(of: "-map"), index + 1 < arguments.endIndex {
                linkMap = Self.url(arguments[index + 1], workingDirectory)
            } else {
                try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
                let url = temporary.appendingPathComponent("link.map")
                arguments += ["-map", url.path]
                linkMap = url
            }
        }

        let result = try await Subprocess.run(
            .path(FilePath(linker.path)),
            arguments: Arguments(executablePathOverride: "ld64.lld", remainingValues: arguments),
            environment: Environment(environment),
            workingDirectory: workingDirectory.map { FilePath($0) },
            output: .data(limit: .max),
            error: .data(limit: .max),
        )
        .emulatedToolResult
        if let linkMap, case .result(.exit(0), _, _) = result, let output = Self.output(of: arguments) {
            try Self.restoreDebugMap(of: merged, linkMap: linkMap, in: Self.url(output.relativePath, workingDirectory))
        }
        return result
    }

    /// The inputs made with `ld -r` (Swift packages), whose debug maps lld would drop.
    static func mergedObjects(in arguments: [String], workingDirectory: String?) -> [String: MergedDebugMap] {
        guard !arguments.contains("-r") else { return [:] }
        var paths = arguments.filter { $0.hasSuffix(".o") }
        for index in arguments.indices.dropLast() where arguments[index] == "-filelist" {
            let list = try? String(contentsOf: url(arguments[index + 1], workingDirectory), encoding: .utf8)
            paths += list?.split(whereSeparator: \.isNewline).map(String.init) ?? []
        }
        var objects: [String: MergedDebugMap] = [:]
        for path in paths {
            guard let data = try? Data(contentsOf: url(path, workingDirectory), options: .mappedIfSafe) else { continue }
            objects[path] = MergedDebugMap(object: data)
        }
        return objects
    }

    private static func restoreDebugMap(of objects: [String: MergedDebugMap], linkMap: URL, in output: URL) throws {
        let map = LinkMap(try Data(contentsOf: linkMap), wanted: Set(objects.keys))
        guard let binary = MergedDebugMap.restore(in: try Data(contentsOf: output), linkMap: map, objects: objects)
        else { return }
        // overwrites in place, which keeps the file executable
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: binary)
    }

    private static func url(_ path: String, _ workingDirectory: String?) -> URL {
        guard !path.hasPrefix("/"), let workingDirectory else { return URL(fileURLWithPath: path) }
        return URL(fileURLWithPath: workingDirectory, isDirectory: true).appendingPathComponent(path)
    }

    /// `-alias <entry point> ___debug_main_executable_dylib_entry_point` when the entry point
    /// isn't `_main` (which the debug dylib defines itself).
    static func dylibAlias(in arguments: [String]) -> (index: Int, target: String)? {
        for index in arguments.indices.dropLast(2) where arguments[index] == "-alias" {
            let target = arguments[index + 1]
            if arguments[index + 2] == debugEntryPoint, target != "_main" {
                return (index, target)
            }
        }
        return nil
    }

    static func output(of arguments: [String]) -> URL? {
        guard let index = arguments.lastIndex(of: "-o"), index + 1 < arguments.endIndex else { return nil }
        return URL(fileURLWithPath: arguments[index + 1])
    }

    /// The object's target, from lld's `-arch` and `-platform_version`.
    static func triple(_ arguments: [String]) -> String {
        var arch = "arm64"
        var platform = "ios"
        var version = ""
        for index in arguments.indices {
            if arguments[index] == "-arch", index + 1 < arguments.endIndex {
                arch = arguments[index + 1]
            } else if arguments[index] == "-platform_version", index + 2 < arguments.endIndex {
                platform = arguments[index + 1]
                version = arguments[index + 2]
            }
        }
        if platform.hasSuffix("-simulator") {
            return "\(arch)-apple-\(platform.dropLast("-simulator".count))\(version)-simulator"
        }
        return "\(arch)-apple-\(platform)\(version)"
    }

    static func trampolineSource(to target: String) -> String {
        """
        .section __TEXT,__text,regular,pure_instructions
        .globl \(debugEntryPoint)
        .p2align 2
        \(debugEntryPoint):
            b \(target)
        .subsections_via_symbols

        """
    }

    private static func trampoline(
        to target: String,
        triple: String,
        in directory: URL,
        environment: [String: String]
    ) async throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("debug-entry-point.s")
        let object = directory.appendingPathComponent("debug-entry-point.o")
        try Data(trampolineSource(to: target).utf8).write(to: source)
        let result = try await Subprocess.run(
            .name("clang"),
            arguments: ["-c", "-target", triple, "-x", "assembler", source.path, "-o", object.path],
            environment: Environment(environment),
            output: .discarded,
            error: .string(limit: .max),
        )
        guard result.terminationStatus.isSuccess else {
            throw TrampolineError(message: result.standardError)
        }
        return object
    }

    struct TrampolineError: Error, CustomStringConvertible {
        var message: String
        var description: String { "could not assemble the debug dylib entry point: \(message)" }
    }
}
#endif
