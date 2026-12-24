@testable import XToolSupport
@testable import XWiFi
import CustomDump
import Foundation
import NIOCore
import NIOPosix
import SwiftyMobileDevice
import Testing
import XKit
import usbmuxd

private let udid = "00008110-0012345678901234"
private let systemBUID = "6A7C1D52-8E36-4C55-A1F4-0B5D7C2E9F10"

private let pairRecordData: Data = (try? makePairRecord()) ?? Data()

private func makePairRecord() throws -> Data {
    let plist: [String: Any] = [
        "DeviceCertificate": Data("-----BEGIN CERTIFICATE-----\ndevice\n-----END CERTIFICATE-----\n".utf8),
        "HostCertificate": Data("-----BEGIN CERTIFICATE-----\nhost\n-----END CERTIFICATE-----\n".utf8),
        "RootCertificate": Data("-----BEGIN CERTIFICATE-----\nroot\n-----END CERTIFICATE-----\n".utf8),
        "HostPrivateKey": Data("host key".utf8),
        "RootPrivateKey": Data("root key".utf8),
        "HostID": "0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0",
        "SystemBUID": systemBUID,
        "WiFiMACAddress": "aa:bb:cc:dd:ee:ff",
        "UDID": udid,
    ]
    return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
}

@Suite struct UsbmuxProtocolTests {
    @Test func packetRoundTrip() throws {
        let packet = try UsbmuxPacket.plist(["MessageType": "ReadBUID"], tag: 7)
        var buffer = packet.byteBuffer
        #expect(buffer.getInteger(at: 0, endianness: .little, as: UInt32.self) == UInt32(16 + packet.payload.count))

        // a partial packet needs more data and consumes nothing
        var partial = buffer.getSlice(at: 0, length: buffer.readableBytes - 1)!
        #expect(try UsbmuxPacket.read(from: &partial) == nil)
        #expect(partial.readableBytes == buffer.readableBytes - 1)

        let decoded = try #require(try UsbmuxPacket.read(from: &buffer))
        expectNoDifference(decoded, packet)
        #expect(buffer.readableBytes == 0)
        #expect(try decoded.plistPayload()["MessageType"] as? String == "ReadBUID")
    }

    @Test func rejectsBogusLength() {
        var buffer = ByteBuffer()
        buffer.writeMultipleIntegers(UInt32(3), UInt32(1), UInt32(8), UInt32(0), endianness: .little)
        #expect(throws: UsbmuxPacket.DecodingError.invalidLength(3)) {
            try UsbmuxPacket.read(from: &buffer)
        }
    }

    @Test func nativeIPv4Sockaddr() throws {
        let bytes = try #require(SockaddrLayout.native.encode(try SocketAddress(ipAddress: "192.168.1.42", port: 1)))
        #expect(bytes.count == 128)
        #if canImport(Darwin)
        #expect(Array(bytes[0..<2]) == [16, 2])
        #else
        #expect(Array(bytes[0..<2]) == [2, 0]) // AF_INET as a little-endian u16
        #endif
        #expect(Array(bytes[2..<4]) == [0xF2, 0x7E]) // 62078, big-endian
        #expect(Array(bytes[4..<8]) == [192, 168, 1, 42])
    }

    @Test func bsdIPv6Sockaddr() throws {
        let bytes = try #require(SockaddrLayout.bsd.encode(try SocketAddress(ipAddress: "fe80::1", port: 1)))
        #expect(Array(bytes[0..<2]) == [28, 0x1E])
        #expect(bytes[8] == 0xFE && bytes[9] == 0x80 && bytes[23] == 1)
    }

    @Test func wirelessPairRecord() throws {
        let record = try WirelessPairRecord.derive(from: pairRecordData, udid: udid, hostID: "HOST")
        #expect(record.hostID == "HOST")
        #expect(record.systemBUID != systemBUID)
        #expect(UUID(uuidString: record.systemBUID) != nil)

        let plist = try #require(
            try PropertyListSerialization.propertyList(from: record.fileData, format: nil) as? [String: Any]
        )
        #expect(plist["HostID"] as? String == "HOST")
        #expect(plist["SystemBUID"] as? String == record.systemBUID)
        #expect(plist["UDID"] as? String == udid)
        #expect(plist["HostPrivateKey"] as? Data == Data("host key".utf8))
        #expect(record.lockdownRecord.systemBUID == record.systemBUID)
    }
}

