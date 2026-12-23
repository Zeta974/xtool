#if canImport(Android)
import Android
#endif
import Foundation
import NIOCore
import NIOPosix

/// Offers a service over Bonjour where the system has no API for that: Linux, and Termux.
///
/// Android doesn't let apps receive multicasts without a permission Termux can't ask for, so
/// the questions of other devices may never arrive. The announcements are therefore repeated:
/// a device takes those for answers to what it's looking for (RFC 6762 §8.3). Questions that
/// do arrive are answered as well.
final class BonjourAdvertisement: Sendable {
    enum Error: LocalizedError {
        case noNetwork
        case portInUse(any Swift.Error)

        var errorDescription: String? {
            switch self {
            case .noNetwork: "This device isn't on a Wi-Fi network."
            case .portInUse(let error): "Bonjour's port (\(DNSRecord.port)) can't be used: \(error)"
            }
        }
    }

    private struct Network {
        var channel: any Channel
        var records: [DNSRecord]
    }

    private let networks: [Network]
    private let announcing: Task<Void, Never>

    /// Blocks for a moment.
    init(name: String, type: String, port: UInt16, txt: [String: String]) throws {
        let group = MultiThreadedEventLoopGroup.singleton
        let subnets = LocalNetwork.subnets()
        guard !subnets.isEmpty else { throw Error.noNetwork }
        let destination = try SocketAddress(ipAddress: DNSRecord.group, port: DNSRecord.port)
        var networks: [Network] = []
        do {
            for subnet in subnets {
                let address = LocalNetwork.format(subnet.address)
                let records = DNSRecord.service(name: name, type: type, port: port, txt: txt, address: address)
                let channel = try DatagramBootstrap(group: group)
                    // The system's own Bonjour service has this port as well.
                    .channelOption(.socketOption(.so_reuseaddr), value: 1)
                    .channelInitializer { channel in
                        channel.pipeline.addHandler(Answerer(
                            service: "\(type).local", answer: DNSRecord.message(records)
                        ))
                    }
                    // Devices ignore answers from any other port.
                    .bind(host: "0.0.0.0", port: DNSRecord.port).wait()
                networks.append(Network(channel: channel, records: records))
                if let provider = channel as? any SocketOptionProvider {
                    // Else it goes to the default network, which can be mobile data.
                    try? provider.setIPMulticastIF(in_addr(s_addr: subnet.address.bigEndian)).wait()
                    try? provider.setIPMulticastTTL(255).wait()
                }
                if let multicast = channel as? any MulticastChannel {
                    let device = try? System.enumerateDevices().first {
                        $0.name == subnet.interface && $0.address?.protocol == .inet
                    }
                    try? multicast.joinGroup(destination, device: device).wait()
                }
            }
        } catch {
            networks.forEach { $0.channel.close(promise: nil) }
            throw Error.portInUse(error)
        }
        self.networks = networks
        announcing = Task { [networks] in
            while !Task.isCancelled {
                Self.announce(networks, to: destination)
                try? await Task.sleep(for: .seconds(1))
            }
            // Says goodbye, so that devices stop listing it.
            Self.announce(networks, to: destination, timeToLive: 0)
            for network in networks { try? await network.channel.close() }
        }
    }

    deinit { announcing.cancel() }

    /// The system's Bonjour reports problems later on. Here they all show up in `init`.
    func check() throws {}

    private static func announce(_ networks: [Network], to destination: SocketAddress, timeToLive: UInt32? = nil) {
        for network in networks {
            let message = ByteBuffer(bytes: DNSRecord.message(network.records, timeToLive: timeToLive))
            network.channel.writeAndFlush(AddressedEnvelope(remoteAddress: destination, data: message), promise: nil)
        }
    }

    private final class Answerer: ChannelInboundHandler, Sendable {
        typealias InboundIn = AddressedEnvelope<ByteBuffer>
        typealias OutboundOut = AddressedEnvelope<ByteBuffer>

        private let service: String
        private let answer: [UInt8]

        init(service: String, answer: [UInt8]) {
            self.service = service
            self.answer = answer
        }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            let envelope = unwrapInboundIn(data)
            guard DNSRecord.isQuestion(Array(envelope.data.readableBytesView), about: service) else { return }
            // Only to who asked: the others get the next announcement.
            let reply = AddressedEnvelope(remoteAddress: envelope.remoteAddress, data: ByteBuffer(bytes: answer))
            context.writeAndFlush(wrapOutboundOut(reply), promise: nil)
        }

        func errorCaught(context: ChannelHandlerContext, error: any Swift.Error) {
            // E.g. the Wi-Fi is off for a moment. The next announcement tries again.
        }
    }
}

/// A record of a service that's offered over Bonjour.
struct DNSRecord: Sendable {
    static let group = "224.0.0.251"
    static let port = 5353

    var name: [String]
    var type: DNSMessage.RecordType
    /// Whether nobody else has a record of this name and type.
    var isUnique = true
    var data: [UInt8]

    /// How long devices remember a service that went away without a word, in seconds.
    static let timeToLive: UInt32 = 20

    /// What's needed to find and use a service. `name` can have dots in it, `type` is like
    /// `_http._tcp`.
    static func service(name: String, type: String, port: UInt16, txt: [String: String], address: String) -> [DNSRecord] {
        let service = type.split(separator: ".").map(String.init) + ["local"]
        let instance = [name] + service
        let host = ["xtool-\(name.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(12))", "local"]
        let text = txt.sorted { $0.key < $1.key }.flatMap { entry -> [UInt8] in
            let text = "\(entry.key)=\(entry.value)".utf8.prefix(255)
            return [UInt8(text.count)] + text
        }
        return [
            DNSRecord(name: service, type: .ptr, isUnique: false, data: encode(instance)),
            // priority, weight, port, host
            DNSRecord(name: instance, type: .srv, data: [0, 0, 0, 0] + bytes(port) + encode(host)),
            DNSRecord(name: instance, type: .txt, data: text.isEmpty ? [0] : text),
            DNSRecord(name: host, type: .a, data: address.split(separator: ".").compactMap { UInt8($0) }),
        ]
    }

    /// An announcement, or an answer, with these records.
    static func message(_ records: [DNSRecord], timeToLive: UInt32? = nil) -> [UInt8] {
        // id, flags (an answer, from who should know), questions, answers, and two other counts
        let header = [0, 0x8400, 0, UInt16(records.count), 0, 0].flatMap { bytes($0) }
        return records.reduce(into: header) { message, record in
            message += encode(record.name) + bytes(record.type.rawValue)
            // class IN, and whether to forget what others said about this name
            message += bytes(UInt16(record.isUnique ? 0x8001 : 1))
            message += bytes(timeToLive ?? Self.timeToLive) + bytes(UInt16(record.data.count)) + record.data
        }
    }

    /// Whether a message asks for `service`, or for something that belongs to it.
    static func isQuestion(_ message: [UInt8], about service: String) -> Bool {
        guard message.count > 12, message[2] & 0x80 == 0, let label = service.split(separator: ".").first else {
            return false
        }
        let wanted = [UInt8(label.utf8.count)] + label.lowercased().utf8
        let text = String(decoding: message, as: Unicode.ASCII.self).lowercased()
        return text.contains(String(decoding: wanted, as: Unicode.ASCII.self))
    }

    private static func encode(_ name: [String]) -> [UInt8] {
        name.flatMap { label in [UInt8(label.utf8.prefix(63).count)] + label.utf8.prefix(63) } + [0]
    }

    private static func bytes(_ value: some FixedWidthInteger) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian) { Array($0) }
    }
}
