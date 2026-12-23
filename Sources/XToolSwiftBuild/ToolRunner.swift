import Dependencies
import Foundation
#if canImport(Subprocess)
import Subprocess
#endif
import XEmulatedTools
import XUtils

/// Runs real build tools: compilers, linkers, and what else xtool doesn't emulate.
///
/// Those are programs, which iOS doesn't let apps start. The iPhone app has them as a library
/// instead, and puts its own runner here.
public struct ToolRunner: Sendable {
    public struct Command: Sendable {
        /// The path of the program, or its name if it has to be looked for in `PATH`
        public var executable: String
        /// What the program sees as its own name, if that isn't `executable`
        public var name: String?
        public var arguments: [String]
        public var workingDirectory: String?
        public var environment: [String: String]
    }

    public var run: @Sendable (Command) async throws -> EmulatedToolResult

    /// Whether tools that xtool doesn't know can be left to SwiftBuild, which starts them itself.
    var startsPrograms = false

    public init(run: @escaping @Sendable (Command) async throws -> EmulatedToolResult) {
        self.run = run
    }

    func callAsFunction(
        _ executable: String,
        name: String? = nil,
        arguments: [String],
        workingDirectory: String? = nil,
        environment: [String: String]
    ) async throws -> EmulatedToolResult {
        try await run(Command(
            executable: executable, name: name, arguments: arguments,
            workingDirectory: workingDirectory, environment: environment
        ))
    }
}

extension ToolRunner: DependencyKey {
    #if canImport(Subprocess)
    public static let liveValue = {
        var runner = ToolRunner(run: start)
        runner.startsPrograms = true
        return runner
    }()

    @Sendable
    private static func start(_ command: Command) async throws -> EmulatedToolResult {
        try await Subprocess.run(
            command.executable.contains("/")
                ? .path(FilePath(command.executable)) : .name(command.executable),
            arguments: Arguments(
                executablePathOverride: command.name, remainingValues: command.arguments
            ),
            environment: Environment(command.environment),
            workingDirectory: command.workingDirectory.map { FilePath($0) },
            output: .data(limit: .max),
            error: .data(limit: .max),
        )
        .emulatedToolResult
    }
    #else
    public static let liveValue = ToolRunner { command in
        .failure("\(command.executable): this version of xtool can't run it")
    }
    #endif

    public static var testValue: ToolRunner { liveValue }
}

extension DependencyValues {
    public var toolRunner: ToolRunner {
        get { self[ToolRunner.self] }
        set {
            self[ToolRunner.self] = newValue
            emulatedTools = newValue.startsPrograms ? .live : .withoutPrograms
        }
    }
}

extension EmulatedToolResult {
    static func failure(_ message: String) -> Self {
        .result(status: .exit(1), stdout: Data(), stderr: Data("error: \(message)\n".utf8))
    }

    static let success = Self.result(status: .exit(0), stdout: Data(), stderr: Data())
}

#if canImport(Subprocess)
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
#endif
