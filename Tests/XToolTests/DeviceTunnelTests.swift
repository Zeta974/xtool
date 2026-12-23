@testable import XWiFi
import Foundation
import NIOCore
import NIOPosix
import SwiftyMobileDevice
import Testing
import XKit
import XUtils

private let udid = "00008150-000A1B2C3D4E5F60"

private let services: [String: DeviceTunnelService] = [
    "com.apple.mobile.lockdown.remote.trusted": .init(port: 50001, xpc: false),
    "com.apple.mobile.heartbeat.shim.remote": .init(port: 50002, xpc: false),
    "com.apple.syslog_relay.shim.remote": .init(port: 50003, xpc: false),
    "com.apple.internal.dt.remote.debugproxy": .init(port: 50004, xpc: true),
]

@Suite struct TunnelLockdownTests {
    private func ask(_ request: [String: Any]) throws -> [String: Any] {
        var lockdown = TunnelLockdown(services: services)
        let actions = try lockdown.receive(TunnelLockdown.frame(request))
        guard case .reply(let data)? = actions.first else { return [:] }
        let object = try PropertyListSerialization.propertyList(from: Data(data.dropFirst(4)), format: nil)
        return try #require(object as? [String: Any])
    }

    @Test func startsNoTLS() throws {
        let answer = try ask(["Request": "StartSession", "HostID": "x", "SystemBUID": "y"])
        #expect(answer["EnableSessionSSL"] as? Bool == false)
        #expect((answer["SessionID"] as? String)?.isEmpty == false)
    }

    @Test func findsServicesInTheTunnel() throws {
        let answer = try ask(["Request": "StartService", "Service": "com.apple.syslog_relay"])
        #expect(answer["Port"] as? Int == 50003)
        #expect(answer["EnableServiceSSL"] as? Bool == false)

        let missing = try ask(["Request": "StartService", "Service": "com.apple.nothing"])
        #expect(missing["Error"] as? String == "InvalidService")
        // speaks another protocol than lockdown's clients expect
        let xpc = try ask(["Request": "StartService", "Service": "com.apple.internal.dt.remote.debugproxy"])
        #expect(xpc["Error"] as? String == "InvalidService")
    }

    @Test func passesOtherRequestsOnHoweverTheyArrive() throws {
        let frame = try TunnelLockdown.frame(["Request": "GetValue", "Key": "DeviceName"])
        let stop = try TunnelLockdown.frame(["Request": "StopSession"])
        var lockdown = TunnelLockdown(services: services)
        #expect(try lockdown.receive(frame.prefix(3)).isEmpty)
        #expect(try lockdown.receive(frame.dropFirst(3).prefix(20)).isEmpty)
        let actions = try lockdown.receive(frame.dropFirst(23) + stop)
        #expect(actions.count == 2)
        #expect(actions.first == .forward(frame))
        guard case .reply? = actions.last else { Issue.record("not answered here"); return }
    }

    @Test func rejectsBogusLength() {
        var lockdown = TunnelLockdown(services: services)
        #expect(throws: TunnelLockdown.Error.self) { try lockdown.receive([0xFF, 0xFF, 0xFF, 0xFF]) }
    }
}

@Suite struct RemotePairingsTests {
    private let file: [String: Any] = [
        "private_key": Data(repeating: 1, count: 32), "public_key": Data(repeating: 2, count: 32),
        "identifier": "8E1C6C0A-3C0B-4F55-9E1B-0C2D3E4F5A6B", "alt_irk": Data(repeating: 3, count: 16),
    ]

