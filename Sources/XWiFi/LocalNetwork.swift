import Foundation
import NIOCore
import NIOPosix

/// The IPv4 subnet(s) this machine is on, for finding devices when Bonjour doesn't answer.
enum LocalNetwork {
    /// Every other IPv4 address on the local Wi-Fi/Ethernet subnets, at most a /24 around
    /// each of our own addresses.
    static func hosts() -> [String] {
        let devices = (try? System.enumerateDevices()) ?? []
        let candidates = devices.filter { device in
            let name = device.name.lowercased()
            // Cellular, VPN and virtual interfaces aren't where the iPhone is.
            let skipped = ["lo", "rmnet", "ccmni", "v4-", "dummy", "tun", "p2p", "docker", "veth", "br-"]
            return !skipped.contains { name.hasPrefix($0) }
        }
        // Prefer Wi-Fi when there is one.
        let wifi = candidates.filter { $0.name.hasPrefix("wlan") || $0.name.hasPrefix("en") }
        var result: [String] = []
        for device in wifi.isEmpty ? candidates : wifi {
            guard let own = device.address.flatMap(ipv4Bytes),
                  !own.starts(with: [127]), !own.starts(with: [169, 254])
            else { continue }
            let mask = device.netmask.flatMap(ipv4Bytes) ?? [255, 255, 255, 0]
            // Scan at most 254 hosts: use the /24 around us on larger networks.
            let effectiveMask = mask[2] == 255 ? mask : [255, 255, 255, 0]
            let base = zip(own, effectiveMask).map { $0 & $1 }
            let hostBits = 32 - effectiveMask.reduce(0) { $0 + $1.nonzeroBitCount }
            let count = (1 << hostBits) - 2
            guard count > 0, count <= 254 else { continue }
            let baseValue = base.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            for offset in 1...UInt32(count) {
                let value = baseValue + offset
                let ip = [24, 16, 8, 0].map { String((value >> UInt32($0)) & 0xFF) }.joined(separator: ".")
                if ip != own.map(String.init).joined(separator: "."), !result.contains(ip) {
                    result.append(ip)
                }
            }
        }
        return result
    }

    private static func ipv4Bytes(_ address: SocketAddress) -> [UInt8]? {
        guard case .v4 = address, let ip = address.ipAddress else { return nil }
        let parts = ip.split(separator: ".").compactMap { UInt8($0) }
        return parts.count == 4 ? parts : nil
    }

    /// The local hosts that accept TCP connections on `port`, probed in parallel.
    static func scan(port: Int, timeout: TimeAmount = .milliseconds(700), parallelism: Int = 64) async -> [String] {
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
