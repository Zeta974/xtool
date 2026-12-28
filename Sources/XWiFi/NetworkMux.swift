import Foundation
import NIOCore
import NIOPosix
import NIOConcurrencyHelpers
import XUtils

/// A device that ``NetworkMux`` exposes to usbmuxd clients.
package struct NetworkMuxDevice: Sendable {
    package var id: Int
    package var udid: String
    package enum Route: Sendable {
        /// The device's address on the network (lockdown listens on port 62078).
        case address(SocketAddress)
        /// For a device paired from its own settings (iOS 27).
        case tunnel(any DeviceTunnel)
        /// For a device that takes a pair record, but that only this process can connect to.
        /// Returns a connected socket that the caller closes.
        case sockets(@Sendable (_ port: Int) async throws -> CInt)
    }

    package var route: Route
    package var address: SocketAddress? {
        if case .address(let address) = route { address } else { nil }
    }
    /// The raw pair record (pairing file) contents.
    var pairRecord: Data
    var systemBUID: String?
    /// Where `SavePairRecord` writes updates, if anywhere.
    var pairRecordURL: URL?

    package init(id: Int, address: SocketAddress, pairRecord: Data, pairRecordURL: URL?, udid: String? = nil) throws {
        try self.init(
            id: id, route: .address(address), pairRecord: pairRecord, pairRecordURL: pairRecordURL, udid: udid
        )
    }

    package init(id: Int, route: Route, pairRecord: Data, pairRecordURL: URL?, udid: String? = nil) throws {
        var format: PropertyListSerialization.PropertyListFormat = .xml
        let object = try PropertyListSerialization.propertyList(from: pairRecord, options: [], format: &format)
        guard let plist = object as? [String: Any] else { throw NetworkMux.Error.invalidPairingFile }
        guard let udid = udid ?? (plist["UDID"] as? String) else { throw NetworkMux.Error.missingUDID }
        self.id = id
        self.udid = udid
        self.route = route
        self.pairRecord = pairRecord
        self.systemBUID = plist["SystemBUID"] as? String
        self.pairRecordURL = pairRecordURL
    }

    package init(id: Int, udid: String, tunnel: any DeviceTunnel) throws {
        let record = TunnelLockdown.pairRecord(udid: udid)
        self.id = id
        self.udid = udid
        self.route = .tunnel(tunnel)
        self.pairRecord = try PropertyListSerialization.data(fromPropertyList: record, format: .xml, options: 0)
        self.systemBUID = record["SystemBUID"] as? String
    }
}

