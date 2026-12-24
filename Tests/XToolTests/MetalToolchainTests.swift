import Foundation
import Testing
@testable import XcodeSDK

@Suite struct MetalToolchainCatalogTests {
    @Test func findsTheNewestToolchainOfAnXcode() throws {
        func mapping(_ type: String, _ asset: String, _ xcode: String) -> [String: String] {
            ["affinity": "available", "assetType": type, "assetBuildUpdate": asset, "xcodeBuildUpdate": xcode]
        }
        let index = try PropertyListSerialization.data(fromPropertyList: [
            "xcodeToOtherDownloadablesMappings": [
                mapping("metalToolchain", "17C519", "17C529"),
                mapping("xcodeDeviceSupport", "17C7003i", "17C529"),
                mapping("metalToolchain", "17C7003j", "17C529"),
                mapping("metalToolchain", "17E188", "17E202"),
                ["assetType": "developerDocumentation", "assetBuildUpdate": "10M13250", "xcodeVersion": "26.3"],
            ],
            "version": "2",
        ], format: .xml, options: 0)
        #expect(try MetalToolchainCatalog.builds(forXcode: "17C529", index: index) == ["17C7003j", "17C519"])
        #expect(try MetalToolchainCatalog.builds(forXcode: "1A1", index: index).isEmpty)
    }

    @Test func readsApplesAnswer() throws {
        let payload = Data("""
        {"Assets": [{"Build": "17C7003j", "__BaseURL": "https://updates.cdn-apple.com/a/",
        "__RelativePath": "b/c.aar", "_DownloadSize": 704643072, "_Measurement-SHA256": "AQI=",
        "ArchiveDecryptionKey": "+/8="}], "note": "~~~???>>>"}
        """.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let answer = Data("e30.\(payload).c2ln".utf8)
        #expect(try MetalToolchainCatalog.asset(build: "17C7003j", answer: answer) == .init(
            build: "17C7003j", url: #require(URL(string: "https://updates.cdn-apple.com/a/b/c.aar")),
            downloadSize: 704_643_072, checksum: Data([1, 2]), key: Data([0xFB, 0xFF])
        ))
        #expect(try MetalToolchainCatalog.asset(build: "17C519", answer: answer) == nil)
        #expect(throws: XcodeArchive.InvalidError.self) {
            try MetalToolchainCatalog.asset(build: "17C519", answer: Data("<html>".utf8))
        }
    }
}

@Suite struct MetalToolchainArchiveTests {
    private func little(_ value: Int, _ size: Int) -> Data { Data((0..<size).map { UInt8(value >> ($0 * 8) & 0xFF) }) }
    private func big(_ value: Int) -> Data { Data(little(value, 8).reversed()) }

    private func entry(_ fields: Data, _ contents: Data...) -> Data {
        Data("AA01".utf8) + little(fields.count + 6, 2) + fields + contents.reduce(Data(), +)
    }

    private func file(_ path: String, _ contents: Data) -> Data {
        entry(
            Data("TYP1FPATP".utf8) + little(path.utf8.count, 2) + Data(path.utf8) + Data("DATB".utf8)
                + little(contents.count, 4) + Data("YECA".utf8) + little(3, 2),
            contents, Data([1, 2, 3])
        )
    }

    /// Blocks of 16 bytes. "Compressed" ones are backwards here, with a byte more.
    private func compress(_ data: Data) -> Data {
        var result = Data("pbzx".utf8) + big(16)
        for (index, start) in stride(from: 0, to: data.count, by: 16).enumerated() {
            let block = Data(data.dropFirst(start).prefix(16))
            let stored = index % 2 == 0 ? block : Data(block.reversed()) + [0]
            result += big(block.count) + big(stored.count) + stored
        }
        return result
    }

    private let decompressor = XcodeArchive.Decompressor(
        zlib: { _, _ in nil }, xz: { data, size in Data(data.prefix(size).reversed()) }
    )

