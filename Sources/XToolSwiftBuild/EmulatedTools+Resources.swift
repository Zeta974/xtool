#if !os(macOS)
import Foundation
import PackLib
import XEmulatedTools

/// Xcode's `ibtool` (storyboards and XIBs), with the converter path's compiler.
struct StoryboardTool: EmulatedTool {
    var name: String { "ibtool" }

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        .reporting {
            let result = try InterfaceBuilderTool(
                arguments: Array(commandLine.dropFirst()),
                workingDirectory: directory(workingDirectory)
            ).run()
            return (result.output, result.warnings)
        }
    }
}

/// Xcode's `momc` (Core Data models and their classes), with the converter path's compiler.
struct DataModelCompilerTool: EmulatedTool {
    var name: String { "momc" }

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        .reporting {
            let result = try DataModelTool(
                arguments: Array(commandLine.dropFirst()),
                workingDirectory: directory(workingDirectory)
            ).run()
            return (Data(result.output.utf8), result.warnings)
        }
    }
}

private func directory(_ path: String?) -> URL {
    URL(fileURLWithPath: path ?? FileManager.default.currentDirectoryPath, isDirectory: true)
}

extension EmulatedToolResult {
    /// The tool's output, with its warnings or its error on stderr.
    fileprivate static func reporting(_ run: () throws -> (output: Data, warnings: [String])) -> Self {
        do {
            let (output, warnings) = try run()
            let stderr = warnings.map { "warning: \($0)\n" }.joined()
            return .result(status: .exit(0), stdout: output, stderr: Data(stderr.utf8))
        } catch {
            return .result(status: .exit(1), stdout: Data(), stderr: Data("error: \(error)\n".utf8))
        }
    }
}
#endif
