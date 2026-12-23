import Foundation
import NIOCore
import NIOPosix
import NIOConcurrencyHelpers
import XUtils
#if canImport(Android)
import Android
#endif

/// Finds iOS devices on the local network the way Xcode does: they advertise
/// `_apple-mobdev2._tcp` over Bonjour once Wi-Fi connections are enabled, with an
/// instance name that starts with their Wi-Fi MAC address (`aa:bb:cc:dd:ee:ff@...`).
///
/// Queries are sent as mDNS "legacy unicast" queries (from an ephemeral port, RFC 6762
/// §6.7), so devices answer straight to us. That works without receiving multicast,
/// which Android apps can't do without a multicast lock.
///
/// Not every network lets that through, so the same question goes out in every ``Way``. An
/// iPhone doesn't always offer that service either, so the queries also ask for the ones it
/// has besides; lockdown then says which of the devices that answered is which.
package enum DeviceDiscovery {
    /// How a query is sent. Routers and access points often drop some of these.
    package enum Way: String, Sendable, CaseIterable {
        case multicast = "multicast"
        case ipv6Multicast = "IPv6 multicast"
        case direct = "asked directly"
    }

    struct Found: Sendable, Hashable {
        /// Lowercased Wi-Fi MAC address, e.g. `aa:bb:cc:dd:ee:ff`.
        var macAddress: String
        /// IPv4 address (preferred) or IPv6.
        var ipAddress: String
    }

    static let service = "_apple-mobdev2._tcp.local"

    /// iOS 17 and later: offered to the computers a device is paired with.
    private static let remotePairingService = "_remotepairing._tcp.local"
    /// Asks a device which services it has, whatever they are (RFC 6763 §9).
    private static let serviceList = "_services._dns-sd._udp.local"

    /// Browses for up to `timeout` and returns what answered. Stops early once `isDone` is
    /// satisfied with the devices found.
    ///
    /// Besides the multicast queries, every host on the local subnet is asked directly
    /// (unicast to port 5353, RFC 6762 §5.5). Sleeping iPhones and Wi-Fi power saving
    /// often drop multicast, but they answer a query addressed to them.
    static func browse(
        timeout: TimeAmount = .seconds(4),
        until isDone: @Sendable ([Found]) -> Bool = { _ in false }
    ) async throws -> Records {
        try await browse([service, remotePairingService, serviceList], timeout: timeout) { isDone($0.found) }
    }

    /// Where the devices that offer remote pairing (iOS 27's cable-free kind) listen for the
    /// computers they were paired with.
    static func remotePairingEndpoints(timeout: TimeAmount = .seconds(3)) async throws -> [Endpoint] {
        try await browse([remotePairingService], timeout: timeout) { _ in false }.endpoints
    }

    struct Endpoint: Sendable, Hashable {
        var ipAddress: String
        var port: Int
    }

    private static func browse(
        _ services: [String], timeout: TimeAmount, until isDone: @Sendable (Records) -> Bool
    ) async throws -> Records {
        let collected = NIOLockedValueBox(Records(service: services[0]))
        let sockets = await openSockets(collecting: collected)
        defer { sockets.forEach { $0.channel.close(promise: nil) } }

        let questions = services.map { ($0, DNSMessage.RecordType.ptr) }
        let start = NIODeadline.now()
        let deadline = start + timeout
        var round = 0
        while NIODeadline.now() < deadline {
            // Things we know the name of, but not where they are.
            let unresolved = collected.withLockedValue { $0.unresolved }
            for socket in sockets {
                // The sweep is ~250 packets, so only every few rounds.
                guard socket.way != .direct || round % 4 == 0 else { continue }
                for destination in socket.destinations {
                    // iOS apps can't multicast without a special entitlement; the sweep still works.
                    send(socket.channel, to: destination, questions: questions)
                    if socket.way != .direct, !unresolved.isEmpty {
                        send(socket.channel, to: destination, questions: unresolved)
                    }
                }
                socket.channel.flush()
            }
            // Answers come fast; query often at first, then back off.
            let pause: UInt64 = round < 4 ? 250_000_000 : 750_000_000
            try await Task.sleep(nanoseconds: pause)
            round += 1
            // Give stragglers a moment even when we're done.
            if NIODeadline.now() - start > .milliseconds(750),
               isDone(collected.withLockedValue { $0 }) {
                break
            }
        }
        return collected.withLockedValue { $0 }
    }

    // MARK: - Sockets

    private struct Socket {
        var way: Way
        var channel: Channel
        var destinations: [SocketAddress]
    }

    /// A socket for each way and network. Without saying which network it is for, a multicast
    /// goes to the default one: mobile data or a VPN when the Wi-Fi has no internet.
    private static func openSockets(collecting records: NIOLockedValueBox<Records>) async -> [Socket] {
        let port = 5353
        var sockets: [Socket] = []
        func open(
            _ way: Way, on subnet: LocalNetwork.Subnet, host: String, destinations: [String]
        ) async {
            let bootstrap = DatagramBootstrap(group: MultiThreadedEventLoopGroup.singleton)
                .channelOption(.socketOption(.so_reuseaddr), value: 1)
                .channelInitializer { $0.pipeline.addHandler(Collector(records: records, way: way)) }
            guard let channel = try? await bootstrap.bind(host: host, port: 0).get() else { return }
            await restrict(channel, to: subnet, way: way)
            let addresses = destinations.compactMap { try? SocketAddress(ipAddress: $0, port: port) }
            sockets.append(Socket(way: way, channel: channel, destinations: addresses))
        }
        for subnet in LocalNetwork.subnets() {
            let own = LocalNetwork.format(subnet.address)
            await open(.multicast, on: subnet, host: own, destinations: ["224.0.0.251"])
            await open(.ipv6Multicast, on: subnet, host: "::", destinations: ["ff02::fb"])
            await open(.direct, on: subnet, host: own, destinations: LocalNetwork.hosts(in: subnet))
        }
        return sockets
    }

    /// Keeps a socket on the network of `subnet`. If the system doesn't allow that, it uses the
    /// default one.
    private static func restrict(_ channel: Channel, to subnet: LocalNetwork.Subnet, way: Way) async {
        guard let provider = channel as? SocketOptionProvider else { return }
        #if os(Linux) || os(Android)
        // SO_BINDTODEVICE takes the interface's name: up to 15 bytes and a zero.
        var name: (UInt64, UInt64) = (0, 0)
        withUnsafeMutableBytes(of: &name) { $0.copyBytes(from: subnet.interface.utf8.prefix(15)) }
        let bindToDevice = NIOBSDSocket.Option(rawValue: 25)
        try? await provider.unsafeSetSocketOption(level: .socket, name: bindToDevice, value: name).get()
        #endif
        switch way {
        case .multicast:
            try? await provider.setIPMulticastIF(in_addr(s_addr: subnet.address.bigEndian)).get()
        case .ipv6Multicast:
            try? await provider.setIPv6MulticastIF(CUnsignedInt(subnet.interfaceIndex)).get()
        case .direct:
            break
        }
    }

    // MARK: - Records

    package struct Responder: Sendable {
        package var ways: Set<Way> = []
        package var services: Set<String> = []
    }

    struct Records: Sendable {
        var service = DeviceDiscovery.service
        /// instance name -> SRV target host
        var targets: [String: String] = [:]
        var ports: [String: Int] = [:]
        var instances: Set<String> = []
        var ipv4: [String: String] = [:]
        var ipv6: [String: String] = [:]
        /// Answers' source addresses, used when a device sends no address records.
        var sources: [String: String] = [:]

        /// What each device that answered offers, and which queries reached it. By IP address.
        var responders: [String: Responder] = [:]

        /// Questions for devices that said their name but not where they are.
        var unresolved: [(String, DNSMessage.RecordType)] {
            instances.filter { address(of: $0) == nil }.flatMap { instance -> [(String, DNSMessage.RecordType)] in
                targets[instance].map { [($0, .a), ($0, .aaaa)] } ?? [(instance, .srv)]
            }
        }

        /// Where any device answered, an iPhone or not.
        var addresses: [String] {
            Array(Set(found.map(\.ipAddress)).union(responders.keys))
        }

        var found: [Found] {
            instances.compactMap { instance in
                guard let mac = DeviceDiscovery.macAddress(fromInstance: instance),
                      let ip = address(of: instance)
                else { return nil }
                return Found(macAddress: mac, ipAddress: ip)
            }
        }

        var endpoints: [Endpoint] {
            instances.compactMap { instance in
                guard let ip = address(of: instance), let port = ports[instance] else { return nil }
                return Endpoint(ipAddress: ip, port: port)
            }
        }

        private func address(of instance: String) -> String? {
            targets[instance].flatMap { ipv4[$0] ?? ipv6[$0] } ?? sources[instance]
        }

        mutating func add(_ message: DNSMessage, from source: SocketAddress, way: Way) {
            // link-local addresses need a scope id to be usable; skip them
            let source = source.ipAddress.map(LocalNetwork.plainAddress).flatMap { $0.hasPrefix("fe80") ? nil : $0 }
            note(message, from: source, way: way)
            for record in message.records {
                switch record.data {
                case .ptr(let instance) where record.name.caseInsensitiveCompare(service) == .orderedSame:
                    instances.insert(instance)
                    if let source { sources[instance] = sources[instance] ?? source }
                case .srv(let target, let port) where record.name.lowercased().hasSuffix(service.lowercased()):
                    instances.insert(record.name)
                    targets[record.name] = target
                    ports[record.name] = port
                    if let source { sources[record.name] = sources[record.name] ?? source }
                case .a(let ip):
                    ipv4[record.name.lowercased()] = ip
                case .aaaa(let ip):
                    if !ip.lowercased().hasPrefix("fe80") { ipv6[record.name.lowercased()] = ip }
                default:
                    break
                }
            }
            targets = targets.mapValues { $0.lowercased() }
        }

        private mutating func note(_ message: DNSMessage, from source: String?, way: Way) {
            // An answer over IPv6 may come from an address we can't use, but name the IPv4 one.
            let addresses = message.records.compactMap { if case .a(let ip) = $0.data { ip } else { nil } }
            let services = message.records.compactMap { record -> String? in
                guard case .ptr(let name) = record.data else { return nil }
                return record.name.caseInsensitiveCompare(DeviceDiscovery.serviceList) == .orderedSame ? name : record.name
            }
            for ip in source.map({ [$0] }) ?? addresses {
                responders[ip, default: Responder()].ways.insert(way)
                responders[ip, default: Responder()].services.formUnion(services)
            }
        }
    }

    /// `aa:bb:cc:dd:ee:ff@fe80::...._apple-mobdev2._tcp.local` -> `aa:bb:cc:dd:ee:ff`
    static func macAddress(fromInstance instance: String) -> String? {
        guard let at = instance.firstIndex(of: "@") else { return nil }
        let mac = instance[..<at].lowercased()
        let parts = mac.split(separator: ":")
        guard parts.count == 6, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isHexDigit) }) else { return nil }
        return mac
    }

    private final class Collector: ChannelInboundHandler, Sendable {
        typealias InboundIn = AddressedEnvelope<ByteBuffer>
        let records: NIOLockedValueBox<Records>
        let way: Way
        init(records: NIOLockedValueBox<Records>, way: Way) {
            self.records = records
            self.way = way
        }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            let envelope = unwrapInboundIn(data)
            guard let message = DNSMessage(bytes: Array(envelope.data.readableBytesView)) else { return }
            records.withLockedValue { $0.add(message, from: envelope.remoteAddress, way: way) }
        }
    }

    /// Doesn't flush.
    private static func send(
        _ channel: Channel, to address: SocketAddress, questions: [(String, DNSMessage.RecordType)]
    ) {
        var buffer = channel.allocator.buffer(capacity: 512)
        buffer.writeBytes(DNSMessage.query(questions))
        channel.write(AddressedEnvelope(remoteAddress: address, data: buffer), promise: nil)
    }
}

