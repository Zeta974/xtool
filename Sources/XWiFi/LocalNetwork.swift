import Foundation
import NIOCore
import NIOPosix

/// The IPv4 subnet(s) this machine is on, for finding devices when Bonjour doesn't answer.
package enum LocalNetwork {
    /// An IPv4 network this machine is on.
    package struct Subnet: Sendable, Hashable, CustomStringConvertible {
        var interface: String
        var interfaceIndex: Int
        var address: UInt32
        var mask: UInt32

        var prefixLength: Int { mask.nonzeroBitCount }
        package var hostCount: Int { max(0, Int(~mask) - 1) }
        package var description: String { "\(LocalNetwork.format(address & mask))/\(prefixLength) on \(interface)" }
    }

    /// The IPv4 subnets of the interfaces the iPhone can be on: Wi-Fi first (including
    /// this device's own hotspot), then other LAN interfaces. Interfaces without a usable
    /// IPv4 address are skipped, so a Wi-Fi interface that's down doesn't hide the others.
    package static func subnets() -> [Subnet] {
        let devices = (try? System.enumerateDevices()) ?? []
        var subnets: [Subnet] = []
        for device in devices {
            let name = device.name.lowercased()
            // Cellular, VPN and virtual interfaces aren't where the iPhone is.
            let skipped = ["lo", "rmnet", "ccmni", "v4-", "dummy", "tun", "p2p", "docker", "veth", "br-"]
            guard !skipped.contains(where: { name.hasPrefix($0) }),
                  let own = device.address.flatMap(ipv4Bytes),
                  !own.starts(with: [127]), !own.starts(with: [169, 254])
            else { continue }
            let mask = device.netmask.flatMap(ipv4Bytes) ?? [255, 255, 255, 0]
            let subnet = Subnet(
                interface: device.name, interfaceIndex: device.interfaceIndex, address: value(own), mask: value(mask)
            )
            if subnet.hostCount > 0, !subnets.contains(subnet) { subnets.append(subnet) }
        }
        // Wi-Fi (wlan0), this device's hotspot (swlan0, ap0, wlan1) and Ethernet first.
        func isWiFi(_ subnet: Subnet) -> Bool {
            ["wlan", "swlan", "ap", "en", "eth"].contains { subnet.interface.lowercased().hasPrefix($0) }
        }
        return subnets.filter(isWiFi) + subnets.filter { !isWiFi($0) }
    }

    /// Other IPv4 addresses on the local subnets, nearest to our own address first, at
    /// most `limit` per subnet. A /22 (1022 hosts) is covered whole; on larger networks,
    /// the addresses closest to ours, where DHCP usually puts devices that joined lately.
    static func hosts(limit: Int = 1022) -> [String] {
        var seen: Set<String> = []
        return subnets().flatMap { hosts(in: $0, limit: limit) }.filter { seen.insert($0).inserted }
    }

    static func hosts(in subnet: Subnet, limit: Int = 1022) -> [String] {
        var result: [String] = []
        let base = subnet.address & subnet.mask
        let broadcast = base | ~subnet.mask
        var distance: UInt32 = 1
        // Walk outwards from our address: +1, -1, +2, -2, ...
        while result.count < limit {
            let up = subnet.address.addingReportingOverflow(distance)
            let down = subnet.address.subtractingReportingOverflow(distance)
            let upValid = !up.overflow && up.partialValue < broadcast
            let downValid = !down.overflow && down.partialValue > base
            guard upValid || downValid else { break }
            for (valid, host) in [(upValid, up.partialValue), (downValid, down.partialValue)]
            where valid && result.count < limit {
                result.append(format(host))
            }
            distance += 1
        }
        return result
    }

    /// `::ffff:192.168.1.2` -> `192.168.1.2`, `fe80::1%en0` -> `fe80::1`
    static func plainAddress(_ address: String) -> String {
        let address = address.prefix { $0 != "%" }.lowercased()
        let mapped = "::ffff:"
        return address.hasPrefix(mapped) && address.contains(".") ? String(address.dropFirst(mapped.count)) : address
    }

    static func format(_ value: UInt32) -> String {
        [24, 16, 8, 0].map { String((value >> UInt32($0)) & 0xFF) }.joined(separator: ".")
    }

    private static func value(_ bytes: [UInt8]) -> UInt32 {
        bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    }

    private static func ipv4Bytes(_ address: SocketAddress) -> [UInt8]? {
        guard case .v4 = address, let ip = address.ipAddress else { return nil }
        let parts = ip.split(separator: ".").compactMap { UInt8($0) }
        return parts.count == 4 ? parts : nil
    }

    /// The local hosts that accept TCP connections on `port`, probed in parallel.
    /// The 1.5 s timeout leaves time for an iPhone in Wi-Fi power saving, which can take
    /// over a second to answer the first packet.
    static func scan(port: Int, timeout: TimeAmount = .milliseconds(1500), parallelism: Int = 128) async -> [String] {
        let hosts = self.hosts()
        return await withTaskGroup(of: String?.self) { group in
            var open: [String] = []
            var pending = hosts[...]
            while let host = pending.popFirst() {
                group.addTask { await isOpen(host, port: port, timeout: timeout) ? host : nil }
                // Keep at most `parallelism` connections in flight.
                if hosts.count - pending.count >= parallelism, let result = await group.next(), let result {
                    open.append(result)
                }
            }
            for await result in group {
                if let result { open.append(result) }
            }
            return open
        }
    }

    static func isOpen(_ host: String, port: Int, timeout: TimeAmount) async -> Bool {
        guard let address = try? SocketAddress(ipAddress: host, port: port) else { return false }
        do {
            let channel = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
                .connectTimeout(timeout)
                .connect(to: address)
                .get()
            try? await channel.close()
            return true
        } catch {
            return false
        }
    }
}
