@testable import XWiFi
import Foundation
import NIOCore
import SwiftyMobileDevice
import Testing
import XKit
import XUtils

private let udid = "00008140-000A1B2C3D4E5F60"

private func pairRecord(hostID: String = "PAIRED") throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: [
        "DeviceCertificate": Data("device".utf8), "HostCertificate": Data("host".utf8),
        "RootCertificate": Data("root".utf8), "HostPrivateKey": Data("key".utf8),
        "HostID": hostID, "SystemBUID": "BUID", "UDID": udid,
    ], format: .xml, options: 0)
}

@Suite struct NetworkInterfaceTests {
    private let mobileData = NetworkInterface(name: "pdp_ip0", address: "10.7.44.3")
    private let vpn = NetworkInterface(name: "utun4", address: "10.7.1.1")
    private let wifi = NetworkInterface(name: "en0", address: "192.168.1.20")
    private let hotspot = NetworkInterface(name: "bridge100", address: "172.20.10.1")

    @Test func reachesItselfOnWiFiOrHotspot() {
        #expect(OwnServices.current([mobileData, hotspot, wifi])?.address == "192.168.1.20")
        #expect(OwnServices.current([mobileData, hotspot])?.address == "172.20.10.1")
        #expect(OwnServices.current([mobileData, vpn]) == nil)
        #expect(OwnServices.current([
            .init(name: "en0", address: "fe80::1"), .init(name: "en2", address: "169.254.10.1"),
        ]) == nil)
    }

    @Test func mobileDataOnlyBlocksTheVPNWithoutWiFi() {
        #expect(NetworkInterface.mobileDataBlocks("10.7.0.1", [mobileData, vpn]))
        // The hotspot doesn't help the pairing service.
        #expect(NetworkInterface.mobileDataBlocks("10.7.0.1", [mobileData, vpn, hotspot]))
        #expect(!NetworkInterface.mobileDataBlocks("10.7.0.1", [mobileData, vpn, wifi]))
        // The VPN is off, or it's another one.
        #expect(!NetworkInterface.mobileDataBlocks("10.7.0.1", [mobileData]))
        #expect(!NetworkInterface.mobileDataBlocks("10.7.0.1", [.init(name: "utun4", address: "100.64.0.2")]))
    }
}

#if os(Linux)
/// A lockdown that knows one host, at the other end of a socket pair.
private enum FakeLockdown {
    static func connect(answers: Bool = true) throws -> CInt {
        var sockets: [CInt] = [0, 0]
        try #require(socketpair(AF_UNIX, CInt(SOCK_STREAM.rawValue), 0, &sockets) == 0)
        let device = sockets[1]
        Thread { serve(device, answers: answers) }.start()
        return sockets[0]
    }

    private static func serve(_ socket: CInt, answers: Bool) {
        let handle = FileHandle(fileDescriptor: socket, closeOnDealloc: true)
        while let header = try? handle.read(upToCount: 4), header.count == 4 {
            let length = header.reduce(0) { $0 << 8 | Int($1) }
            guard let body = try? handle.read(upToCount: length),
                  let object = try? PropertyListSerialization.propertyList(from: body, format: nil),
                  let request = object as? [String: Any], let name = request["Request"] as? String
            else { return }
            guard answers else { continue }
            var answer: [String: Any] = ["Request": name]
            switch (name, request["Key"] as? String) {
            case ("QueryType", _): answer["Type"] = "com.apple.mobile.lockdown"
            case ("GetValue", "ProductVersion"): answer["Value"] = "27.3"
            case ("GetValue", "DeviceName"): answer["Value"] = "Goat's iPhone"
            case ("GetValue", _): answer["Error"] = "MissingValue"
            case ("StartSession", _) where request["HostID"] as? String == "PAIRED":
                answer["SessionID"] = "1"
                answer["EnableSessionSSL"] = false
            case ("StopSession", _): break
            default: answer["Error"] = "InvalidHostID"
            }
            if let key = request["Key"] { answer["Key"] = key }
            try? handle.write(contentsOf: TunnelLockdown.frame(answer))
        }
    }
}

@Suite struct OwnServicesTests {
    /// Other tests can keep every thread busy for seconds.
    private let patience = Duration.seconds(120)

    @Test func acceptsThePairingFileOfThisDevice() async throws {
        try await OwnServices.check(pairRecord: pairRecord(), timeout: patience) { try FakeLockdown.connect() }
    }

    @Test func refusesAnotherDevicesPairingFile() async throws {
        await #expect(throws: OwnServices.Error.otherDevice) {
            try await OwnServices.check(pairRecord: pairRecord(hostID: "OTHER"), timeout: patience) {
                try FakeLockdown.connect()
            }
        }
    }

    @Test func givesUpWhenLockdownIsSilent() async throws {
        await #expect(throws: OwnServices.Error.noAnswer) {
            try await OwnServices.check(pairRecord: pairRecord(), timeout: .milliseconds(200)) {
                try FakeLockdown.connect(answers: false)
            }
        }
    }
}

extension NetworkMuxIntegrationTests {
    /// Real libimobiledevice, with the pairing file and connections only this process can make.
    @Test func reachesThisDeviceWithoutAVPN() async throws {
        let mux = NetworkMux(devices: [try NetworkMuxDevice(
            id: 1,
            route: .sockets { port in
                #expect(port == 62078)
                return try FakeLockdown.connect()
            },
            pairRecord: pairRecord(), pairRecordURL: nil
        )])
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
    }
}
#endif
