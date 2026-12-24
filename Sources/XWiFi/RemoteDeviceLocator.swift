import Foundation

/// Finds devices paired from their own settings, by opening a tunnel to each: only the right
/// device accepts a pairing file, and they don't say who they are otherwise.
struct RemoteDeviceLocator {
    struct Results: Sendable {
        var tunnels: [String: RemoteDeviceTunnel] = [:]
        var locations: [WiFiDeviceServer.Location] = []
    }

    var entries: [RemotePairings.Entry]
    /// Tunnels to keep if they still work: something may be using them.
    var current: [String: RemoteDeviceTunnel]

    func locate() async -> Results {
        var results = Results()
        guard !entries.isEmpty else { return results }

        // 1. Where they were before
        await withTaskGroup(of: (RemotePairings.Entry, Attempt).self) { group in
            for entry in entries {
                group.addTask { (entry, await reconnect(entry)) }
            }
            for await (entry, attempt) in group { results.add(attempt, for: entry) }
        }

        // 2. Whatever offers remote pairing on this Wi-Fi
        let missing = entries.filter { entry in !results.locations.contains { $0.udid == entry.udid } }
        guard !missing.isEmpty else { return results }
        var endpoints = Set((try? await DeviceDiscovery.remotePairingEndpoints()) ?? [])
        if endpoints.isEmpty {
            let open = await LocalNetwork.scan(port: RemotePairings.port)
            endpoints = Set(open.map { .init(ipAddress: $0, port: RemotePairings.port) })
        }
        await withTaskGroup(of: (RemotePairings.Entry, Attempt).self) { group in
            for entry in missing {
                group.addTask { [endpoints] in
                    for endpoint in endpoints {
                        let attempt = await connect(entry, to: endpoint, method: "Bonjour")
                        if case .connected = attempt { return (entry, attempt) }
                    }
                    return (entry, .notThere)
                }
            }
            for await (entry, attempt) in group { results.add(attempt, for: entry) }
        }
        return results
    }

    enum Attempt: Sendable {
        case connected(RemoteDeviceTunnel, method: String)
        case problem(String, address: String, method: String)
        case noVPN
        case blockedByMobileData(address: String)
        case notThere
    }

    private func reconnect(_ entry: RemotePairings.Entry) async -> Attempt {
        if let tunnel = current[entry.udid], (try? await tunnel.services()) != nil {
            return .connected(tunnel, method: "last address")
        }
        if entry.isThisDevice { return await connectToThisDevice(entry) }
        guard let address = entry.lastAddress else { return .notThere }
        let attempt = await connect(entry, to: .init(ipAddress: address, port: entry.lastPort), method: "last address")
        // Another device may have this address by now, so keep looking when it refuses.
        if case .connected = attempt { return attempt }
        return .notThere
    }

    private func connectToThisDevice(_ entry: RemotePairings.Entry) async -> Attempt {
        let method = "loopback VPN"
        var addresses = [RemotePairings.loopbackVPNAddress]
        if let own = entry.lastAddress, !addresses.contains(own) { addresses.insert(own, at: 0) }
        for address in addresses {
            guard await LocalNetwork.isOpen(address, port: RemotePairings.port, timeout: .seconds(3)) else { continue }
            return await connect(entry, to: .init(ipAddress: address, port: RemotePairings.port), method: method)
        }
        if let blocked = addresses.first(where: { NetworkInterface.mobileDataBlocks($0) }) {
            return .blockedByMobileData(address: blocked)
        }
        return .noVPN
    }

    private func connect(
        _ entry: RemotePairings.Entry, to endpoint: DeviceDiscovery.Endpoint, method: String
    ) async -> Attempt {
        do {
            let tunnel = try await RemoteDeviceTunnel(
                address: endpoint.ipAddress, port: endpoint.port,
                pairing: Data(contentsOf: entry.url), timeout: 15
            )
            return .connected(tunnel, method: method)
        } catch {
            return .problem(error.localizedDescription, address: endpoint.ipAddress, method: method)
        }
    }
}

extension RemotePairings {
    /// A device that was found, for ``NetworkMux`` to serve. `device` is nil when something keeps
    /// it from being used, which `location` then says.
    package struct Located: Sendable {
        package var device: NetworkMuxDevice?
        package var location: WiFiDeviceServer.Location
    }

    /// Opens a tunnel to each of the devices that's on the network. Those that aren't are left
    /// out. The devices' IDs start at `firstID`.
    package static func locate(_ entries: [Entry], firstID: Int = 1) async -> [Located] {
        let results = await RemoteDeviceLocator(entries: entries, current: [:]).locate()
        return results.locations.enumerated().map { index, location in
            let device = results.tunnels[location.udid].flatMap {
                try? NetworkMuxDevice(id: firstID + index, udid: location.udid, tunnel: $0)
            }
            return Located(device: device, location: location)
        }
    }
}

extension RemoteDeviceLocator.Results {
    fileprivate mutating func add(_ attempt: RemoteDeviceLocator.Attempt, for entry: RemotePairings.Entry) {
        switch attempt {
        case .connected(let tunnel, let method):
            tunnels[entry.udid] = tunnel
            locations.append(.init(udid: entry.udid, address: tunnel.address, method: method))
            RemotePairings.remember(address: tunnel.address, port: tunnel.port, for: entry)
        case .problem(let problem, let address, let method):
            locations.append(.init(udid: entry.udid, address: address, method: method, problem: problem))
        case .noVPN:
            locations.append(.init(
                udid: entry.udid, address: RemotePairings.loopbackVPNAddress, method: "loopback VPN",
                problem: "LocalDevVPN is off, so this device can't reach itself.", needsVPN: true
            ))
        case .blockedByMobileData(let address):
            locations.append(.init(
                udid: entry.udid, address: address, method: "loopback VPN",
                problem: "Mobile data must be off for a moment while xtool connects to this device.",
                needsMobileDataOff: true
            ))
        case .notThere:
            break
        }
    }
}
