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
        public var pairings: Set<PairingKind>
        public var id: String { udid }

        init(_ entry: WiFiPairings.Entry) {
            udid = entry.udid
            lastAddress = entry.lastAddress
            pairings = [.usb]
        }

        init(_ entry: RemotePairings.Entry, isPairedOverUSB: Bool = false) {
            udid = entry.udid
            lastAddress = entry.lastAddress
            name = entry.name
            isThisDevice = entry.isThisDevice
            pairings = isPairedOverUSB ? [.wireless, .usb] : [.wireless]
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
        /// This is the device we run on, and mobile data is on without Wi-Fi. iOS then refuses new
        /// connections through the VPN, but keeps those that were made before.
        public var needsMobileDataOff = false
        /// This is the device we run on, reached without a VPN.
        public var isDirect = false
    }

    public enum Error: LocalizedError {
        case invalidAddress(String)
        case unnamedRemotePairing
        case remotePairingUnavailable
        case noDeveloperServices
        case needsVPN
        case unreachable(String)

        public var errorDescription: String? {
            switch self {
            case .invalidAddress(let address): "\(address) isn't an IP address."
            case .unnamedRemotePairing:
                "This file from iOS 27's pairing doesn't say which device it's for. Pair the device with xtool instead."
            case .remotePairingUnavailable: "This build can't pair without a cable."
            case .noDeveloperServices: """
            Debugging needs a device that was paired from its own Developer Mode settings, which iOS 27 has. \
            Pair it without a cable too: it keeps the pairing file from USB.
            """
            case .needsVPN: "LocalDevVPN is off, so this device can't reach itself."
            case .unreachable(let problem): problem
            }
        }
    }

    public static let shared = WiFiDeviceServer()

    private var mux: NetworkMux?
    private var port: Int?
    private var serving: Task<Void, Never>?
    private var tunnels: [String: any DeviceTunnel] = [:]
    /// Whether this device can be reached without a VPN, for the person to read; nil before
    /// looking, or when no device was paired over USB.
    public private(set) var directStatus: String?

    public init() {}

    // MARK: - Pairing files

    public nonisolated func pairedDevices() -> [PairedDevice] {
        let wifi = WiFiPairings.all()
        let withRecord = Set(wifi.map(\.udid))
        let remote = RemotePairings.all().map { PairedDevice($0, isPairedOverUSB: withRecord.contains($0.udid)) }
        let known = Set(remote.map(\.udid))
        return remote + wifi.filter { !known.contains($0.udid) }.map { PairedDevice($0) }
    }

    /// Remembers a pairing file made by `xtool wifi pair`, SideStore's tools or jitterbugpair.
    /// It replaces the one of the same kind, and leaves the other kind alone.
    /// `udid` is only needed for files that don't name their device.
    @discardableResult
    public nonisolated func importPairing(_ data: Data, udid: String? = nil) throws -> PairedDevice {
        let files = try PairingKind.split(data)
        var device: PairedDevice?
        if let file = files[.usb] { device = PairedDevice(try WiFiPairings.save(file, udid: udid)) }
        if let file = files[.wireless] { device = PairedDevice(try RemotePairings.save(file, udid: udid)) }
        guard let device else { throw NetworkMux.Error.invalidPairingFile }
        return pairedDevices().first { $0.udid == device.udid } ?? device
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
    public nonisolated func importOwnPairing(_ data: Data, udid: String) throws {
        let files = try PairingKind.split(data)
        // That xtool just installed this app with it, so it's at least as good as an older one.
        if let file = files[.usb] { try WiFiPairings.save(file, udid: udid) }
        if let file = files[.wireless], !RemotePairings.all().contains(where: { $0.udid == udid }) {
            try RemotePairings.save(file, udid: udid, isThisDevice: true)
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

    /// Forgets a device, or only one of its pairings.
    public nonisolated func forget(udid: String, _ kinds: Set<PairingKind> = Set(PairingKind.allCases)) throws {
        if kinds.contains(.wireless) { try RemotePairings.remove(udid: udid) }
        if kinds.contains(.usb) {
            for entry in WiFiPairings.all() where entry.udid == udid { try WiFiPairings.remove(entry) }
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
    ///
    /// `skippingDirect` are devices not to reach without a VPN, because it was tried.
    public func findDevices(skippingDirect: Set<String> = []) async throws -> [Location] {
        let direct = await findDirectly(WiFiPairings.all().filter { !skippingDirect.contains($0.udid) })
        let remote = RemotePairings.all().filter { $0.udid != direct?.location.udid }
        let served = Set(remote.map(\.udid) + [direct?.location.udid].compactMap { $0 })
        // Something may still be using the tunnel to this device.
        let ownTunnel = direct.flatMap { tunnels[$0.location.udid] }
        async let locatedByTunnel = openTunnels(to: remote)
        let located = await WiFiPairings.locate(WiFiPairings.all().filter { !served.contains($0.udid) })
        var locations = await locatedByTunnel
        if let direct, let ownTunnel { tunnels[direct.location.udid] = ownTunnel }
        var devices: [NetworkMuxDevice] = []
        if let direct {
            devices.append(try direct.device(id: 1))
            locations.append(direct.location)
        }
        for (udid, tunnel) in tunnels.sorted(by: { $0.key < $1.key }) where udid != direct?.location.udid {
            devices.append(try NetworkMuxDevice(id: devices.count + 1, udid: udid, tunnel: tunnel))
        }
        // A device that didn't answer the one way may answer the other. This one can't reach itself like that.
        let missed = Set(remote.filter { !$0.isThisDevice && tunnels[$0.udid] == nil }.map(\.udid))
        let others = WiFiPairings.all().filter { missed.contains($0.udid) }
        for result in await others.isEmpty ? located : located + WiFiPairings.locate(others) {
            guard let address = result.address else { continue }
            devices.append(try NetworkMuxDevice(
                id: devices.count + 1,
                address: SocketAddress(ipAddress: address, port: Int(SockaddrLayout.lockdownPort)),
                pairRecord: Data(contentsOf: result.entry.url),
                pairRecordURL: result.entry.url,
                udid: result.entry.udid
            ))
            locations.removeAll { $0.udid == result.entry.udid }
            locations.append(Location(
                udid: result.entry.udid, address: address, method: result.method ?? "?"
            ))
        }
        try await serve(devices)
        return locations
    }

    /// Looks for just the device this process runs on. That's quick, so it can be repeated while
    /// the person changes how the iPhone is connected. Other devices stay as they were.
    public func findThisDevice(udid: String, skippingDirect: Bool = false) async throws -> Location? {
        let known = mux?.currentDevices ?? []
        let id = known.first { $0.udid == udid }?.id ?? (known.map(\.id).max() ?? 0) + 1
        var found: (device: NetworkMuxDevice?, location: Location)?
        let records = WiFiPairings.all().filter { $0.udid == udid }
        if !skippingDirect, let direct = await findDirectly(records) {
            found = (try direct.device(id: id), direct.location)
        } else if let entry = RemotePairings.all().first(where: { $0.udid == udid && $0.isThisDevice }) {
            let location = await openTunnel(to: entry)
            let tunnel = tunnels[udid]
            if let location {
                found = (try tunnel.map { try NetworkMuxDevice(id: id, udid: udid, tunnel: $0) }, location)
            }
        }
        guard let found else { return nil }
        if let device = found.device {
            try await serve(known.filter { $0.udid != udid } + [device])
        }
        return found.location
    }

    // MARK: - Without a VPN

    private struct Direct {
        var services: OwnServices
        var entry: WiFiPairings.Entry
        var location: Location

        func device(id: Int) throws -> NetworkMuxDevice {
            try NetworkMuxDevice(
                id: id, route: .sockets { [services] in try await services.connect(to: $0) },
                pairRecord: Data(contentsOf: entry.url), pairRecordURL: entry.url, udid: entry.udid
            )
        }
    }

    /// Finds the pairing file that's for the device this process runs on.
    private func findDirectly(_ entries: [WiFiPairings.Entry]) async -> Direct? {
        guard OwnServices.isSupported, !entries.isEmpty else { return nil }
        guard let services = OwnServices.current() else {
            directStatus = OwnServices.Error.noNetwork.localizedDescription
            return nil
        }
        var problem: (any Swift.Error)?
        for entry in entries {
            do {
                try await OwnServices.check(pairRecord: Data(contentsOf: entry.url)) {
                    try await services.connect(to: Int(SockaddrLayout.lockdownPort))
                }
                directStatus = "Works at \(services.address)."
                return Direct(services: services, entry: entry, location: Location(
                    udid: entry.udid, address: services.address, method: "no VPN", isDirect: true
                ))
            } catch {
                problem = error
            }
        }
        directStatus = problem?.localizedDescription
        return nil
    }

    /// Starts the server again if iOS closed its socket while the app was in the background.
    /// Call it before talking to a device.
    public func resume() async throws {
        guard let mux else { return }
        try await serve(mux.currentDevices)
    }

    /// For launching and debugging apps on a device that ``findDevices()`` found, whichever way
    /// that was: this always goes through a tunnel.
    public func developerServices(udid: String) async throws -> any DeveloperServices {
        if let services = tunnels[udid] as? any DeveloperServices { return services }
        guard let entry = RemotePairings.all().first(where: { $0.udid == udid }) else {
            throw Error.noDeveloperServices
        }
        let location = await openTunnel(to: entry)
        if let services = tunnels[udid] as? any DeveloperServices { return services }
        if location?.needsVPN == true { throw Error.needsVPN }
        throw Error.unreachable(location?.problem ?? "The device didn't answer its wireless pairing.")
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

    /// Finds one device, and leaves the tunnels to the others.
    private func openTunnel(to entry: RemotePairings.Entry) async -> Location? {
        let others = tunnels.filter { $0.key != entry.udid }
        let location = await openTunnels(to: [entry]).first
        tunnels.merge(others) { new, _ in new }
        return location
    }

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
