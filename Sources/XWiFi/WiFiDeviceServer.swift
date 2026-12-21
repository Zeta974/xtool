#if canImport(Android)
import Android
#endif
import Foundation
import NIOCore
import XKit
import XUtils

/// Makes paired iPhones on the Wi-Fi reachable from inside one process: finds them, and runs a
/// ``NetworkMux`` that libimobiledevice (and so XKit) uses as its usbmuxd. This is what the
/// iOS app uses, since iOS has no usbmuxd an app can talk to.
public actor WiFiDeviceServer {
    /// A device there's a pairing file for.
    public struct PairedDevice: Sendable, Hashable, Identifiable {
        public var udid: String
        /// The address it was last seen at.
        public var lastAddress: String?
        public var id: String { udid }

        init(_ entry: WiFiPairings.Entry) {
            udid = entry.udid
            lastAddress = entry.lastAddress
        }
    }

    /// Where a paired device is right now.
    public struct Location: Sendable, Hashable {
        public var udid: String
        public var address: String
        /// How it was found, e.g. "Bonjour".
        public var method: String
    }

    public enum Error: LocalizedError {
        case invalidAddress(String)

        public var errorDescription: String? {
            switch self {
            case .invalidAddress(let address): "\(address) isn't an IP address."
            }
        }
    }

    public static let shared = WiFiDeviceServer()

    private var mux: NetworkMux?
    private var port: Int?
    private var serving: Task<Void, Never>?

    public init() {}

    // MARK: - Pairing files

    public nonisolated func pairedDevices() -> [PairedDevice] {
        WiFiPairings.all().map(PairedDevice.init)
    }

    /// Remembers a pairing file made by `xtool wifi pair`, SideStore's tools or jitterbugpair.
    /// `udid` is only needed for files that don't name their device.
    @discardableResult
    public nonisolated func importPairing(_ data: Data, udid: String? = nil) throws -> PairedDevice {
        PairedDevice(try WiFiPairings.save(data, udid: udid))
    }

    public nonisolated func forget(udid: String) throws {
        for entry in WiFiPairings.all() where entry.udid == udid {
            try WiFiPairings.remove(entry)
        }
    }

    /// Remembers where a device is, for networks where it can't be found by itself.
    public nonisolated func setAddress(_ address: String, udid: String) throws {
        guard (try? SocketAddress(ipAddress: address, port: 1)) != nil else {
            throw Error.invalidAddress(address)
        }
        for entry in WiFiPairings.all() where entry.udid == udid {
            WiFiPairings.remember(address: address, for: entry)
        }
    }

    // MARK: - Finding and serving

    /// Finds the paired devices on the network and serves the ones that answered, so
    /// XKit can connect to them by UDID.
    public func findDevices() async throws -> [Location] {
        let located = await WiFiPairings.locate(WiFiPairings.all())
        var devices: [NetworkMuxDevice] = []
        var locations: [Location] = []
        for (index, result) in located.enumerated() {
            guard let address = result.address else { continue }
            devices.append(try NetworkMuxDevice(
                id: index + 1,
                address: SocketAddress(ipAddress: address, port: Int(SockaddrLayout.lockdownPort)),
                pairRecord: Data(contentsOf: result.entry.url),
                pairRecordURL: result.entry.url,
                udid: result.entry.udid
            ))
            locations.append(Location(
                udid: result.entry.udid, address: address, method: result.method ?? "?"
            ))
        }
        try await serve(devices)
        return locations
    }

    /// Starts the server again if iOS closed its socket while the app was in the background.
    /// Call it before talking to a device.
    public func resume() async throws {
        guard let mux else { return }
        try await serve(mux.currentDevices)
    }

    public func stop() {
        serving?.cancel()
        serving = nil
        mux = nil
        port = nil
    }

    private func serve(_ devices: [NetworkMuxDevice]) async throws {
        if let mux, let port, await LocalNetwork.isOpen("127.0.0.1", port: port, timeout: .seconds(1)) {
            mux.setDevices(devices)
            return
        }
        stop()
        let mux = NetworkMux(devices: devices)
        let server = try await mux.bind(to: SocketAddress(ipAddress: "127.0.0.1", port: 0))
        guard let port = server.channel.localAddress?.port else { return }
        // libusbmuxd reads this each time it connects.
        setenv("USBMUXD_SOCKET_ADDRESS", "127.0.0.1:\(port)", 1)
        self.mux = mux
        self.port = port
        serving = Task { try? await mux.serve(server) }
    }
}
