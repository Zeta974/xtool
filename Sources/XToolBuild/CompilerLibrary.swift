#if canImport(Android)
import Android
#endif
import Foundation
import XEmulatedTools
import XToolSwiftBuild

/// The compilers as a library: see iOS/CompilerEngine.
struct CompilerLibrary: Sendable {
    typealias Run = @convention(c) @Sendable (
        _ argc: Int32, _ argv: UnsafePointer<UnsafePointer<CChar>?>?,
        _ directory: UnsafePointer<CChar>?, _ output: Int32
    ) -> Int32
    /// What a library does with the arguments
    private typealias Tool = @Sendable (
        Int32, UnsafePointer<UnsafePointer<CChar>?>?, UnsafePointer<CChar>?, Int32
    ) -> Int32

    struct LoadError: Error, CustomStringConvertible {
        var description: String
    }

    /// Tools that the library has, by the names that SwiftBuild and xtool use for them.
    static let tools = [
        "swift-frontend": "swift-frontend",
        "clang": "clang",
        "clang++": "clang++",
        "ld": "ld64.lld",
        "ld.lld": "ld64.lld",
        "ld64.lld": "ld64.lld",
        "libtool": "libtool",
        "llvm-lib": "libtool",
        "strip": "strip",
        "bitcode_strip": "bitcode_strip",
    ]

    let version: String
    private let toolchain: URL
    private let macros: MacroLibrary?
    private let metal: MetalLibrary?
    private let run: Run
    // The library runs one tool at a time. So does Metal's, and both change stdout and the working directory.
    private let queue = DispatchQueue(label: "sh.xtool.compiler", qos: .userInitiated)

    /// - Parameter toolchain: Xcode's toolchain, with `usr/lib/swift`
    init(library: String, macros: String?, metal: MetalLibrary? = nil, toolchain: URL) throws {
        self.toolchain = toolchain
        self.metal = metal
        let handle = try Self.open(library)
        guard let run = dlsym(handle, "xtool_compiler_run"), let version = dlsym(handle, "xtool_compiler_version") else {
            throw LoadError(description: "\(library) isn't xtool's compiler")
        }
        self.run = unsafeBitCast(run, to: Run.self)
        typealias Version = @convention(c) () -> UnsafePointer<CChar>
        self.version = String(cString: unsafeBitCast(version, to: Version.self)())
        self.macros = try macros.map(MacroLibrary.init(path:))
    }

    static func open(_ library: String) throws -> UnsafeMutableRawPointer {
        if let handle = dlopen(library, RTLD_NOW) { return handle }
        throw LoadError(description: dlerror().map { String(cString: $0) } ?? "can't load \(library)")
    }

    var runner: ToolRunner { ToolRunner { try await execute($0) } }

    func execute(_ command: ToolRunner.Command) async throws -> EmulatedToolResult {
        let name = URL(fileURLWithPath: command.name ?? command.executable).lastPathComponent
        if name == "swiftc", command.arguments == ["--version"] {
            // The driver isn't in the library: SwiftBuild has its own. The frontend wants a target.
            var query = command
            query.executable = "swift-frontend"
            query.name = nil
            query.arguments += ["-target", "arm64-apple-ios"]
            return try await execute(query)
        }
        if name == "metal" { return try await compileMetal(command) }
        guard let tool = Self.tools[name] else {
            return .result(
                status: .exit(127), stdout: Data(),
                stderr: Data("error: \(name) can't run on this device\n".utf8)
            )
        }
        if tool.hasPrefix("clang"), let link = LinkCommand(command.arguments) {
            return try await run(link, tool: tool, command: command)
        }
        var arguments = command.arguments
        if tool == "swift-frontend", let macros { arguments = macros.adding(to: arguments) }
        try Task.checkCancellation()
        let commandLine = [toolchain.appendingPathComponent("usr/bin/\(tool)").path] + arguments
        return try await execute(commandLine, in: command.workingDirectory, with: run)
    }

    private func compileMetal(_ command: ToolRunner.Command) async throws -> EmulatedToolResult {
        guard let metal else {
            return .result(status: .exit(1), stdout: Data(), stderr: Data("""
            error: This project has Metal shaders. Get Apple's Metal compiler in Settings › SDK, then build again.

            """.utf8))
        }
        try Task.checkCancellation()
        return try await execute([metal.program] + command.arguments, in: command.workingDirectory) {
            metal.run(metal.program, $0, $1, $2, $3)
        }
    }