    private func extract(_ archive: Data) throws -> Data {
        let image = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: image) }
        var rest = archive[...]
        let input = ArchiveInput { count in
            // Streams may give less than they are asked for.
            let data = rest.prefix(min(count, 7))
            rest = rest.dropFirst(data.count)
            return Data(data)
        }
        try MetalToolchainArchive.extractImage(from: input, to: image, decompressor: decompressor)
        return try Data(contentsOf: image)
    }

    private func archive(_ files: Data) -> Data {
        let list = Data("list".utf8), contents = compress(files)
        return entry(Data("TYP1MYOP1MDATA".utf8) + little(list.count, 2), list)
            + entry(Data("TYP1MYOP1ELBLP".utf8) + little(4, 2) + Data("mainDATB".utf8) + little(contents.count, 4), contents)
    }

    @Test func findsTheDiskImage() throws {
        let image = Data((0..<100).map { UInt8($0) })
        let files = file("AssetData/Restore/Restore.plist", Data(count: 40)) + file("AssetData/Restore/022-1.dmg", image)
        #expect(try extract(archive(files)) == image)
    }

    @Test func refusesOtherArchives() {
        #expect(throws: XcodeArchive.InvalidError.self) { try extract(archive(file("Info.plist", Data(count: 5)))) }
        #expect(throws: XcodeArchive.InvalidError.self) { try extract(Data("not an archive".utf8)) }
        let whole = archive(file("a.dmg", Data(count: 100)))
        #expect(throws: XcodeArchive.InvalidError.self) { try extract(whole.dropLast(60)) }
    }
}

/// A small sealed volume, like the ones in Apple's downloads: `bin/tool`, and the link `current` to `bin`
@Suite struct APFSVolumeTests {
    private static let blockSize = 4096

    private static func little<Number: FixedWidthInteger>(_ value: Number) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    private static func block(_ fields: [(offset: Int, data: Data)]) -> Data {
        var block = Data(count: blockSize)
        for field in fields { block.replaceSubrange(field.offset..<(field.offset + field.data.count), with: field.data) }
        return block
    }

    /// Flags: 1 for the root, 2 for a leaf, 4 for fixed sizes, 8 for hashes
    private static func node(_ flags: UInt16, _ entries: [(key: Data, value: Data)]) -> Data {
        var (table, keys, values) = (Data(), Data(), Data())
        for entry in entries {
            keys += entry.key
            values = entry.value + values
            let sizes = flags & 4 != 0 ? nil : (UInt16(entry.key.count), UInt16(entry.value.count))
            table += little(UInt16(keys.count - entry.key.count)) + (sizes.map { little($0.0) } ?? Data())
            table += little(UInt16(values.count)) + (sizes.map { little($0.1) } ?? Data())
        }
        let end = blockSize - (flags & 1 != 0 ? 40 : 0)
        return block([
            (32, little(flags)), (36, little(UInt32(entries.count))), (42, little(UInt16(table.count))),
            (56, table + keys), (end - values.count, values),
        ])
    }

    private static func map(_ places: [(object: UInt64, block: UInt64)]) -> Data {
        node(7, places.map { (little($0.object) + little(UInt64(1)), little(UInt64(0)) + little($0.block)) })
    }

    private static func key(_ object: UInt64, _ kind: UInt64) -> Data { little(object | kind << 60) }

    private static func item(_ name: String, in folder: UInt64, id: UInt64, kind: UInt16) -> (key: Data, value: Data) {
        let name = Data(name.utf8) + [0]
        return (
            key(folder, 9) + little(UInt32(name.count) | 0xABC00) + name,
            little(id) + little(UInt64(0)) + little(kind)
        )
    }

    private static let contents = Data((0..<5000).map { UInt8(truncatingIfNeeded: $0 / 3) })

