#if canImport(Subprocess)
import Foundation
import Subprocess

/// A `metal` command line as Xcode's build system writes it (CompileMetalFile, MetalLink),
/// run with xtool's Metal toolchain: Unix paths become the Windows paths that metal.exe
/// needs, and those it reports back (messages, the `-MF` dependency file) Unix paths again.
package struct MetalInvocation: Sendable {
    package var arguments: [String]
    package var workingDirectory: URL?
    /// `SDKROOT` of the build. Xcode's MetalLink only names the SDK in the environment.
    package var sdkRoot: String?
    package var toolchain = MetalToolchain()

    package struct Result: Sendable {
        package var status: TerminationStatus
        package var output: String
    }

    package init(arguments: [String], workingDirectory: URL?, sdkRoot: String?) {
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.sdkRoot = sdkRoot
    }

    package func run() async throws -> Result {
        let configuration = try await toolchain.metalCommand(toolArguments(), workingDirectory: workingDirectory)
        let result = try await Subprocess.run(configuration, output: .data(limit: .max), error: .data(limit: .max))
        if result.terminationStatus.isSuccess, let file = value(of: "-MF") {
            try Self.rewriteDependencies(in: URL(fileURLWithPath: file, relativeTo: workingDirectory))
        }
        let output = String(decoding: result.standardOutput + result.standardError, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("starting FEX") } // Hangover's banner
            .map { Self.unixPaths(in: String($0)) + "\n" }
            .joined()
        return Result(status: result.terminationStatus, output: output)
    }

    private func value(of option: String) -> String? {
        guard let index = arguments.lastIndex(of: option), index + 1 < arguments.endIndex else { return nil }
        return arguments[index + 1]
    }

    func toolArguments() -> [String] {
        var result = arguments
        if let sdkRoot, sdkRoot.hasPrefix("/"), !result.contains("-isysroot") {
            result += ["-isysroot", sdkRoot]
        }
        return result.map(toolchain.windowsFlag)
    }

    /// `Z:\dir\file.metal:3:1: error: ...` → `/dir/file.metal:3:1: error: ...`
    static func unixPaths(in line: String) -> String {
        line.replacing(/\b[Zz]:([\\\/][^:'"]*)/) { $0.1.replacingOccurrences(of: "\\", with: "/") }
    }

    /// The build system reads this file to know which headers a shader depends on.
    static func rewriteDependencies(in file: URL) throws {
        #if !os(macOS)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let paths = MetalCompiler.dependencies(in: file).map {
            $0.path.replacingOccurrences(of: " ", with: "\\ ")
        }
        let text = "dependencies: " + paths.joined(separator: " \\\n  ") + "\n"
        try Data(text.utf8).write(to: file)
        #endif
    }
}

extension MetalToolchain {
    /// Absolute paths, alone or in `-I`, `-F`, `-include` style flags, must be Windows paths
    /// for metal.exe.
    func windowsFlag(_ flag: String) -> String {
        for prefix in ["-I", "-F", "-iquote", "-isystem"] where flag.hasPrefix(prefix + "/") {
            return prefix + windowsPath(URL(fileURLWithPath: String(flag.dropFirst(prefix.count))))
        }
        if flag.hasPrefix("/") { return windowsPath(URL(fileURLWithPath: flag)) }
        return flag
    }
}
#endif
