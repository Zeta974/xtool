import Foundation
import NIOCore
import NIOPosix
import XUtils
#if os(iOS)
import Darwin
#endif

/// Reaches the services of the iPhone this process runs on without a VPN, for iPhones that were
/// paired over USB.
///
/// iOS doesn't let apps connect to lockdown on their own iPhone the usual way. It does when an
/// IPv6 socket that's tied to the loopback interface connects to the iPhone's own IPv4 address on
/// Wi-Fi or on its Personal Hotspot (which can be on without Wi-Fi). The mobile data address
/// doesn't work. The idea is from https://github.com/zhosix/ldprobe, which tried iOS 26.4.2 to
/// 27.0.1.
struct OwnServices: Sendable {
    enum Error: LocalizedError, Equatable {
        case noNetwork
        case socket(String, address: String)
        case noAnswer
        case otherDevice

        var errorDescription: String? {
            switch self {
            case .noNetwork: "Needs Wi-Fi or Personal Hotspot."
            case .socket(let reason, let address): "iOS refused the connection to \(address): \(reason)"
            case .noAnswer: "Lockdown didn't answer."
            case .otherDevice: "The pairing file is for another device, or this iPhone no longer accepts it."
            }
        }
    }

    /// This iPhone's address on Wi-Fi, else on its Personal Hotspot.
    var address: String

    static func current(_ interfaces: [NetworkInterface] = NetworkInterface.all()) -> OwnServices? {
        let usable = interfaces.filter(\.hasLocalIPv4)
        let own = usable.first { $0.name == "en0" } ?? usable.first(where: \.isHotspot) ?? usable.first(where: \.isWiFi)
        return own.map { OwnServices(address: $0.address) }
    }

