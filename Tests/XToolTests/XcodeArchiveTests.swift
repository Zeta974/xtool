import Foundation
import Testing
@testable import XcodeSDK

/// Makes a small `.xip` like Apple's. "Compressed" blocks are just reversed.
private struct TestArchive {
    static let decompressor = XcodeArchive.Decompressor(
        zlib: { data, size in data.count == size ? data : nil },
        xz: { data, size in
            let result = Data(data.dropLast().reversed())
            return result.count == size ? result : nil
        }
    )

    private var cpio = Data()
    private var nextFile = 1

    mutating func add(_ path: String, mode: Int, contents: Data = Data(), file: Int? = nil, names: Int = 1) {
        func octal(_ value: Int, _ width: Int) -> String {
            let digits = String(value, radix: 8)
            return String(repeating: "0", count: width - digits.count) + digits
        }
        let number = file ?? nextFile
        nextFile += 1
        cpio += Data("""
        070707\(octal(1, 6))\(octal(number, 6))\(octal(mode, 6))\(octal(0, 12))\(octal(names, 6))\(octal(0, 6))\
        \(octal(0, 11))\(octal(path.utf8.count + 1, 6))\(octal(contents.count, 11))\(path)\0
        """.utf8) + contents
    }

    mutating func folder(_ path: String) { add(path, mode: 0o040755) }
    mutating func file(_ path: String, _ contents: String, mode: Int = 0o100644) {
        add(path, mode: mode, contents: Data(contents.utf8))
    }
    mutating func link(_ path: String, to target: String) { add(path, mode: 0o120755, contents: Data(target.utf8)) }

    /// With small blocks, every header and file is cut into pieces.
    func write(to url: URL, blockSize: Int = 50) throws {
        var archive = self
        archive.add("TRAILER!!!", mode: 0)
        func bytes(_ value: Int, _ count: Int) -> Data {
            Data((0..<count).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
        }

        var content = Data("pbzx".utf8) + bytes(blockSize, 8)
        var rest = archive.cpio[...]
        var isLast = false
        while !isLast {
            let block = rest.prefix(blockSize)
            rest = rest.dropFirst(block.count)
            isLast = block.count < blockSize
            let isCompressed = rest.count % 2 == 0 && !isLast
            // A marker makes sure that stored blocks aren't taken for compressed ones.
            let stored = isCompressed ? Data(block.reversed()) + [0] : Data(block)
            content += bytes(block.count, 8) + bytes(stored.count, 8) + stored
        }

        let contents = Data("""
        <xar><toc><file id="1"><data><length>3</length><offset>0</offset></data><name>Metadata</name></file>\
        <file id="2"><data><length>\(content.count)</length><offset>3</offset></data><name>Content</name></file></toc></xar>
        """.utf8)
        var file = Data("xar!".utf8) + bytes(28, 2) + bytes(1, 2)
        file += bytes(contents.count, 8) + bytes(contents.count, 8) + bytes(0, 4)
        try (file + contents + Data("abc".utf8) + content).write(to: url)
    }
}

@Suite struct XcodeArchiveTests {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var xip: URL { directory.appendingPathComponent("Xcode.xip") }
    private var output: URL { directory.appendingPathComponent("output") }

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func extract(_ wanted: @escaping (Substring) -> Bool) throws {
        try XcodeArchive(url: xip, decompressor: TestArchive.decompressor).extract(to: output, wanted: wanted)
    }

    private func read(_ path: String) throws -> String {
        try String(contentsOf: output.appendingPathComponent(path), encoding: .utf8)
    }

    @Test func extractsOnlyWantedFiles() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let long = String(repeating: "A long file. ", count: 100)
        var archive = TestArchive()
        archive.folder(".")
        archive.folder("./Xcode.app")
        archive.folder("./Xcode.app/a")
        archive.file("./Xcode.app/a/long", long)
        archive.file("./Xcode.app/a/tool", "", mode: 0o100755)
        archive.link("./Xcode.app/a/link", to: "../a/long")
        archive.folder("./Xcode.app/b")
        archive.file("./Xcode.app/b/other", long)
        // The first name has the contents, and only the second one is wanted.
        archive.add("./Xcode.app/b/shared", mode: 0o100644, contents: Data("shared".utf8), file: 99, names: 3)
        archive.add("./Xcode.app/a/shared", mode: 0o100644, contents: Data("shared".utf8), file: 99, names: 3)
        archive.add("./Xcode.app/a/shared2", mode: 0o100644, file: 99, names: 3)
        try archive.write(to: xip)

