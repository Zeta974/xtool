#if canImport(DeviceLink)
import DeviceLink
#endif
#if canImport(Android)
import Android
#endif
import Foundation

/// A ``DeviceTunnel`` through iOS/DeviceLink.
actor RemoteDeviceTunnel: DeviceTunnel {
    enum Error: LocalizedError {
        /// The device forgot this app, e.g. because its passcode changed.
        case refused
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .refused: "The device no longer accepts this pairing. Pair it again."
            case .failed(let message): message
            }
        }
    }

    /// Closes the tunnel once nobody uses it.
    final class Handle: @unchecked Sendable {
        let raw: OpaquePointer
        let services: [String: DeviceTunnelService]

        init(raw: OpaquePointer, services: [String: DeviceTunnelService]) {
            self.raw = raw
            self.services = services
        }

        deinit { xdl_tunnel_close(raw) }
    }

    nonisolated let address: String
    nonisolated let port: Int
    private let pairing: Data
    private var handle: Handle?
    private var opening: Task<Handle, any Swift.Error>?

    /// Connects, and checks that the device accepts the pairing file.
    init(address: String, port: Int, pairing: Data, timeout: Int) async throws {
        self.address = address
        self.port = port
        self.pairing = pairing
        handle = try await Self.open(address: address, port: port, pairing: pairing, timeout: timeout)
    }

    func services() async throws -> [String: DeviceTunnelService] {
        try await openHandle().services
    }

    /// The tunnel, opened again if it was lost.
    func openHandle() async throws -> Handle {
        if let handle, await isAlive(handle) { return handle }
        return try await reopen()
    }

    func connect(to port: Int, checkIn: Bool) async throws -> CInt {
        guard let handle else { throw Error.failed("The connection to the device was lost.") }
        return try await Self.connect(handle, to: port, checkIn: checkIn)
    }

    private func isAlive(_ handle: Handle) async -> Bool {
        guard let lockdown = handle.services[[String: DeviceTunnelService].lockdown],
              let socket = try? await Self.connect(handle, to: lockdown.port, checkIn: true)
        else { return false }
        close(socket)
        return true
    }

    private func reopen() async throws -> Handle {
        if let opening { return try await opening.value }
        let task = Task { [address, port, pairing] in
            try await Self.open(address: address, port: port, pairing: pairing, timeout: 15)
        }
        opening = task
        defer { opening = nil }
        handle = nil
        let new = try await task.value
        handle = new
        return new
    }

    // MARK: - DeviceLink

    private struct Info: Decodable {
        var services: [String: DeviceTunnelService]
    }

    private static func open(address: String, port: Int, pairing: Data, timeout: Int) async throws -> Handle {
        try DeviceLinkCall.prepare()
        return try await DeviceLinkCall.run {
            var info: UnsafeMutablePointer<CChar>?
            var refused = false
            var error: UnsafeMutablePointer<CChar>?
            let raw = pairing.withUnsafeBytes { bytes in
                xdl_tunnel_open(
                    address, UInt16(port),
                    bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count,
                    UInt32(timeout), &info, &refused, &error
                )
            }
            let message = DeviceLinkCall.take(error)
            guard let raw else { throw refused ? Error.refused : Error.failed(message ?? "The tunnel didn't open.") }
            do {
                let info = try JSONDecoder().decode(Info.self, from: Data((DeviceLinkCall.take(info) ?? "").utf8))
                return Handle(raw: raw, services: info.services)
            } catch {
                xdl_tunnel_close(raw)
                throw error
            }
        }
    }

    private static func connect(_ handle: Handle, to port: Int, checkIn: Bool) async throws -> CInt {
        guard let port = UInt16(exactly: port) else { throw Error.failed("\(port) isn't a port.") }
        return try await DeviceLinkCall.run {
            var error: UnsafeMutablePointer<CChar>?
            let socket = xdl_tunnel_connect(handle.raw, port, checkIn, &error)
            let message = DeviceLinkCall.take(error)
            guard socket >= 0 else { throw Error.failed(message ?? "The device didn't answer.") }
            return socket
        }
    }
}

enum DeviceLinkCall {
    private static let queue = DispatchQueue(
        label: "sh.xtool.devicelink", qos: .userInitiated, attributes: .concurrent
    )

    /// Runs a call that blocks, away from the threads Swift's tasks share.
    static func run<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result(catching: body)) }
        }
    }

    /// Call before anything in the library. Throws if this copy of xtool came without it.
    static func prepare() throws {
        #if !canImport(DeviceLink)
        _ = try DeviceLinkLibrary.shared()
        #endif
    }

    static func take(_ string: UnsafeMutablePointer<CChar>?) -> String? {
        guard let string else { return nil }
        defer { xdl_free(string) }
        return String(cString: string)
    }
}