// MARK: - Diagnosis

extension DeviceDiscovery {
    package struct Report: Sendable {
        package var networks: [String]
        package var devices: [(address: String, identity: Identity, answer: Responder)]
    }

    /// Everything on the network that answers Bonjour, to see what gets through.
    package static func report() async throws -> Report {
        let responders = try await browse().responders
        let hosts = WiFiPairings.all().compactMap(\.host)
        let identities = await withTaskGroup(of: (String, Identity).self) { group in
            for ip in responders.keys { group.addTask { (ip, await identify(ip, pairedWith: hosts)) } }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
        return Report(
            networks: LocalNetwork.subnets().map(\.description),
            devices: responders.sorted { $0.key < $1.key }.map { ($0.key, identities[$0.key] ?? .noLockdown, $0.value) }
        )
    }
}

// MARK: - DNS wire format

/// Just enough DNS to browse and resolve one service type.
struct DNSMessage {
    enum RecordType: UInt16 {
        case a = 1, ptr = 12, txt = 16, aaaa = 28, srv = 33
    }

    enum RecordData {
        case a(String)
        case aaaa(String)
        case ptr(String)
        case srv(target: String, port: Int)
        case other
    }

    struct Record {
        var name: String
        var data: RecordData
    }

    var records: [Record]

    static func query(_ questions: [(String, RecordType)]) -> [UInt8] {
        var out: [UInt8] = [0, 0, 0, 0] // id 0, standard query
        out += be16(UInt16(questions.count)) + be16(0) + be16(0) + be16(0)
        for (name, type) in questions {
            for label in name.split(separator: ".") {
                let bytes = Array(label.utf8.prefix(63))
                out.append(UInt8(bytes.count))
                out += bytes
            }
            out.append(0)
            out += be16(type.rawValue) + be16(0x8001) // class IN, unicast response wanted (QU)
        }
        return out
    }

