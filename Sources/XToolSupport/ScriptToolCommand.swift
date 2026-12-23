import Foundation
import ArgumentParser
import PackLib
#if canImport(Android)
import Android
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// Stand-ins for macOS tools that Xcode build scripts use (`xcrun`, `PlistBuddy`, `ditto`). xtool
/// puts small wrappers named after them in the `PATH` of Run Script phases.
struct ScriptToolCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "script-tool",
        abstract: "Run xtool's stand-in for a macOS tool that build scripts use",
        shouldDisplay: false
    )

    @Argument(help: "The tool: xcrun, plistbuddy or ditto")
    var tool: String

    @Argument(parsing: .captureForPassthrough)
    var arguments: [String] = []

    func run() throws {
        switch tool.lowercased() {
        case "plistbuddy":
            let status = PlistBuddy().run(arguments: arguments)
            throw ExitCode(status)
        case "xcrun":
            switch Xcrun().action(arguments: arguments) {
            case .output(let text):
                FileHandle.standardOutput.write(Data(text.utf8))
            case .fail(let message, let status):
                FileHandle.standardError.write(Data(message.utf8))
                throw ExitCode(status)
            case .run(let tool, let toolArguments, let environment):
                for (key, value) in environment {
                    setenv(key, value, 1)
                }
                try Self.exec(tool, arguments: toolArguments)
            }
        case "ditto":
            let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            do {
                try Ditto().run(arguments: arguments, directory: directory)
            } catch {
                FileHandle.standardError.write(Data("ditto: \(error)\n".utf8))
                throw ExitCode(1)
            }
        default:
            throw ValidationError("Unknown tool '\(tool)'. Expected xcrun, plistbuddy or ditto.")
        }
    }

    /// Replaces this process with the tool, so it gets stdin, stdout and the exit status.
    private static func exec(_ path: String, arguments: [String]) throws -> Never {
        let argv = ([path] + arguments).map { strdup($0) } + [nil]
        execv(path, argv)
        let message = String(cString: strerror(errno))
        FileHandle.standardError.write(Data("xcrun: error: could not run \(path): \(message)\n".utf8))
        throw ExitCode(72)
    }
}