    private func execute(
        _ commandLine: [String], in directory: String?, with run: @escaping Tool
    ) async throws -> EmulatedToolResult {
        let (status, output) = try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try start(commandLine, in: directory, with: run) })
            }
        }
        // The library mixes both kinds of output. SwiftBuild reads some tools' stdout.
        return status == 0
            ? .result(status: .exit(0), stdout: output, stderr: Data())
            : .result(status: .exit(status), stdout: Data(), stderr: output)
    }

    /// Runs a tool on this thread, and returns all that it wrote.
    func run(_ tool: String, _ arguments: [String]) throws -> (status: Int32, output: Data) {
        try queue.sync {
            try start([toolchain.appendingPathComponent("usr/bin/\(tool)").path] + arguments, in: nil, with: run)
        }
    }

    /// Links with ``LinkerTool`` as other devices do, where Clang starts it as a program.
    private func run(_ link: LinkCommand, tool: String, command: ToolRunner.Command) async throws -> EmulatedToolResult {
        var query = command
        query.arguments = link.query
        let answer = try await execute(query)
        guard case .result(.exit(0), let output, _) = answer else { return answer }
        guard let arguments = LinkCommand.linkerArguments(in: String(decoding: output, as: UTF8.self)) else {
            return .result(status: .exit(1), stdout: Data(), stderr: output)
        }
        return try await LinkerTool().execute(
            commandLine: [link.linker] + arguments,
            workingDirectory: command.workingDirectory,
            environment: command.environment
        )
    }

    private func start(
        _ commandLine: [String], in directory: String?, with run: Tool
    ) throws -> (Int32, Data) {
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EMFILE) }
        // The pipe has to be emptied while the tool runs, or the tool waits forever.
        let output = Output()
        let (readingEnd, writingEnd) = (ends[0], ends[1])
        Thread { output.read(from: readingEnd) }.start()

        let arguments = commandLine.map { UnsafePointer(strdup($0)) }
        defer { arguments.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        let status = (arguments + [nil]).withUnsafeBufferPointer {
            run(Int32(arguments.count), $0.baseAddress, directory, writingEnd)
        }
        close(writingEnd)
        return (status, output.wait())
    }

    private final class Output: @unchecked Sendable {
        private let done = DispatchSemaphore(value: 0)
        private var data = Data()

        func read(from descriptor: Int32) {
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            data = (try? handle.readToEnd()) ?? Data()
            done.signal()
        }

        func wait() -> Data {
            done.wait()
            return data
        }
    }
}

/// A Clang command that links, with the linker it names.
struct LinkCommand: Equatable {
    var linker: String
    /// Makes Clang print the linker's command instead of running it.
    var query: [String]

    init?(_ arguments: [String]) {
        let option = "--ld-path="
        guard let path = arguments.last(where: { $0.hasPrefix(option) }) else { return nil }
        linker = String(path.dropFirst(option.count))
        // Clang would refuse a linker that it can't start.
        query = ["-###"] + arguments.filter { !$0.hasPrefix(option) && !$0.hasPrefix("-fuse-ld=") }
    }

    /// Reads the last command that `clang -###` printed: every argument in quotes, with a
    /// backslash before `"`, `\` and `$`.
    static func linkerArguments(in output: String) -> [String]? {
        guard let line = output.split(separator: "\n").last(where: { $0.hasPrefix(" \"") }) else { return nil }
        var arguments: [String] = []
        var current: String?
        var isEscaped = false
        for character in line {
            if isEscaped {
                current?.append(character)
                isEscaped = false
            } else if character == "\"" {
                if let argument = current { arguments.append(argument) }
                current = current == nil ? "" : nil
            } else if character == "\\" {
                isEscaped = true
            } else {
                current?.append(character)
            }
        }
        return current == nil && !arguments.isEmpty ? Array(arguments.dropFirst()) : nil
    }
}

/// Xcode's macros as a library, which is their server as well: see iOS/CompilerEngine/Macros.
private struct MacroLibrary: Sendable {
    let path: String
    let modules: String

    init(path: String) throws {
        self.path = path
        let handle = try CompilerLibrary.open(path)
        guard let modules = dlsym(handle, "xtool_macros_modules") else {
            throw CompilerLibrary.LoadError(description: "\(path) doesn't have xtool's macros")
        }
        typealias Modules = @convention(c) () -> UnsafePointer<CChar>
        self.modules = String(cString: unsafeBitCast(modules, to: Modules.self)())
    }

    /// Replaces the options for macros that are programs.
    func adding(to arguments: [String]) -> [String] {
        let replaced: Set = [
            "-external-plugin-path", "-plugin-path", "-load-plugin-executable", "-in-process-plugin-server-path",
        ]
        var result: [String] = []
        var index = arguments.startIndex
        while index < arguments.endIndex {
            if replaced.contains(arguments[index]) {
                index += 2
            } else {
                result.append(arguments[index])
                index += 1
            }
        }
        guard result.contains("-frontend"), !result.contains("-print-target-info") else { return result }
        return result + ["-in-process-plugin-server-path", path, "-load-resolved-plugin", "\(path)##\(modules)"]
    }
}