        try extract { $0 == "a" || $0.hasPrefix("a/") }
        #expect(try read("a/long") == long)
        #expect(try read("a/shared") == "shared")
        #expect(try read("a/shared2") == "shared")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: output.path + "/a/link") == "../a/long")
        #expect(FileManager.default.isExecutableFile(atPath: output.path + "/a/tool"))
        #expect(!FileManager.default.isExecutableFile(atPath: output.path + "/a/long"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: output.path) == ["a"])
    }

    @Test func refusesToWriteThroughLinks() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        var archive = TestArchive()
        archive.link("./Xcode.app/out", to: "..")
        archive.file("./Xcode.app/out/file", "outside")
        try archive.write(to: xip)
        #expect(throws: XcodeArchive.InvalidError.self) { try extract { _ in true } }
        #expect(!FileManager.default.fileExists(atPath: directory.path + "/file"))
    }

    @Test func noticesIncompleteDownloads() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        var archive = TestArchive()
        archive.folder("./Xcode.app/a")
        try archive.write(to: xip)
        try Data(contentsOf: xip).dropLast(1).write(to: xip)
        #expect(throws: XcodeArchive.InvalidError.self) { try extract { _ in true } }
    }

    @Test func makesDeviceSDK() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let developer = "./Xcode.app/Contents/Developer"
        let swift = "\(developer)/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift"
        let frameworks = "\(developer)/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk/System/Library/Frameworks"
        func plist(_ values: [String: Any]) throws -> String {
            let data = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
            return String(decoding: data, as: UTF8.self)
        }
        var archive = TestArchive()
        var folders: Set<String> = []
        for path in [
            "\(swift)/clang/include", "\(swift)/iphoneos/prebuilt-modules", frameworks,
            "\(developer)/Platforms/MacOSX.platform",
        ] {
            let parts = path.split(separator: "/")
            for count in 1...parts.count {
                let folder = parts.prefix(count).joined(separator: "/")
                if folders.insert(folder).inserted { archive.folder(folder) }
            }
        }
        archive.file("./Xcode.app/Contents/Info.plist", try plist(["DTXcode": "2630", "CFBundleName": "Xcode"]))
        archive.file("\(developer)/Platforms/iPhoneOS.platform/Info.plist", try plist(["Name": "iphoneos"]))
        archive.file("\(developer)/Platforms/MacOSX.platform/Info.plist", try plist(["Name": "macosx"]))
        archive.file("\(swift)/clang/include/stdarg.h", "Apple")
        archive.file("\(swift)/iphoneos/prebuilt-modules/Swift.swiftmodule", "")
        archive.file("\(swift)/iphoneos/libswiftCompatibility56.a", "library")
        try archive.write(to: xip)

        let headers = directory.appendingPathComponent("headers")
        try FileManager.default.createDirectory(at: headers, withIntermediateDirectories: true)
        try Data("ours".utf8).write(to: headers.appendingPathComponent("stdarg.h"))

        for _ in 1...2 { // the second one replaces the first
            try DeviceSDK.install(
                xip: xip, bundle: output, headers: headers, version: "test",
                decompressor: TestArchive.decompressor, progress: { _ in }
            )
        }
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: output.path)) == [
            "Developer", "darwin-sdk-version.txt", "xcode-info.plist",
        ])
        let library = "Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift"
        #expect(try read("\(library)/clang/include/stdarg.h") == "ours")
        #expect(try read("\(library)/iphoneos/libswiftCompatibility56.a") == "library")
        #expect(try FileManager.default.contentsOfDirectory(atPath: "\(output.path)/\(library)/iphoneos").count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: "\(output.path)/Developer/Platforms") == ["iPhoneOS.platform"])
        #expect(try read("Developer/Platforms/iPhoneOS.platform/Info.plist").contains("ALTERNATE_LINKER"))
        #expect(try read("xcode-info.plist").contains("2630"))
        #expect(try !read("xcode-info.plist").contains("CFBundleName"))
    }
}