#if os(Linux)
/// Talks to ``NetworkMux`` through the real libusbmuxd/libimobiledevice, the way xtool does.
@Suite(.serialized, .timeLimit(.minutes(1)))
struct NetworkMuxIntegrationTests {
    private func withMux(
        advertisement: NetworkMux.Advertisement,
        deviceHost: String = "192.168.1.42",
        _ body: () async throws -> Void
    ) async throws {
        let device = try NetworkMuxDevice(
            id: 1,
            address: SocketAddress(ipAddress: deviceHost, port: Int(SockaddrLayout.lockdownPort)),
            pairRecord: pairRecordData,
            pairRecordURL: nil
        )
        let mux = NetworkMux(devices: [device], advertisement: advertisement)
        let server = try await mux.bind(to: SocketAddress(ipAddress: "127.0.0.1", port: 0))
        let port = try #require(server.channel.localAddress?.port)
        setenv("USBMUXD_SOCKET_ADDRESS", "127.0.0.1:\(port)", 1)
        let serving = Task { try await mux.serve(server) }
        defer {
            serving.cancel()
            server.channel.close(promise: nil)
        }
        try await body()
    }

    @Test func listsNetworkDevice() async throws {
        try await withMux(advertisement: .network) {
            let devices = try USBMux.allDevices()
            #expect(devices.map(\.udid) == [udid])
            #expect(devices.first?.connectionType == .network)

            #expect(try USBMux.buid() == systemBUID)
            #expect(try USBMux.pairRecord(forUDID: udid) == pairRecordData)
            #expect(throws: (any Error).self) { try USBMux.pairRecord(forUDID: "unknown") }

            // libimobiledevice accepts the NetworkAddress (it checks the address family)
            _ = try Device(udid: udid, lookupMode: .only(.network))
        }
    }

    @Test func proxiesConnectForUSBAdvertisement() async throws {
        // an echo server standing in for a lockdown service on the device
        let echo = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .bind(host: "127.0.0.1", port: 0) { channel in
                channel.eventLoop.makeCompletedFuture {
                    try NIOAsyncChannel<ByteBuffer, ByteBuffer>(wrappingChannelSynchronously: channel)
                }
            }
        let echoPort = try #require(echo.channel.localAddress?.port)
        let echoing = Task {
            try await echo.executeThenClose { clients in
                for try await client in clients {
                    try await client.executeThenClose { inbound, outbound in
                        for try await chunk in inbound {
                            try await outbound.write(chunk)
                        }
                    }
                }
            }
        }
        defer {
            echoing.cancel()
            echo.channel.close(promise: nil)
        }

        try await withMux(advertisement: .usb, deviceHost: "127.0.0.1") {
            let device = try #require(try USBMux.allDevices().first)
            #expect(device.connectionType == .usb)
            // (SwiftyMobileDevice's USBMux.connect treats the returned fd as an error code,
            // so use libusbmuxd directly.)
            let fd = usbmuxd_connect(device.handle.raw, UInt16(echoPort))
            try #require(fd > 0)
            defer { usbmuxd_disconnect(fd) }

            let message = Array("hello over usbmux".utf8)
            var sent: UInt32 = 0
            let messageChars = message.map { CChar(bitPattern: $0) }
            let sendResult = usbmuxd_send(fd, messageChars, UInt32(messageChars.count), &sent)
            #expect(sendResult == 0 && sent == UInt32(message.count))
            var received: [UInt8] = []
            while received.count < message.count {
                var chunk = [CChar](repeating: 0, count: 64)
                var count: UInt32 = 0
                let res = usbmuxd_recv_timeout(fd, &chunk, UInt32(chunk.count), &count, 5000)
                try #require(res == 0 && count > 0)
                received += chunk.prefix(Int(count)).map { UInt8(bitPattern: $0) }
            }
            #expect(received == message)
        }
    }
}
#endif