    private static func be16(_ value: UInt16) -> [UInt8] {
        [UInt8(value >> 8), UInt8(value & 0xFF)]
    }

    init?(bytes: [UInt8]) {
        var reader = Reader(bytes: bytes)
        guard let header = reader.take(12) else { return nil }
        guard header[2] & 0x80 != 0 else { return nil } // responses only
        let count = { (i: Int) in Int(header[i]) << 8 | Int(header[i + 1]) }
        let questions = count(4)
        let answers = count(6) + count(8) + count(10)
        for _ in 0..<questions {
            guard reader.name() != nil, reader.take(4) != nil else { return nil }
        }
        var records: [Record] = []
        for _ in 0..<answers {
            guard let name = reader.name(), let fixed = reader.take(10) else { break }
            let type = UInt16(fixed[0]) << 8 | UInt16(fixed[1])
            let length = Int(fixed[8]) << 8 | Int(fixed[9])
            let start = reader.offset
            guard start + length <= bytes.count else { break }
            let data: RecordData
            switch RecordType(rawValue: type) {
            case .a where length == 4:
                data = .a(bytes[start..<start + 4].map(String.init).joined(separator: "."))
            case .aaaa where length == 16:
                let groups = stride(from: start, to: start + 16, by: 2).map {
                    String(UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]), radix: 16)
                }
                data = .aaaa(groups.joined(separator: ":"))
            case .ptr:
                data = reader.name().map(RecordData.ptr) ?? .other
            case .srv where length > 6:
                let port = Int(bytes[start + 4]) << 8 | Int(bytes[start + 5])
                reader.offset = start + 6
                data = reader.name().map { .srv(target: $0, port: port) } ?? .other
            default:
                data = .other
            }
            reader.offset = start + length
            records.append(Record(name: name, data: data))
        }
        self.records = records
    }

    private struct Reader {
        let bytes: [UInt8]
        var offset = 0

        mutating func take(_ count: Int) -> [UInt8]? {
            guard offset + count <= bytes.count else { return nil }
            defer { offset += count }
            return Array(bytes[offset..<offset + count])
        }

        /// Reads a (possibly compressed) domain name, without the trailing dot.
        mutating func name() -> String? {
            var labels: [String] = []
            var position = offset
            var jumped = false
            var jumps = 0
            while position < bytes.count {
                let length = Int(bytes[position])
                if length == 0 {
                    if !jumped { offset = position + 1 }
                    return labels.joined(separator: ".")
                }
                if length & 0xC0 == 0xC0 {
                    guard position + 1 < bytes.count, jumps < 32 else { return nil }
                    let pointer = (length & 0x3F) << 8 | Int(bytes[position + 1])
                    if !jumped { offset = position + 2 }
                    jumped = true
                    jumps += 1
                    position = pointer
                    continue
                }
                guard position + 1 + length <= bytes.count else { return nil }
                labels.append(String(decoding: bytes[position + 1..<position + 1 + length], as: UTF8.self))
                position += 1 + length
            }
            return nil
        }
    }
}

