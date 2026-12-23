#if canImport(Android)
import Android
#endif
import Foundation
import NIOCore
import SwiftyMobileDevice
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
        /// The name it had when it was paired, if known.
        public var name: String?
        /// The device this app runs on.
        public var isThisDevice = false
        public var id: String { udid }

        init(_ entry: WiFiPairings.Entry) {
            udid = entry.udid
            lastAddress = entry.lastAddress
        }

        init(_ entry: RemotePairings.Entry) {
            udid = entry.udid
            lastAddress = entry.lastAddress
            name = entry.name
            isThisDevice = entry.isThisDevice
        }
    }

    /// Where a paired device is right now.
    public struct Location: Sendable, Hashable {
        public var udid: String
        public var address: String
        /// How it was found, e.g. "Bonjour".
        public var method: String
        /// Why it can't be used, although it's there.
        public var problem: String?
        /// This is the device we run on, and no loopback VPN lets it reach itself.
        public var needsVPN = false
    }

    public enum Error: LocalizedError {
        case invalidAddress(String)
        case unnamedRemotePairing
        case remotePairingUnavailable
        case noDeveloperServices

        public var errorDescription: String? {
            switch self {
            case .invalidAddress(let address): "\(address) isn't an IP address."
            case .unnamedRemotePairing:
                "This file from iOS 27's pairing doesn't say which device it's for. Pair the device with xtool instead."
            case .remotePairingUnavailable: "This build can't pair without a cable."
            case .noDeveloperServices: """
            Debugging needs a device that was paired from its own Developer Mode settings, which iOS 27 has.
            """
            }
        }
    }

    public static let shared = WiFiDeviceServer()

    private var mux: NetworkMux?
    private var port: Int?
    private var serving: Task<Void, Never>?
    private var tunnels: [String: any DeviceTunnel] = [:]

    public init() {}

    // MARK: - Pairing files

    public nonisolated func pairedDevices() -> [PairedDevice] {
        let remote = RemotePairings.all().map(PairedDevice.init)
        let known = Set(remote.map(\.udid))
        return remote + WiFiPairings.all().filter { !known.contains($0.udid) }.map(PairedDevice.init)
    }

    /// Remembers a pairing file made by `xtool wifi pair`, SideStore's tools or jitterbugpair.
    /// `udid` is only needed for files that don't name their device.
    @discardableResult
    public nonisolated func importPairing(_ data: Data, udid: String? = nil) throws -> PairedDevice {
        if RemotePairings.parse(data) != nil {
            return PairedDevice(try RemotePairings.save(data, udid: udid))
        }
        return PairedDevice(try WiFiPairings.save(data, udid: udid))
    }

    /// The pairing file for a device, in the form other apps read: both kinds of pairing in one file.
    public static func pairingFile(udid: String) -> Data? {
        let remote = RemotePairings.all().first { $0.udid == udid }?.url
        let classic = WiFiPairings.all().first { $0.udid == udid }?.url
        let classicFile = classic.flatMap { try? Data(contentsOf: $0) } ?? (try? USBMux.pairRecord(forUDID: udid))
        let files = [classicFile, remote.flatMap { try? Data(contentsOf: $0) }].compactMap { data -> [String: Any]? in
            guard let data else { return nil }
            return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        }
        guard !files.isEmpty else { return nil }
        let merged = files.reduce(into: ["UDID": udid] as [String: Any]) { $0.merge($1) { $1 } }
            // What only this xtool knows
            .filter { !$0.key.hasPrefix("XTool") }
        return try? PropertyListSerialization.data(fromPropertyList: merged, format: .xml, options: 0)
    }

    /// Remembers the pairing file that another xtool left in this app for the device it runs on.
    /// Does nothing if there's one already.
    public nonisolated func importOwnPairing(_ data: Data, udid: String) throws {
        guard !pairedDevices().contains(where: { $0.udid == udid }) else { return }
        if RemotePairings.parse(data) != nil {
            try RemotePairings.save(data, udid: udid, isThisDevice: true)
        } else {
            try WiFiPairings.save(data, udid: udid)
        }
    }

    /// Whether ``pair(as:)`` works in this build.
    public static var canPair: Bool {
        #if canImport(DeviceLink)
        true
        #else
        false
        #endif
    }

    /// Waits for a device to pair with this app from its Developer Mode settings (iOS 27), where
    /// it's listed as `name`. Stop iterating to cancel.
    public nonisolated func pair(as name: String) -> AsyncThrowingStream<PairingEvent, any Swift.Error> {
        #if canImport(DeviceLink)
        PairingHost.events(name: name)
        #else
        AsyncThrowingStream { $0.finish(throwing: Error.remotePairingUnavailable) }
        #endif
    }

    public nonisolated func forget(udid: String) throws {
        try RemotePairings.remove(udid: udid)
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
        for entry in RemotePairings.all() where entry.udid == udid {
            RemotePairings.remember(address: address, for: entry)
        }
    }

    // MARK: - Finding and serving

    /// Finds the paired devices on the network and serves the ones that answered, so
    /// XKit can connect to them by UDID.
    public func findDevices() async throws -> [Location] {
        let remote = RemotePairings.all()
        let byTunnel = Set(remote.map(\.udid))
        async let locatedByTunnel = openTunnels(to: remote)
        let located = await WiFiPairings.locate(WiFiPairings.all().filter { !byTunnel.contains($0.udid) })
        var locations = await locatedByTunnel
        var devices: [NetworkMuxDevice] = []
        for (udid, tunnel) in tunnels.sorted(by: { $0.key < $1.key }) {
            devices.append(try NetworkMuxDevice(id: devices.count + 1, udid: udid, tunnel: tunnel))
        }
        for result in located {
            guard let address = result.address else { continue }
            devices.append(try NetworkMuxDevice(
                id: devices.count + 1,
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

    /// For launching and debugging apps on a device that ``findDevices()`` found.
    public func developerServices(udid: String) throws -> any DeveloperServices {
        guard let services = tunnels[udid] as? any DeveloperServices else { throw Error.noDeveloperServices }
        return services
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

    // MARK: - Tunnels

    /// Finds the devices paired from their own settings, and keeps a tunnel to each.
    private func openTunnels(to entries: [RemotePairings.Entry]) async -> [Location] {
        #if canImport(DeviceLink)
        let current = tunnels.compactMapValues { $0 as? RemoteDeviceTunnel }
        let results = await RemoteDeviceLocator(entries: entries, current: current).locate()
        tunnels = results.tunnels
        return results.locations
        #else
        return []
        #endif
    }
}
