@testable import XWiFi
import Dependencies
import Foundation
import Testing
import XUtils

/// A device can be paired both over USB and without a cable, and neither may cost the other.
@Suite struct PairingKindTests {
    private let udid = "00008150-000A1B2C3D4E5F60"
    private let server = WiFiDeviceServer()
    private let usb: [String: Any] = [
        "HostID": "host", "SystemBUID": "buid", "HostPrivateKey": Data([1]), "DeviceCertificate": Data([2]),
        "WiFiMACAddress": "aa:bb:cc:dd:ee:ff",
    ]
    private let wireless: [String: Any] = [
        "private_key": Data(repeating: 1, count: 32), "public_key": Data(repeating: 2, count: 32),
        "identifier": "8E1C6C0A-3C0B-4F55-9E1B-0C2D3E4F5A6B", "alt_irk": Data(repeating: 3, count: 16),
    ]

    private func data(_ plists: [String: Any]...) throws -> Data {
        let merged = plists.reduce(into: ["UDID": udid] as [String: Any]) { $0.merge($1) { $1 } }
        return try PropertyListSerialization.data(fromPropertyList: merged, format: .xml, options: 0)
    }

    private func plist(_ url: URL?) throws -> [String: Any] {
        let object = try PropertyListSerialization.propertyList(from: Data(contentsOf: #require(url)), format: nil)
        return try #require(object as? [String: Any])
    }

    private func withStorage(_ body: () throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try withDependencies { $0.persistentDirectory = root } operation: { try body() }
    }

    @Test func keepsBothInEitherOrder() throws {
        for files in try [[data(usb), data(wireless)], [data(wireless), data(usb)]] {
            try withStorage {
                for file in files { try server.importPairing(file) }
                #expect(server.pairedDevices().map(\.pairings) == [[.wireless, .usb]])
            }
        }
    }

    @Test func splitsAFileWithBoth() throws {
        try withStorage {
            #expect(try server.importPairing(data(usb, wireless)).pairings == [.wireless, .usb])
            let record = try plist(WiFiPairings.all().first?.url)
            #expect(record["HostID"] as? String == "host" && record["private_key"] == nil)
            let remote = try plist(RemotePairings.all().first?.url)
            #expect(remote["identifier"] != nil && remote["HostPrivateKey"] == nil)
            // What it gives to other apps can be read again.
            let shared = try #require(WiFiDeviceServer.pairingFile(udid: udid))
            #expect(try PairingKind.split(shared).count == 2)
        }
    }

    @Test func newFilesKeepWhatWasKnown() throws {
        try withStorage {
            try RemotePairings.save(data(wireless), name: "My iPhone", isThisDevice: true, address: "10.7.0.1")
            try server.importPairing(data(usb))
            try server.importPairing(data(wireless))
            let device = try #require(server.pairedDevices().first)
            #expect(device.isThisDevice && device.name == "My iPhone" && device.lastAddress == "10.7.0.1")
        }
    }

    @Test func handoverAddsWhatIsMissing() throws {
        try withStorage {
            try server.importOwnPairing(data(wireless), udid: udid)
            try server.importOwnPairing(data(usb), udid: udid)
            let device = try #require(server.pairedDevices().first)
            #expect(device.isThisDevice && device.pairings == [.wireless, .usb])
        }
    }

    @Test func forgetsOneOrBoth() throws {
        try withStorage {
            try server.importPairing(data(usb, wireless))
            try server.forget(udid: udid, [.usb])
            #expect(server.pairedDevices().map(\.pairings) == [[.wireless]])
            try server.importPairing(data(usb))
            try server.forget(udid: udid, [.wireless])
            #expect(server.pairedDevices().map(\.pairings) == [[.usb]])
            try server.forget(udid: udid)
            #expect(server.pairedDevices().isEmpty)
        }
    }
}