    private static var volume: Data {
        let first = [
            item("bin", in: 2, id: 16, kind: 4), item("current", in: 2, id: 18, kind: 10),
            item("tool", in: 16, id: 17, kind: 8),
        ]
        var inode = Data(count: 92)
        inode.replaceSubrange(8..<16, with: little(UInt64(17)))
        // Two more fields: a name, and the size
        inode += little(UInt16(2)) + little(UInt16(0)) + [4, 0] + little(UInt16(5)) + [8, 0] + little(UInt16(40))
        inode += Data("tool\0\0\0\0".utf8) + little(UInt64(contents.count)) + Data(count: 32)
        let name = Data("com.apple.fs.symlink\0".utf8)
        let second = [
            (key(17, 3), inode),
            (key(18, 4) + little(UInt16(name.count)) + name, little(UInt16(2)) + little(UInt16(4)) + Data("bin\0".utf8)),
        ]
        func child(_ number: UInt64) -> Data { little(number) + Data(repeating: 0xEE, count: 32) }
        let blocks = [
            block([
                (32, Data("NXSB".utf8)), (36, little(UInt32(blockSize))), (160, little(UInt64(1))),
                (184, little(UInt64(1026))),
            ]),
            block([(48, little(UInt64(2)))]),
            map([(1026, 3)]),
            block([
                (32, Data("APSB".utf8)), (56, little(UInt64(0x28))), (128, little(UInt64(4))),
                (136, little(UInt64(1028))), (1032, little(UInt64(9))), (1040, little(UInt32(0x4000_0000))),
            ]),
            block([(48, little(UInt64(5)))]),
            map([(1028, 6), (1029, 7), (1030, 8)]),
            // The numbers of the nodes below count from this one's.
            node(9, [(first[0].key, child(1)), (key(17, 3), child(2))]),
            node(10, first),
            node(10, second),
            node(7, [
                (little(UInt64(17)) + little(UInt64(0)), little(UInt64(4096)) + little(UInt64(11))),
                (little(UInt64(17)) + little(UInt64(4096)), little(UInt64(4096)) + little(UInt64(10))),
            ]),
            contents.dropFirst(4096) + Data(count: 8192 - contents.count),
            contents.prefix(4096),
        ]
        return blocks.reduce(Data(), +)
    }

    /// The volume in a disk image, without compression
    private static func image() throws -> URL {
        func big<Number: FixedWidthInteger>(_ value: Number) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
        let volume = volume
        let size = UInt64(volume.count)
        var table = Data(count: 204)
        table.replaceSubrange(0..<4, with: Data("mish".utf8))
        table.replaceSubrange(200..<204, with: big(UInt32(1)))
        table += big(UInt32(1)) + big(UInt32(0)) + big(UInt64(0)) + big(size / 512) + big(UInt64(0)) + big(size)
        let list = try PropertyListSerialization.data(
            fromPropertyList: ["resource-fork": ["blkx": [["Name": "disk image (Apple_APFS : 3)", "Data": table]]]],
            format: .xml, options: 0
        )
        var trailer = Data(count: 512)
        trailer.replaceSubrange(0..<4, with: Data("koly".utf8))
        trailer.replaceSubrange(216..<224, with: big(size))
        trailer.replaceSubrange(224..<232, with: big(UInt64(list.count)))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).dmg")
        try (volume + list + trailer).write(to: url)
        return url
    }

    @Test func readsSealedVolumes() throws {
        let url = try Self.image()
        defer { try? FileManager.default.removeItem(at: url) }
        let none = XcodeArchive.Decompressor(zlib: { _, _ in nil }, xz: { _, _ in nil })
        let volume = try APFSVolume(image: DiskImage(url: url, decompressor: none))

        #expect(try volume.items(in: APFSVolume.rootFolder).map(\.name) == ["bin", "current"])
        let link = try #require(try volume.item("current", in: APFSVolume.rootFolder))
        #expect(try volume.target(of: link) == "bin")
        let folder = try #require(try volume.item("bin", in: APFSVolume.rootFolder))
        let file = try volume.open(#require(try volume.item("tool", in: folder)))
        #expect(file.size == UInt64(Self.contents.count))
        #expect(try file.read(at: 0, count: Self.contents.count) == Self.contents)
        #expect(try file.read(at: 4000, count: 200) == Self.contents[4000..<4200])
    }
}

