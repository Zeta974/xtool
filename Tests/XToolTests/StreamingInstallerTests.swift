@testable import XKit
import Foundation
import Testing

struct StreamingInstallerTests {
    @Test func crc32MatchesZlib() {
        #expect(CRC32.checksum(Data("123456789".utf8)) == 0xCBF4_3926)
        // chaining like zlib's crc32(data, crc)
        let split = CRC32.update(CRC32.checksum(Data("12345".utf8)), with: Data("6789".utf8))
        #expect(split == 0xCBF4_3926)
    }

    @Test func streamsAppLayout() throws {
        let app = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("Hello.app")
        try FileManager.default.createDirectory(
            at: app.appendingPathComponent("Base.lproj"), withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        try Data("plist".utf8).write(to: app.appendingPathComponent("Info.plist"))
        try Data("binary".utf8).write(to: app.appendingPathComponent("Hello"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: app.appendingPathComponent("Hello").path)

        let entries = try StreamingInstaller.withMetadata(StreamingInstaller.entries(forApp: app))
        #expect(entries.map(\.name) == [
            "META-INF/",
            "META-INF/com.apple.ZipMetadata.plist",
            "Payload/",
            "Payload/Hello.app/",
            "Payload/Hello.app/Base.lproj/",
            "Payload/Hello.app/Hello",
            "Payload/Hello.app/Info.plist",
        ])

        // Info.plist has the standard mode: a plain 30-byte local header, no extra field
        let info = try #require(entries.first { $0.name.hasSuffix("Info.plist") })
        let header = info.header
        #expect(header.count == 30 + info.name.utf8.count)
        #expect(Array(header.prefix(4)) == [0x50, 0x4B, 0x03, 0x04])
        #expect(info.crc == CRC32.checksum(Data("plist".utf8)))
        #expect(info.size == 5)

        // the executable carries its mode in the "SZ" extra field
        let binary = try #require(entries.first { $0.name.hasSuffix("/Hello") })
        #expect(Array(binary.header.suffix(6)) == [0x53, 0x5A, 0x02, 0x00, 0xED, 0x81]) // 0o100755
    }
}
