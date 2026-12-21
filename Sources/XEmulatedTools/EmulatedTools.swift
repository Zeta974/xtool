import ArgumentParser
import Foundation
import XCLIUtils
import XUtils

/// Build tools that xtool runs in place of Xcode's (`codesign`, `actool`, ...).
///
/// Shared by `xtool` and the `xtool-swb` SwiftBuild helper: each registers its own tools
/// and runs them through a hidden `_emulate` subcommand.
public struct EmulatedTools: Sendable {
    public var tools: [String: any EmulatedTool]

    public init(_ tools: [any EmulatedTool]) {
        self.tools = Dictionary(
            tools.map { ($0.name, $0) },
            uniquingKeysWith: { $1 },
        )
    }

    public func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        guard let toolPath = commandLine.first else { return .deferred }
        let toolURL = URL(fileURLWithPath: toolPath)
        let toolName = toolURL.lastPathComponent
        guard let tool = tools[toolName] else { return .deferred }
        return try await tool.execute(
            commandLine: commandLine,
            workingDirectory: workingDirectory,
            environment: environment,
        )
    }

    /// Runs a tool as `_emulate <tool> <arguments>`: its output goes to stdout/stderr and its
    /// exit status becomes the process's.
    public func runAsCommand(toolName: String, arguments: [String]) async throws {
        let result = try await execute(
            commandLine: [toolName] + arguments,
            workingDirectory: nil,
            environment: ProcessInfo.processInfo.environment,
        )
        let status: EmulatedToolExitStatus
        switch result {
        case .deferred:
            throw Console.Error("Unable to emulate tool \(toolName)")
        case .result(let exitStatus, let stdout, let stderr):
            d.out.write(stdout, .stdout, true)
            d.out.write(stderr, .stderr, true)
            status = exitStatus
        }
        switch status {
        case .exit(0):
            break
        case .exit(let code):
            throw ExitCode(code)
        case .uncaughtSignal(let signal):
            throw Console.Error("Tool \(toolName) terminated with signal \(signal)")
        }
    }
}

public protocol EmulatedTool: Sendable {
    var name: String { get }

    func execute(
        commandLine: [String],
        workingDirectory: String?,
        environment: [String: String]
    ) async throws -> EmulatedToolResult
}

public enum EmulatedToolResult: Sendable {
    case deferred
    case result(status: EmulatedToolExitStatus, stdout: Data, stderr: Data)
}

public enum EmulatedToolExitStatus: Sendable {
    case exit(_ code: Int32)
    case uncaughtSignal(_ signal: Int32)
}