// MARK: - Identifying a device

extension DeviceDiscovery {
    /// This computer, as a device it was paired with knows it.
    struct PairedHost: Sendable {
        var udid: String
        var hostID: String
        var systemBUID: String?
    }

    /// What lockdown at an address says about itself.
    package enum Identity: Sendable, Equatable {
        case device(udid: String)
        /// An iOS device, but not one of ours. `reasons` are lockdown's.
        case unknown(reasons: [String])
        /// Nothing there speaks lockdown.
        case noLockdown

        package var udid: String? {
            if case .device(let udid) = self { udid } else { nil }
        }
    }

    /// Finds out which device is at `ipAddress`, since the Bonjour name of a device with a
    /// private Wi-Fi address doesn't tell. Asks for its UDID, which not every device gives away
    /// over Wi-Fi, and whether it knows this computer under the name of one of the pairings.
    static func identify(
        _ ipAddress: String, pairedWith hosts: [PairedHost], timeout: TimeAmount = .seconds(2)
    ) async -> Identity {
        await withTaskGroup(of: Identity.self) { group in
            group.addTask {
                let request = ["Request": "GetValue", "Key": "UniqueDeviceID"]
                return await ask(ipAddress, request, timeout: timeout) { $0["Value"] as? String }
            }
            for host in hosts {
                group.addTask {
                    var request = ["Request": "StartSession", "HostID": host.hostID]
                    request["SystemBUID"] = host.systemBUID
                    // A host it doesn't know gets an error instead.
                    return await ask(ipAddress, request, timeout: timeout) { reply in
                        reply["SessionID"] == nil ? nil : host.udid
                    }
                }
            }
            var reasons: Set<String> = []
            var speaksLockdown = false
            for await identity in group {
                switch identity {
                case .device:
                    group.cancelAll()
                    return identity
                case .unknown(let more):
                    speaksLockdown = true
                    reasons.formUnion(more)
                case .noLockdown:
                    break
                }
            }
            return speaksLockdown ? .unknown(reasons: reasons.sorted()) : .noLockdown
        }
    }

