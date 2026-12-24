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
