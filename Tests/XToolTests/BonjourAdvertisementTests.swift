@testable import XWiFi
import Foundation
import Testing

@Suite struct BonjourAdvertisementTests {
    private let service = "_remotepairing-pairable-host._tcp"
    private var records: [DNSRecord] {
        DNSRecord.service(
            name: "951143b6-681d-3da9", type: service, port: 40091,
            txt: ["name": "xtool on Android", "ver": "26"], address: "192.168.1.7"
        )
    }

    @Test func announcesEverythingNeededToConnect() throws {
        let message = try #require(DNSMessage(bytes: DNSRecord.message(records)))
        var found = DeviceDiscovery.Records(service: "\(service).local")
        found.add(message, from: try .init(ipAddress: "192.168.1.99", port: 5353), way: .multicast)
        #expect(found.endpoints == [.init(ipAddress: "192.168.1.7", port: 40091)])
        #expect(message.records.map(\.name) == [
            "\(service).local", "951143b6-681d-3da9.\(service).local", "951143b6-681d-3da9.\(service).local",
            "xtool-951143b6681d.local",
        ])
        let text = String(decoding: DNSRecord.message(records), as: UTF8.self)
        #expect(text.contains("\u{15}name=xtool on Android\u{06}ver=26"))
    }

    @Test func saysGoodbyeWithoutTimeToLive() {
        let usual = DNSRecord.message(records), goodbye = DNSRecord.message(records, timeToLive: 0)
        #expect(usual.count == goodbye.count)
        // One byte for each record: the last of its time to live.
        #expect(zip(usual, goodbye).filter { $0 != $1 }.map(\.0) == Array(repeating: UInt8(DNSRecord.timeToLive), count: 4))
    }

    @Test func recognizesQuestions() {
        func asks(_ name: String) -> Bool {
            DNSRecord.isQuestion(DNSMessage.query([(name, .ptr)]), about: "\(service).local")
        }
        #expect(asks("\(service).local"))
        #expect(asks("951143b6-681d-3da9._RemotePairing-pairable-host._tcp.local"))
        #expect(!asks("_remotepairing._tcp.local"))
        #expect(!asks("_airplay._tcp.local"))
        // An answer, e.g. our own
        #expect(!DNSRecord.isQuestion(DNSRecord.message(records), about: "\(service).local"))
        #expect(!DNSRecord.isQuestion([1, 2, 3], about: "\(service).local"))
    }
}

@Suite struct TunnelPairRecordTests {
    @Test func tellsTunnelsFromPairRecords() throws {
        func plist(_ record: [String: Any]) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: record, format: .xml, options: 0)
        }
        #expect(TunnelLockdown.isPairRecord(try plist(TunnelLockdown.pairRecord(udid: "00008150"))))
        #expect(!TunnelLockdown.isPairRecord(try plist(["HostID": "1C5D5E3A", "SystemBUID": "BUID"])))
        #expect(!TunnelLockdown.isPairRecord(Data("nonsense".utf8)))
    }
}