    private func data(_ plist: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    @Test func tellsRemotePairingFilesFromPairRecords() throws {
        #expect(try RemotePairings.parse(data(file)) != nil)
        #expect(try RemotePairings.parse(data(["HostID": "x", "HostPrivateKey": Data([1])])) == nil)
        #expect(RemotePairings.parse(Data("nonsense".utf8)) == nil)
    }

    @Test func refusesFilesWithoutAUsableUDID() throws {
        #expect(throws: WiFiDeviceServer.Error.self) { try RemotePairings.save(data(file)) }
        #expect(throws: WiFiDeviceServer.Error.self) { try RemotePairings.save(data(file), udid: "../../x") }
    }
}

@Suite struct DiscoveryRecordTests {
    @Test func plainAddresses() {
        #expect(LocalNetwork.plainAddress("::ffff:192.168.1.2") == "192.168.1.2")
        #expect(LocalNetwork.plainAddress("fe80::1%en0") == "fe80::1")
        #expect(LocalNetwork.plainAddress("fd00::A") == "fd00::a")
    }
}

#if os(Linux)
/// The device's end: a lockdown and a syslog service on this machine, reached the way
/// `RemoteDeviceTunnel` does, through sockets.
private final class FakeTunnel: DeviceTunnel {
    func services() async throws -> [String: DeviceTunnelService] { XToolTests.services }

    func connect(to port: Int, checkIn: Bool) async throws -> CInt {
        #expect(checkIn == (port != 50004))
        var sockets: [CInt] = [0, 0]
        try #require(socketpair(AF_UNIX, CInt(SOCK_STREAM.rawValue), 0, &sockets) == 0)
        let device = sockets[1]
        Thread { Self.serve(device, port: port) }.start()
        return sockets[0]
    }

    private static func serve(_ socket: CInt, port: Int) {
        let handle = FileHandle(fileDescriptor: socket, closeOnDealloc: true)
        guard port == 50001 else {
            try? handle.write(contentsOf: Data("Dec 22 16:30:00 iPhone hello\n\0".utf8))
            _ = try? handle.readToEnd()
            return
        }
        while let header = try? handle.read(upToCount: 4), header.count == 4 {
            let length = header.reduce(0) { $0 << 8 | Int($1) }
            guard let body = try? handle.read(upToCount: length),
                  let object = try? PropertyListSerialization.propertyList(from: body, format: nil),
                  let request = object as? [String: Any], let name = request["Request"] as? String
            else { return }
            var answer: [String: Any] = ["Request": name]
            switch (name, request["Key"] as? String) {
            case ("QueryType", _): answer["Type"] = "com.apple.mobile.lockdown"
            case ("GetValue", "ProductVersion"): answer["Value"] = "27.1"
            case ("GetValue", "DeviceName"): answer["Value"] = "Goat's iPhone"
            case ("GetValue", _): answer["Error"] = "MissingValue"
            default: Issue.record("\(name) reached the device")
            }
            if let key = request["Key"] { answer["Key"] = key }
            try? handle.write(contentsOf: TunnelLockdown.frame(answer))
        }
    }
}

extension NetworkMuxIntegrationTests {
    /// Real libimobiledevice, so this is what installing and reading logs go through.
    @Test func reachesDevicesInATunnel() async throws {
        let mux = NetworkMux(devices: [try NetworkMuxDevice(id: 1, udid: udid, tunnel: FakeTunnel())])
        let server = try await mux.bind(to: SocketAddress(ipAddress: "127.0.0.1", port: 0))
        let port = try #require(server.channel.localAddress?.port)
        setenv("USBMUXD_SOCKET_ADDRESS", "127.0.0.1:\(port)", 1)
        let serving = Task { try await mux.serve(server) }
        defer {
            serving.cancel()
            server.channel.close(promise: nil)
        }

        let device = try Device(udid: udid, lookupMode: .both(preferring: .network))
        let lockdown = try LockdownClient(device: device, label: "xtool", performHandshake: true)
        #expect(try lockdown.deviceName() == "Goat's iPhone")

        let connection = try await Connection.connection(
            forUDID: udid, preferences: .init(lookupMode: .both(preferring: .network))
        ) { _ in }
        for try await lines in try await SyslogRelay(connection: connection).lines() {
            #expect(lines.contains("hello"))
            break
        }
    }
}
#endif