    /// Whether an app on this system can do this.
    static var isSupported: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    /// Returns a connected socket that the caller closes.
    func connect(to port: Int) async throws -> CInt {
        #if os(iOS)
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try openSocket(port: port) })
            }
        }
        #else
        throw Error.noNetwork
        #endif
    }

    #if os(iOS)
    private func openSocket(port: Int) throws -> CInt {
        func failure(_ code: CInt) -> Error { .socket("\(String(cString: strerror(code))) (\(code))", address: address) }

        var destination = sockaddr_in6()
        destination.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        destination.sin6_family = sa_family_t(AF_INET6)
        destination.sin6_port = in_port_t(UInt16(truncatingIfNeeded: port).bigEndian)
        guard inet_pton(AF_INET6, "::ffff:\(address)", &destination.sin6_addr) == 1 else { throw failure(EINVAL) }

        let socket = Darwin.socket(AF_INET6, SOCK_STREAM, 0)
        guard socket >= 0 else { throw failure(errno) }
        var isConnected = false
        defer { if !isConnected { close(socket) } }

        var no: CInt = 0
        var loopback = if_nametoindex("lo0")
        guard setsockopt(socket, IPPROTO_IPV6, IPV6_V6ONLY, &no, socklen_t(MemoryLayout<CInt>.size)) == 0,
              setsockopt(socket, IPPROTO_IPV6, IPV6_BOUND_IF, &loopback, socklen_t(MemoryLayout<UInt32>.size)) == 0,
              fcntl(socket, F_SETFL, fcntl(socket, F_GETFL) | O_NONBLOCK) == 0
        else { throw failure(errno) }

        let result = withUnsafePointer(to: &destination) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
            }
        }
        if result != 0 {
            guard errno == EINPROGRESS else { throw failure(errno) }
            var poll = pollfd(fd: socket, events: Int16(POLLOUT), revents: 0)
            guard Darwin.poll(&poll, 1, 3000) > 0 else { throw failure(ETIMEDOUT) }
            var code: CInt = 0
            var length = socklen_t(MemoryLayout<CInt>.size)
            getsockopt(socket, SOL_SOCKET, SO_ERROR, &code, &length)
            guard code == 0 else { throw failure(code) }
        }
        isConnected = true
        return socket
    }
    #endif

    // MARK: - Whose pairing file is it?

    /// Checks that `pairRecord` is for the device `connect` reaches lockdown of: it only starts a
    /// session for hosts it was paired with.
    static func check(
        pairRecord: Data, timeout: Duration = .seconds(3), connect: @Sendable () async throws -> CInt
    ) async throws {
        let object = try PropertyListSerialization.propertyList(from: pairRecord, format: nil)
        guard let record = object as? [String: Any], let hostID = record["HostID"] as? String,
              let systemBUID = record["SystemBUID"] as? String
        else { throw NetworkMux.Error.invalidPairingFile }
        let request = try TunnelLockdown.frame([
            "Label": "xtool", "ProtocolVersion": "2", "Request": "StartSession",
            "HostID": hostID, "SystemBUID": systemBUID,
        ])
        let socket = try await connect()
        // NIO closes the socket from here on.
        let channel = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .withConnectedSocket(socket) { channel in
                channel.eventLoop.makeCompletedFuture {
                    try NIOAsyncChannel<ByteBuffer, ByteBuffer>(wrappingChannelSynchronously: channel)
                }
            }
        let accepted = try await withThrowingTaskGroup(of: Bool?.self) { group in
            group.addTask { try await startsSession(request, over: channel) }
            group.addTask {
                try await Task.sleep(for: timeout)
                return nil
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
        guard let accepted else { throw Error.noAnswer }
        guard accepted else { throw Error.otherDevice }
    }

    /// Nil when lockdown hung up.
    private static func startsSession(
        _ request: Data, over channel: NIOAsyncChannel<ByteBuffer, ByteBuffer>
    ) async throws -> Bool? {
        try await channel.executeThenClose { inbound, outbound in
            try await outbound.write(ByteBuffer(bytes: request))
            var received = Data()
            for try await chunk in inbound {
                received.append(contentsOf: chunk.readableBytesView)
                guard received.count >= 4 else { continue }
                let length = received.prefix(4).reduce(0) { $0 << 8 | Int($1) }
                guard received.count >= 4 + length else { continue }
                let body = Data(received.dropFirst(4).prefix(length))
                let reply = try PropertyListSerialization.propertyList(from: body, format: nil) as? [String: Any]
                return reply?["SessionID"] != nil && reply?["Error"] == nil
            }
            return nil
        }
    }
}

/// One address of a network interface of this device.
struct NetworkInterface: Hashable, Sendable {
    var name: String
    var address: String

    /// iOS calls its Wi-Fi en0, and bridge100 is its Personal Hotspot.
    var isWiFi: Bool { name.hasPrefix("en") }
    var isHotspot: Bool { name.hasPrefix("bridge") }
    var isTunnel: Bool { name.hasPrefix("utun") }

    private var ipv4: [UInt8]? {
        let parts = address.split(separator: ".").compactMap { UInt8($0) }
        return parts.count == 4 ? parts : nil
    }

    /// Has an address that isn't self-assigned on Wi-Fi or Personal Hotspot.
    var hasLocalIPv4: Bool {
        guard isWiFi || isHotspot, let ipv4 else { return false }
        return !ipv4.starts(with: [169, 254])
    }

    static func all() -> [NetworkInterface] {
        ((try? System.enumerateDevices()) ?? []).compactMap { device in
            device.address?.ipAddress.map { NetworkInterface(name: device.name, address: $0) }
        }
    }

    /// Whether mobile data keeps this iPhone from reaching itself at `target` through a loopback
    /// VPN. Without Wi-Fi, iOS takes the VPN for a part of mobile data, and its pairing service
    /// refuses new connections from there. Connections made before go on.
    static func mobileDataBlocks(_ target: String, _ interfaces: [NetworkInterface] = all()) -> Bool {
        guard !interfaces.contains(where: { $0.isWiFi && $0.hasLocalIPv4 }) else { return false }
        // LocalDevVPN's own end is in another /24 in some versions.
        let network = target.split(separator: ".").prefix(2)
        return interfaces.contains { $0.isTunnel && $0.address.split(separator: ".").prefix(2) == network }
    }
}