    private static func ask(
        _ ipAddress: String, _ request: [String: String], timeout: TimeAmount,
        udid: @escaping @Sendable ([String: Any]) -> String?
    ) async -> Identity {
        let answer = try? await withThrowingTaskGroup(of: Identity.self) { group in
            group.addTask {
                try await query(ipAddress, request) { reply in
                    if let udid = udid(reply) { return .device(udid: udid) }
                    return .unknown(reasons: ["\(request["Request"] ?? ""): \(reply["Error"] ?? "no value")"])
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout.nanoseconds))
                return .noLockdown
            }
            defer { group.cancelAll() }
            return try await group.next()
        }
        return (answer ?? nil) ?? .noLockdown
    }

    /// Sends one request that lockdown answers without encryption.
    private static func query(
        _ ipAddress: String, _ request: [String: String],
        read: @Sendable ([String: Any]) -> Identity
    ) async throws -> Identity {
        let address = try SocketAddress(ipAddress: ipAddress, port: Int(SockaddrLayout.lockdownPort))
        let channel = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .connectTimeout(.seconds(2))
            .connect(to: address) { channel in
                channel.eventLoop.makeCompletedFuture {
                    try NIOAsyncChannel<ByteBuffer, ByteBuffer>(wrappingChannelSynchronously: channel)
                }
            }
        let request = request.merging(["Label": "xtool", "ProtocolVersion": "2"]) { $1 }
        let body = try PropertyListSerialization.data(fromPropertyList: request, format: .xml, options: 0)
        return try await channel.executeThenClose { inbound, outbound in
            var packet = ByteBuffer()
            packet.writeInteger(UInt32(body.count), endianness: .big)
            packet.writeBytes(body)
            try await outbound.write(packet)

            var received = ByteBuffer()
            for try await chunk in inbound {
                var chunk = chunk
                received.writeBuffer(&chunk)
                guard let length = received.getInteger(at: received.readerIndex, endianness: .big, as: UInt32.self),
                      received.readableBytes >= 4 + Int(length),
                      let bytes = received.getBytes(at: received.readerIndex + 4, length: Int(length))
                else { continue }
                let reply = try PropertyListSerialization.propertyList(from: Data(bytes), format: nil)
                return read(reply as? [String: Any] ?? [:])
            }
            return .unknown(reasons: ["\(request["Request"] ?? ""): closed the connection"])
        }
    }
}
