#if canImport(Subprocess)
#if canImport(Android)
import Android
#endif
import Subprocess
import Foundation

extension ExecutionResult {
    /// Throws if the process didn't exit successfully. Pass the `Configuration`
    /// that was run so the error names the failing command.
    @discardableResult
    public func checkSuccess(_ configuration: Configuration? = nil) throws(SubprocessFailure) -> Self {
        if let reason = SubprocessFailure.Reason(terminationStatus) {
            throw SubprocessFailure(reason: reason, command: configuration.map(SubprocessFailure.describe))
        }
        return self
    }
}

public struct SubprocessFailure: Error, CustomStringConvertible {
    public enum Reason: Sendable, CustomStringConvertible {
        case exited(TerminationStatus.Code)
        case signaled(TerminationStatus.Code)

        init?(_ status: TerminationStatus) {
            if status.isSuccess { return nil }
            switch status {
            case .exited(let code): self = .exited(code)
            case .signaled(let code): self = .signaled(code)
            }
        }

        public var description: String {
            switch self {
            case .exited(127): "exited(127): command not found"
            case .exited(let code): "exited(\(code))"
            case .signaled(let code): "signaled(\(code))"
            }
        }
    }

    public var reason: Reason
    /// The command line that failed, if known.
    public var command: String?

    public var description: String {
        guard let command else { return reason.description }
        return "\(reason) while running: \(command)"
    }

    static func describe(_ configuration: Configuration) -> String {
        "\(configuration.executable) \(configuration.arguments)"
    }
}

extension PlatformOptions {
    public static var withGracefulShutDown: Self {
        .init().withGracefulShutDown
    }

    public var withGracefulShutDown: Self {
        var copy = self
        copy.teardownSequence = [
            .gracefulShutDown(
                allowedDurationToNextStep: .milliseconds(500)
            )
        ]
        return copy
    }
}

extension Environment {
    public static func currentMap() -> [Environment.Key: String] {
        Dictionary(
            uniqueKeysWithValues: ProcessInfo.processInfo.environment.map {
                (Environment.Key(rawValue: $0)!, $1)
            }
        )
    }
}

extension OutputProtocol where Self == FileDescriptorOutput {
    /// Writes subprocess output to `d.out`'s stdout
    public static func xtoolOutput() throws -> Self {
        try makeXToolOutput(for: .stdout)
    }

    /// Writes subprocess output to `d.out`'s stderr
    public static func xtoolError() throws -> Self {
        try makeXToolOutput(for: .stderr)
    }

    private static func makeXToolOutput(for stream: CommandOutput.Stream) throws -> Self {
        let fd = try d.out.makeDescriptor(for: stream)
        return .fileDescriptor(fd, closeAfterSpawningProcess: true)
    }
}
#endif
