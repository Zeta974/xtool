import Foundation
import NIOCore
import NIOPosix
import NIOConcurrencyHelpers
import XUtils

/// Finds iOS devices on the local network the way Xcode does: they advertise
/// `_apple-mobdev2._tcp` over Bonjour once Wi-Fi connections are enabled, with an
/// instance name that starts with their Wi-Fi MAC address (`aa:bb:cc:dd:ee:ff@...`).
///
/// Queries are sent as mDNS "legacy unicast" queries (from an ephemeral port, RFC 6762
/// §6.7), so devices answer straight to us. That works without receiving multicast,
/// which Android apps can't do without a multicast lock.
enum DeviceDiscovery {
    struct Found: Sendable, Hashable {
        /// Lowercased Wi-Fi MAC address, e.g. `aa:bb:cc:dd:ee:ff`.
        var macAddress: String
        /// IPv4 address (preferred) or IPv6.
        var ipAddress: String
    }

    static let service = "_apple-mobdev2._tcp.local"

    /// Browses for up to `timeout` and returns every device that answered. Stops early
    /// once `isDone` is satisfied with what was found.
    ///
    /// Besides the multicast query, every host on the local subnet is asked directly
    /// (unicast to port 5353, RFC 6762 §5.5). Sleeping iPhones and Wi-Fi power saving
    /// often drop multicast, but they answer a query addressed to them.
    static func browse(
        timeout: TimeAmount = .seconds(4),
        until isDone: @Sendable ([Found]) -> Bool = { _ in false }
    ) async throws -> [Found] {
        try await browse(service, timeout: timeout) { isDone($0.found) }.found
    }

    /// Where the devices that offer remote pairing (iOS 27's cable-free kind) listen for the
    /// computers they were paired with.
    static func remotePairingEndpoints(timeout: TimeAmount = .seconds(3)) async throws -> [Endpoint] {
        try await browse("_remotepairing._tcp.local", timeout: timeout) { _ in false }.endpoints
    }

    struct Endpoint: Sendable, Hashable {
        var ipAddress: String
        var port: Int
    }

    private static func browse(
        _ service: String, timeout: TimeAmount, until isDone: @Sendable (Records) -> Bool
    ) async throws -> Records {
        let collected = NIOLockedValueBox(Records(service: service))
        let channel = try await DatagramBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .channelOption(.socketOption(.so_reuseaddr), value: 1)
            .channelOption(.socketOption(.so_broadcast), value: 1)
            .channelInitializer { channel in
                channel.pipeline.addHandler(Collector(records: collected))
            }
            .bind(host: "0.0.0.0", port: 0)
            .get()
        defer { channel.close(promise: nil) }

        let group = try SocketAddress(ipAddress: "224.0.0.251", port: 5353)
        let neighbours = LocalNetwork.hosts().compactMap { try? SocketAddress(ipAddress: $0, port: 5353) }
        let start = NIODeadline.now()
        let deadline = start + timeout
        var round = 0
        while NIODeadline.now() < deadline {
            // iOS apps can't multicast without a special entitlement; the unicast sweep still works.
            try? await send(channel, to: group, questions: [(service, .ptr)])
            // Unicast sweep on the first round and then every few rounds; it's ~250 packets.
            if round % 4 == 0 {
                for host in neighbours {
                    try? await send(channel, to: host, questions: [(service, .ptr)], flush: false)
                }
                channel.flush()
            }
            // Hosts we know the name of but not the address of.
            let unresolved = collected.withLockedValue { $0.unresolvedHosts }
            if !unresolved.isEmpty {
                try? await send(channel, to: group, questions: unresolved.flatMap { [($0, .a), ($0, .aaaa)] })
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

    // MARK: - Records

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

        var unresolvedHosts: [String] {
            instances.compactMap { targets[$0] }.filter { ipv4[$0] == nil && ipv6[$0] == nil }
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

        mutating func add(_ message: DNSMessage, from source: SocketAddress) {
            for record in message.records {
                switch record.data {
                case .ptr(let instance) where record.name.caseInsensitiveCompare(service) == .orderedSame:
                    instances.insert(instance)
                    if let ip = source.ipAddress { sources[instance] = sources[instance] ?? ip }
                case .srv(let target, let port) where record.name.lowercased().hasSuffix(service.lowercased()):
                    instances.insert(record.name)
                    targets[record.name] = target
                    ports[record.name] = port
                    if let ip = source.ipAddress { sources[record.name] = sources[record.name] ?? ip }
                case .a(let ip):
                    ipv4[record.name.lowercased()] = ip
                case .aaaa(let ip):
                    // link-local addresses need a scope id to be usable; skip them
                    if !ip.lowercased().hasPrefix("fe80") { ipv6[record.name.lowercased()] = ip }
                default:
                    break
                }
            }
            targets = targets.mapValues { $0.lowercased() }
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
        init(records: NIOLockedValueBox<Records>) { self.records = records }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            let envelope = unwrapInboundIn(data)
            guard let message = DNSMessage(bytes: Array(envelope.data.readableBytesView)) else { return }
            records.withLockedValue { $0.add(message, from: envelope.remoteAddress) }
        }
    }

    private static func send(
        _ channel: Channel, to address: SocketAddress, questions: [(String, DNSMessage.RecordType)],
        flush: Bool = true
    ) async throws {
        var buffer = channel.allocator.buffer(capacity: 512)
        buffer.writeBytes(DNSMessage.query(questions))
        let envelope = AddressedEnvelope(remoteAddress: address, data: buffer)
        if flush {
            try await channel.writeAndFlush(envelope).get()
        } else {
            channel.write(envelope, promise: nil)
        }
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
    /// Asks lockdown at `ipAddress` for the device's UDID. Works without a pairing
    /// (like `ideviceinfo -s`), so it identifies devices whose Bonjour name carries a
    /// private Wi-Fi address instead of the one recorded at pairing time.
    static func udid(at ipAddress: String, timeout: TimeAmount = .seconds(2)) async -> String? {
        let result = try? await withThrowingTaskGroup(of: String?.self) { group in
            group.addTask { try await queryUDID(at: ipAddress) }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout.nanoseconds))
                return nil
            }
            let first = try await group.next() ?? nil
            group.cancelAll()
            return first
        }
        return result ?? nil
    }

    private static func queryUDID(at ipAddress: String) async throws -> String? {
        let address = try SocketAddress(ipAddress: ipAddress, port: Int(SockaddrLayout.lockdownPort))
        let channel = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .connectTimeout(.seconds(2))
            .connect(to: address) { channel in
                channel.eventLoop.makeCompletedFuture {
                    try NIOAsyncChannel<ByteBuffer, ByteBuffer>(wrappingChannelSynchronously: channel)
                }
            }
        let request: [String: Any] = ["Label": "xtool", "Request": "GetValue", "Key": "UniqueDeviceID"]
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
                return (reply as? [String: Any])?["Value"] as? String
            }
            return nil
        }
    }
}
