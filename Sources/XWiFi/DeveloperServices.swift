import Foundation
import XKit

/// Runs apps on a device the way Xcode does. Most of it needs Developer Mode and the developer disk image.
public protocol DeveloperServices: Sendable {
    func status() async throws -> DeveloperStatus

    /// Mounts the image in a folder with ``DeveloperDiskImage/files``. Apple signs it for the device over
    /// the internet, and it stays until the device restarts.
    func mountImage(in folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws

    /// The apps that a debugger can attach to: not those from TestFlight or the App Store.
    func apps() async throws -> [DeveloperApp]

    /// Opens an app, closing it first if it runs.
    /// - Parameter stopped: Waits for a debugger to let it go on.
    func launch(bundleID: String, stopped: Bool) async throws -> LaunchedApp

    func debugger() async throws -> ProcessDebugger

    /// How much a process uses, each second
    func metrics(of pid: UInt32) async throws -> AsyncThrowingStream<ProcessMetrics, any Error>
}

public struct DeveloperStatus: Decodable, Hashable, Sendable {
    public var developerMode: Bool
    /// Whether the developer disk image is there
    public var mounted: Bool
}

public struct DeveloperApp: Decodable, Hashable, Sendable {
    public var name: String
    public var bundleID: String
}

public struct LaunchedApp: Sendable {
    public var pid: UInt32
    /// What it prints, and what's typed into it
    public var output: DeviceSocket
}

public struct ProcessMetrics: Decodable, Hashable, Sendable {
    /// In percent of one core. Unknown at first.
    public var cpu: Double?
    /// In bytes, as Xcode counts it
    public var memory: Double?

    private struct Failure: Decodable, LocalizedError {
        var error: String
        var errorDescription: String? { error }
    }

    /// Reads lines of JSON.
    static func stream(from socket: DeviceSocket) -> AsyncThrowingStream<ProcessMetrics, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var pending = Data()
                for await chunk in socket.chunks {
                    pending += chunk
                    while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
                        let line = Data(pending[..<end])
                        pending = Data(pending[pending.index(after: end)...])
                        if let failure = try? JSONDecoder().decode(Failure.self, from: line) {
                            return continuation.finish(throwing: failure)
                        }
                        if let metrics = try? JSONDecoder().decode(ProcessMetrics.self, from: line) {
                            continuation.yield(metrics)
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
                socket.close()
            }
        }
    }
}
