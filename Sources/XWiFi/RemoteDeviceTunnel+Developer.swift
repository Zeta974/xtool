#if canImport(DeviceLink)
import DeviceLink
import Foundation
import XKit

extension RemoteDeviceTunnel: DeveloperServices {
    func status() async throws -> DeveloperStatus {
        try await call { tunnel, error in
            let json = DeviceLinkCall.take(xdl_developer_status(tunnel, error))
            return try json.map { try JSONDecoder().decode(DeveloperStatus.self, from: Data($0.utf8)) }
        }
    }

    func mountImage(in folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let context = MountProgress(progress)
        try await call { tunnel, error in
            let isMounted = withExtendedLifetime(context) {
                xdl_developer_mount(tunnel, folder.path, { fraction, context in
                    guard let context else { return }
                    Unmanaged<MountProgress>.fromOpaque(context).takeUnretainedValue().progress(fraction)
                }, Unmanaged.passUnretained(context).toOpaque(), error)
            }
            return isMounted ? () : nil
        }
    }

    func apps() async throws -> [DeveloperApp] {
        try await call { tunnel, error in
            let json = DeviceLinkCall.take(xdl_developer_apps(tunnel, error))
            return try json.map { try JSONDecoder().decode([DeveloperApp].self, from: Data($0.utf8)) }
        }
    }

    func launch(bundleID: String, stopped: Bool) async throws -> LaunchedApp {
        try await call { tunnel, error in
            var pid: UInt32 = 0
            let socket = xdl_app_launch(tunnel, bundleID, stopped, &pid, error)
            return socket < 0 ? nil : LaunchedApp(pid: pid, output: DeviceSocket(descriptor: socket))
        }
    }

    func debugger() async throws -> ProcessDebugger {
        try await call { tunnel, error in
            let socket = xdl_debugger_connect(tunnel, error)
            return socket < 0 ? nil : ProcessDebugger(socket: DeviceSocket(descriptor: socket))
        }
    }

    func metrics(of pid: UInt32) async throws -> AsyncThrowingStream<ProcessMetrics, any Swift.Error> {
        try await call { tunnel, error in
            let socket = xdl_metrics_open(tunnel, pid, error)
            return socket < 0 ? nil : ProcessMetrics.stream(from: DeviceSocket(descriptor: socket))
        }
    }

    /// Runs a function of DeviceLink that gives nothing when it sets the error.
    private func call<Output: Sendable>(
        _ body: @escaping @Sendable (OpaquePointer, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) throws -> Output?
    ) async throws -> Output {
        let handle = try await openHandle()
        return try await DeviceLinkCall.run {
            var error: UnsafeMutablePointer<CChar>?
            let output = try body(handle.raw, &error)
            let message = DeviceLinkCall.take(error)
            guard let output else { throw Error.failed(message ?? "The device didn't answer.") }
            return output
        }
    }
}

/// What C gets back as `context`.
private final class MountProgress: Sendable {
    let progress: @Sendable (Double) -> Void
    init(_ progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }
}
#endif