/// A minimal usbmuxd replacement for devices reachable over Wi-Fi.
///
/// It speaks the usbmuxd socket protocol, so libimobiledevice (and therefore xtool)
/// can use it via `USBMUXD_SOCKET_ADDRESS` or the default socket path. It lists the
/// configured devices as network devices and serves their pair records; libimobiledevice
/// then connects to lockdown (and every service it starts) on the device directly.
/// `Connect` requests are proxied over TCP too, for clients that go through usbmuxd.
/// Devices without an address clients can use, like those behind a ``DeviceTunnel``, are always listed
/// as USB devices, which makes every connection to them such a request.
///
/// This is the same job netmuxd does, without mDNS discovery: the device address is given.
package final class NetworkMux: Sendable {
    package typealias ClientChannel = NIOAsyncChannel<ByteBuffer, ByteBuffer>
    package typealias ServerChannel = NIOAsyncChannel<ClientChannel, Never>

    package enum Error: Swift.Error, LocalizedError {
        case invalidPairingFile
        case missingUDID
        case unsupportedAddress(String)
        case noLockdown

        package var errorDescription: String? {
            switch self {
            case .invalidPairingFile:
                "The pairing file is not a valid pair record plist."
            case .missingUDID:
                "The pairing file has no UDID key. Pass the device's UDID with --udid."
            case .unsupportedAddress(let address):
                "Unsupported device address: \(address)"
            case .noLockdown:
                "The device doesn't offer its lockdown service."
            }
        }
    }

    package enum Advertisement: String, CaseIterable, Sendable {
        /// Report devices as network devices; clients connect to them directly.
        case network
        /// Report devices as USB devices; every connection is proxied through this server.
        case usb
    }

    private let devices: NIOLockedValueBox<[NetworkMuxDevice]>
    package let advertisement: Advertisement
    package let sockaddrLayout: SockaddrLayout
    let verbose: Bool

    package init(
        devices: [NetworkMuxDevice],
        advertisement: Advertisement = .network,
        sockaddrLayout: SockaddrLayout = .native,
        verbose: Bool = false
    ) {
        self.devices = NIOLockedValueBox(devices)
        self.advertisement = advertisement
        self.sockaddrLayout = sockaddrLayout
        self.verbose = verbose
    }

    package var currentDevices: [NetworkMuxDevice] {
        devices.withLockedValue { $0 }
    }

    /// Replaces the served devices, e.g. after one moved to another address.
    package func setDevices(_ devices: [NetworkMuxDevice]) {
        self.devices.withLockedValue { $0 = devices }
    }

    /// Binds to `address` and returns the server channel. Run it with ``serve(_:)``.
    package func bind(to address: SocketAddress) async throws -> ServerChannel {
        try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .bind(to: address) { channel in
                channel.eventLoop.makeCompletedFuture {
                    try NIOAsyncChannel<ByteBuffer, ByteBuffer>(wrappingChannelSynchronously: channel)
                }
            }
    }

    package func serve(_ server: ServerChannel) async throws {
        try await server.executeThenClose { clients in
            try await withThrowingDiscardingTaskGroup { group in
                for try await client in clients {
                    group.addTask {
                        do {
                            try await self.handle(client)
                        } catch {
                            self.log("client error: \(error)")
                        }
                    }
                }
            }
        }
    }

    private func log(_ message: @autoclosure () -> String) {
        guard verbose else { return }
        d.out.print("[wifi] \(message())", stream: .stderr)
    }

    // MARK: - Sessions

    private enum Next {
        case `continue`
        case proxy(to: NetworkMuxDevice, port: Int)
    }

    private func handle(_ client: ClientChannel) async throws {
        let clientChannel = client.channel
        try await client.executeThenClose { inbound, outbound in
            var buffer = ByteBuffer()
            var iterator = inbound.makeAsyncIterator()
            while let chunk = try await iterator.next() {
                buffer.writeImmutableBuffer(chunk)
                while let packet = try UsbmuxPacket.read(from: &buffer) {
                    let (replies, next) = try respond(to: packet)
                    for reply in replies {
                        try await outbound.write(reply.byteBuffer)
                    }
                    guard case .proxy(let device, let port) = next else { continue }

                    let connection: (channel: ClientChannel, lockdown: TunnelLockdown?)
                    do {
                        connection = try await connect(to: device, port: port)
                    } catch {
                        log("connect to \(device.udid) port \(port) failed: \(error)")
                        try await outbound.write(UsbmuxPacket.result(.connectionRefused, tag: packet.tag).byteBuffer)
                        continue
                    }
                    try await outbound.write(UsbmuxPacket.result(.ok, tag: packet.tag).byteBuffer)
                    log("proxying to \(device.udid) port \(port)")

                    // From here on the client socket is a raw pipe to the device, except that
                    // some of lockdown's work is done here for devices behind a tunnel.
                    var lockdown = connection.lockdown
                    try await connection.channel.executeThenClose { deviceInbound, deviceOutbound in
                        func pass(_ chunk: ByteBuffer) async throws {
                            guard let actions = try lockdown?.receive(chunk.readableBytesView) else {
                                return try await deviceOutbound.write(chunk)
                            }
                            for action in actions {
                                switch action {
                                case .forward(let data): try await deviceOutbound.write(ByteBuffer(bytes: data))
                                case .reply(let data): try await outbound.write(ByteBuffer(bytes: data))
                                }
                            }
                        }
                        if buffer.readableBytes > 0 { try await pass(buffer) }
                        try await withThrowingTaskGroup(of: Void.self) { group in
                            group.addTask {
                                for try await chunk in deviceInbound {
                                    try await outbound.write(chunk)
                                }
                                // the device hung up: end the client session too
                                clientChannel.close(promise: nil)
                            }
                            while let chunk = try await iterator.next() { try await pass(chunk) }
                            group.cancelAll()
                        }
                    }
                    return
                }
            }
        }
    }

    private func connect(
        to device: NetworkMuxDevice, port: Int
    ) async throws -> (channel: ClientChannel, lockdown: TunnelLockdown?) {
        let bootstrap = ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton).connectTimeout(.seconds(10))
        @Sendable func wrap(_ channel: any Channel) -> EventLoopFuture<ClientChannel> {
            channel.eventLoop.makeCompletedFuture {
                try ClientChannel(wrappingChannelSynchronously: channel)
            }
        }
        switch device.route {
        case .address(let address):
            let target = try address.withPort(port)
            return (try await bootstrap.connect(to: target, channelInitializer: wrap), nil)
        case .sockets(let open):
            // NIO closes the socket from here on, also when this fails.
            return (try await bootstrap.withConnectedSocket(await open(port), channelInitializer: wrap), nil)
        case .tunnel(let tunnel):
            let isLockdown = port == Int(SockaddrLayout.lockdownPort)
            let services = try await tunnel.services()
            let target: DeviceTunnelService
            if isLockdown {
                guard let lockdown = services[[String: DeviceTunnelService].lockdown] else { throw Error.noLockdown }
                target = lockdown
            } else {
                target = services.values.first { $0.port == port } ?? DeviceTunnelService(port: port, xpc: true)
            }
            let socket = try await tunnel.connect(to: target.port, checkIn: !target.xpc)
            // NIO closes the socket from here on, also when this fails.
            let channel = try await bootstrap.withConnectedSocket(socket, channelInitializer: wrap)
            return (channel, isLockdown ? TunnelLockdown(services: services) : nil)
        }
    }

    // MARK: - Requests

    private func respond(to packet: UsbmuxPacket) throws -> ([UsbmuxPacket], Next) {
        let tag = packet.tag
        guard packet.version == UsbmuxPacket.plistVersion, packet.message == UsbmuxPacket.plistMessage else {
            // binary (version 0) protocol; libusbmuxd retries with plists after this
            return ([try .result(.badVersion, tag: tag)], .continue)
        }
        let request = try packet.plistPayload()
        let type = request["MessageType"] as? String ?? ""
        log("request \(type) (tag \(tag))")

        if type == "Connect" {
            return try connect(request, tag: tag)
        }
        return (try reply(to: type, request: request, tag: tag), .continue)
    }

    private func reply(to type: String, request: [String: Any], tag: UInt32) throws -> [UsbmuxPacket] {
        switch type {
        case "ListDevices":
            [try .plist(["DeviceList": currentDevices.map(attachedMessage)], tag: tag)]
        case "Listen":
            // Keep the connection open: libusbmuxd treats a closed listener as "usbmuxd went away".
            try [UsbmuxPacket.result(.ok, tag: tag)]
                + currentDevices.map { try UsbmuxPacket.plist(attachedMessage(for: $0), tag: 0) }
        case "ReadBUID":
            [try .plist(["BUID": currentDevices.lazy.compactMap(\.systemBUID).first ?? ""], tag: tag)]
        case "ReadPairRecord":
            [try readPairRecord(request, tag: tag)]
        case "SavePairRecord":
            [try savePairRecord(request, tag: tag)]
        case "DeletePairRecord":
            // never delete the user's pairing file
            [try .result(.ok, tag: tag)]
        case "ListListeners":
            [try .plist(["ListenerList": [Any]()], tag: tag)]
        default:
            [try .result(.badCommand, tag: tag)]
        }
    }

    private func device(udid: String?) -> NetworkMuxDevice? {
        guard let udid else { return nil }
        return currentDevices.first { $0.udid.caseInsensitiveCompare(udid) == .orderedSame }
    }

    private func readPairRecord(_ request: [String: Any], tag: UInt32) throws -> UsbmuxPacket {
        guard let device = device(udid: request["PairRecordID"] as? String) else {
            // libimobiledevice maps result 2 to ENOENT ("no pair record")
            return try .result(.badDevice, tag: tag)
        }
        return try .plist(["PairRecordData": device.pairRecord], tag: tag)
    }

    private func savePairRecord(_ request: [String: Any], tag: UInt32) throws -> UsbmuxPacket {
        guard let udid = request["PairRecordID"] as? String,
              let data = request["PairRecordData"] as? Data,
              let existing = device(udid: udid),
              case .address(let address) = existing.route
        else { return try .result(.badDevice, tag: tag) }
        let updated = try NetworkMuxDevice(
            id: existing.id, address: address, pairRecord: data,
            pairRecordURL: existing.pairRecordURL, udid: existing.udid
        )
        devices.withLockedValue { devices in
            if let index = devices.firstIndex(where: { $0.id == existing.id }) {
                devices[index] = updated
            }
        }
        if let url = existing.pairRecordURL {
            try data.write(to: url, options: .atomic)
        }
        return try .result(.ok, tag: tag)
    }

    private func connect(_ request: [String: Any], tag: UInt32) throws -> ([UsbmuxPacket], Next) {
        guard let id = request.usbmuxInteger("DeviceID"),
              let rawPort = request.usbmuxInteger("PortNumber"),
              let device = currentDevices.first(where: { $0.id == id })
        else { return ([try .result(.badDevice, tag: tag)], .continue) }
        // libusbmuxd sends htons(port) as an integer
        let port = Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: rawPort)))
        return ([], .proxy(to: device, port: port))
    }

    func attachedMessage(for device: NetworkMuxDevice) -> [String: Any] {
        ["MessageType": "Attached", "DeviceID": device.id, "Properties": properties(for: device)]
    }

    func properties(for device: NetworkMuxDevice) -> [String: Any] {
        var properties: [String: Any] = [
            "DeviceID": device.id,
            "SerialNumber": device.udid,
        ]
        switch (advertisement, device.route) {
        case (.network, .address(let address)):
            properties["ConnectionType"] = "Network"
            properties["NetworkAddress"] = Data(sockaddrLayout.encode(address) ?? [])
            properties["EscapedFullServiceName"] = "\(device.udid)._apple-mobdev2._tcp.local."
            properties["InterfaceIndex"] = 0
        case (.usb, _), (_, .tunnel), (_, .sockets):
            properties["ConnectionType"] = "USB"
            properties["ConnectionSpeed"] = 480_000_000
            properties["LocationID"] = device.id
            properties["ProductID"] = 0x12A8
        }
        return properties
    }
}

extension SocketAddress {
    func withPort(_ port: Int) throws -> SocketAddress {
        switch self {
        case .v4, .v6:
            guard let ip = ipAddress else { throw NetworkMux.Error.unsupportedAddress("\(self)") }
            return try SocketAddress(ipAddress: ip, port: port)
        case .unixDomainSocket:
            throw NetworkMux.Error.unsupportedAddress("\(self)")
        }
    }
}
