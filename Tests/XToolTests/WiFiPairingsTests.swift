import Foundation
import NIOCore
import NIOPosix
import Testing
@testable import XWiFi

// They all listen on lockdown's port.
@Suite(.serialized) struct WiFiPairingsTests {
    /// Some networks block Bonjour, which would take its whole timeout to find nothing.
    @Test func findsADeviceWhereItWasWithoutWaitingForBonjour() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let udid = "00008140-0000000000000000"
        let entry = WiFiPairings.Entry(
            udid: udid,
            url: directory.appendingPathComponent("\(udid).plist"),
            knownAddresses: ["127.0.0.1"]
        )
        // The tests that run at the same time can hold this one up for seconds.
        let start = ContinuousClock.now
        let located = try await withLockdown { request in
            request["Request"] == "GetValue" ? ["Value": udid] : ["Error": "InvalidHostID"]
        } operation: {
            await WiFiPairings.locate([entry], timeout: .seconds(120))
        }
        #expect(ContinuousClock.now - start < .seconds(100))
        #expect(located.map(\.address) == ["127.0.0.1"])
        #expect(located.map(\.method) == ["last address"])
    }

    /// An iPhone that doesn't tell its UDID over Wi-Fi still knows the computers it's paired with.
    @Test func recognizesADeviceByItsPairing() async throws {
        let other = DeviceDiscovery.PairedHost(udid: "other iPhone", hostID: "theirs", systemBUID: "2")
        let ours = DeviceDiscovery.PairedHost(udid: "our iPhone", hostID: "ours", systemBUID: "1")
        func identify(pairedWith hosts: [DeviceDiscovery.PairedHost]) async -> DeviceDiscovery.Identity {
            await DeviceDiscovery.identify("127.0.0.1", pairedWith: hosts, timeout: .seconds(100))
        }
        try await withLockdown { request in
            guard request["Request"] == "StartSession" else { return ["Error": "GetProhibited"] }
            return request["HostID"] == "ours" ? ["SessionID": "1"] : ["Error": "InvalidHostID"]
        } operation: {
            #expect(await identify(pairedWith: [other, ours]) == .device(udid: "our iPhone"))
            #expect(await identify(pairedWith: [other]) == .unknown(
                reasons: ["GetValue: GetProhibited", "StartSession: InvalidHostID"]
            ))
        }
    }

    /// Runs `operation` with a stand-in for a device's lockdown at 127.0.0.1.
    private func withLockdown<T: Sendable>(
        reply: @escaping @Sendable ([String: String]) -> [String: String],
        operation: () async -> T
    ) async throws -> T {
        let server = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { $0.pipeline.addHandler(Lockdown(reply: reply)) }
            .bind(host: "127.0.0.1", port: Int(SockaddrLayout.lockdownPort))
            .get()
        let result = await operation()
        // The next test needs the port.
        try await server.close()
        return result
    }
}

/// Answers each request with what `reply` returns.
private final class Lockdown: ChannelInboundHandler {
    typealias InboundIn = ByteBuffer
    typealias OutboundOut = ByteBuffer

    private let reply: @Sendable ([String: String]) -> [String: String]

    init(reply: @escaping @Sendable ([String: String]) -> [String: String]) {
        self.reply = reply
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let bytes = unwrapInboundIn(data).readableBytesView.dropFirst(4)
        guard let request = try? PropertyListSerialization.propertyList(from: Data(bytes), format: nil),
              let body = try? PropertyListSerialization.data(
                fromPropertyList: reply(request as? [String: String] ?? [:]), format: .xml, options: 0
              )
        else { return }
        var packet = context.channel.allocator.buffer(capacity: body.count + 4)
        packet.writeInteger(UInt32(body.count))
        packet.writeBytes(body)
        context.writeAndFlush(wrapOutboundOut(packet), promise: nil)
    }
}

struct DeviceDiscoveryTests {
    private let iPhone = "192.168.1.20"

    /// A response with `records` (name, type, data).
    private func message(_ records: [(String, UInt16, [UInt8])]) throws -> DNSMessage {
        var bytes: [UInt8] = [0, 0, 0x84, 0, 0, 0, 0, UInt8(records.count), 0, 0, 0, 0]
        for (name, type, data) in records {
            bytes += encoded(name) + [0, UInt8(type), 0, 1, 0, 0, 0, 10, 0, UInt8(data.count)] + data
        }
        return try #require(DNSMessage(bytes: bytes))
    }

    private func encoded(_ name: String) -> [UInt8] {
        name.split(separator: ".").flatMap { [UInt8($0.utf8.count)] + Array($0.utf8) } + [0]
    }

    /// An iPhone that doesn't offer Wi-Fi sync on this network, but something else.
    @Test func notesDevicesWithoutTheService() throws {
        let list = try message([("_services._dns-sd._udp.local", 12, encoded("_remotepairing._tcp.local"))])
        var records = DeviceDiscovery.Records()
        records.add(list, from: try SocketAddress(ipAddress: iPhone, port: 5353), way: .direct)
        #expect(records.found.isEmpty)
        #expect(records.addresses == [iPhone])
        #expect(records.responders[iPhone]?.ways == [.direct])
        #expect(records.responders[iPhone]?.services == ["_remotepairing._tcp.local"])
    }

    /// Answers over IPv6 come from a link-local address, which can't be connected to as it is.
    @Test func resolvesDevicesThatAnswerOverIPv6() throws {
        let linkLocal = try SocketAddress(ipAddress: "fe80::1", port: 5353)
        let instance = "aa:bb:cc:dd:ee:ff@fe80::1._apple-mobdev2._tcp.local"
        var records = DeviceDiscovery.Records()
        records.add(
            try message([(DeviceDiscovery.service, 12, encoded(instance))]), from: linkLocal, way: .ipv6Multicast
        )
        #expect(records.addresses.isEmpty)
        #expect(records.unresolved.map(\.0) == [instance])

        records.add(
            try message([
                (instance, 33, [0, 0, 0, 0, 0xF2, 0x7E] + encoded("iPhone.local")),
                ("iPhone.local", 1, [192, 168, 1, 20]),
            ]),
            from: linkLocal, way: .ipv6Multicast
        )
        #expect(records.unresolved.isEmpty)
        #expect(records.found.map(\.ipAddress) == [iPhone])
        #expect(records.addresses == [iPhone])
    }
}