@Suite struct DeviceProgramTests {
    private func number(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    private func number(_ value: UInt64) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    private func text(_ value: String, _ size: Int) -> Data { Data(value.utf8) + Data(count: size - value.utf8.count) }

    private func segment(_ name: String, size: UInt64, fileOffset: UInt64, fileSize: UInt64) -> Data {
        number(UInt32(0x19)) + number(UInt32(72)) + text(name, 16) + number(UInt64(0)) + number(size)
            + number(fileOffset) + number(fileSize) + Data(count: 16)
    }

    private func library(_ path: String) -> Data {
        let size = (24 + path.utf8.count + 8) / 8 * 8
        return number(UInt32(0xC)) + number(UInt32(size)) + number(UInt32(24)) + Data(count: 12) + text(path, size - 24)
    }

    private func program(_ libraries: [String]) -> Data {
        let commands = [
            segment("__PAGEZERO", size: 1 << 32, fileOffset: 0, fileSize: 0),
            segment("__LINKEDIT", size: 0x4000, fileOffset: 0x1000, fileSize: 0x100),
            number(UInt32(0x32)) + number(UInt32(24)) + number(UInt32(1)) + number(UInt32(14 << 16)) + Data(count: 8),
        ] + libraries.map(library) + [
            number(UInt32(0x1D)) + number(UInt32(16)) + number(UInt32(0x10C0)) + number(UInt32(0x40)),
        ]
        let all = commands.reduce(Data(), +)
        let header = number(UInt32(0xFEED_FACF)) + number(UInt32(0x0100_000C)) + number(UInt32(0)) + number(UInt32(2))
            + number(UInt32(commands.count)) + number(UInt32(all.count)) + number(UInt32(0x20_0085)) + Data(count: 4)
        return header + all + Data(count: 0x1100 - header.count - all.count)
    }

    private func convert(_ program: Data) throws -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try program.write(to: file)
        try DeviceProgram.convert(file, for: .iPhone)
        return try Data(contentsOf: file)
    }

    @Test func becomesALibraryForIPhones() throws {
        let original = program([
            "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation", "/usr/lib/libSystem.B.dylib",
        ])
        let result = try convert(original)
        #expect(result.count == 0x10C0) // without the signature
        #expect(result.little(at: 12, as: UInt32.self) == 8)
        #expect(result.little(at: 16, as: UInt32.self) == 5)
        #expect(result.little(at: 20, as: UInt32.self) == original.little(at: 20, as: UInt32.self) - 16)
        #expect(result.little(at: 24, as: UInt32.self) == 0x85)
        #expect(result.little(at: 32 + 24, as: UInt64.self) == 0xFFFF_C000)
        #expect(result.little(at: 32 + 32, as: UInt64.self) == 0x4000)
        #expect(result.little(at: 32 + 72 + 48, as: UInt64.self) == 0xC0)
        #expect(result.little(at: 32 + 144 + 8, as: UInt32.self) == 2)
        let names = String(decoding: result, as: UTF8.self).split(separator: "\0").filter { $0.contains("/") }
        #expect(names == [
            "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", "@rpath/XMetal.framework/XMetal",
        ])
    }

    @Test func refusesWhatItDoesNotKnow() {
        #expect(throws: XcodeArchive.InvalidError.self) { try convert(program(["/usr/lib/libc++.1.dylib"])) }
        #expect(throws: XcodeArchive.InvalidError.self) { try convert(Data(count: 64)) }
    }

    @Test func findsTheCodeForTheDevice() throws {
        func big(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
        let fat = [
            0xCAFE_BABE, 2, 0x0100_0007, 3, 0x4000, 0x1000, 14, 0x0100_000C, 0, 0x8000, 0x2000, 14,
        ].map(big).reduce(Data(), +)
        #expect(try DeviceProgram.slice(for: .iPhone, in: fat, size: 0xA000) == 0x8000..<0xA000)
        #expect(try DeviceProgram.slice(for: .intelMac, in: fat, size: 0xA000) == 0x4000..<0x5000)
        #expect(throws: XcodeArchive.InvalidError.self) { try DeviceProgram.slice(for: .iPhone, in: fat, size: 0x9000) }
        let thin = program([])
        #expect(try DeviceProgram.slice(for: .iPhone, in: thin, size: 0x1100) == 0..<0x1100)
    }
}
