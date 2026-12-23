@testable import XKit
import Foundation
import Testing

@Suite struct ZIPArchiveTests {
    private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("zip-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    /// Payload/App.app with an executable, a subfolder and a symbolic link.
    private func makePayload(in directory: URL) throws -> URL {
        let payload = directory.appendingPathComponent("Payload")
        let app = payload.appendingPathComponent("App.app")
        try FileManager.default.createDirectory(
            at: app.appendingPathComponent("Base.lproj"), withIntermediateDirectories: true
        )
        let executable = app.appendingPathComponent("App")
        try Data(repeating: 0x5A, count: 3 << 20).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        try Data("hello".utf8).write(to: app.appendingPathComponent("Base.lproj/é.strings"))
        try Data().write(to: app.appendingPathComponent("empty"))
        try FileManager.default.createSymbolicLink(
            atPath: app.appendingPathComponent("Current").path, withDestinationPath: "Base.lproj"
        )
        return payload
    }

    @Test func roundTrip() throws {
        try withTemporaryDirectory { directory in
            let archive = directory.appendingPathComponent("app.ipa")
            try ZIPArchive.pack(directory: makePayload(in: directory), to: archive)
            let output = directory.appendingPathComponent("out")
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try ZIPArchive.unpack(archive, into: output)
            try check(output)
        }
    }

    private func check(_ output: URL) throws {
        let app = output.appendingPathComponent("Payload/App.app")
        let executable = app.appendingPathComponent("App")
        #expect(try Data(contentsOf: executable) == Data(repeating: 0x5A, count: 3 << 20))
        #expect(FileManager.default.isExecutableFile(atPath: executable.path))
        #expect(try Data(contentsOf: app.appendingPathComponent("Base.lproj/é.strings")) == Data("hello".utf8))
        #expect(try Data(contentsOf: app.appendingPathComponent("empty")).isEmpty)
        #expect(try FileManager.default.destinationOfSymbolicLink(
            atPath: app.appendingPathComponent("Current").path
        ) == "Base.lproj")
    }

    #if os(Linux) || os(macOS)
    private func run(_ tool: String, _ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/unzip")))
    func unzipReadsOurArchives() throws {
        try withTemporaryDirectory { directory in
            try ZIPArchive.pack(
                directory: makePayload(in: directory), to: directory.appendingPathComponent("app.ipa")
            )
            try run("/usr/bin/unzip", ["-q", "app.ipa", "-d", "out"], in: directory)
            try check(directory.appendingPathComponent("out"))
        }
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/zip")))
    func readsZipsArchives() throws {
        try withTemporaryDirectory { directory in
            _ = try makePayload(in: directory)
            #if canImport(Compression)
            let level = "-9"
            #else
            let level = "-0" // unpacking compressed files needs Apple's Compression
            #endif
            try run("/usr/bin/zip", ["-qry", level, "app.ipa", "Payload"], in: directory)
            let output = directory.appendingPathComponent("out")
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try ZIPArchive.unpack(directory.appendingPathComponent("app.ipa"), into: output)
            try check(output)
        }
    }
    #endif

    @Test func refusesFilesOutsideTheFolder() throws {
        try withTemporaryDirectory { directory in
            let archive = directory.appendingPathComponent("app.ipa")
            try ZIPArchive.pack(directory: makePayload(in: directory), to: archive)
            // same length, so the offsets still hold
            var data = try Data(contentsOf: archive)
            while let range = data.range(of: Data("Payload/App.app/empty".utf8)) {
                data.replaceSubrange(range, with: Data("Payload/../../x/empty".utf8))
            }
            try data.write(to: archive)
            #expect(throws: ZIPArchive.Error.unsafePath("Payload/../../x/empty")) {
                try ZIPArchive.unpack(archive, into: directory.appendingPathComponent("out"))
            }
        }
    }

    @Test func refusesOtherFiles() throws {
        try withTemporaryDirectory { directory in
            let file = directory.appendingPathComponent("not.ipa")
            try Data(repeating: 1, count: 100).write(to: file)
            #expect(throws: ZIPArchive.Error.notAnArchive) {
                try ZIPArchive.unpack(file, into: directory)
            }
        }
    }
}

@Suite struct SyslogRelayTests {
    @Test func splitsLinesAcrossChunks() {
        var splitter = SyslogRelay.LineSplitter()
        #expect(splitter.append(Array("one\ntw".utf8)) == ["one"])
        #expect(splitter.append(Array("o\n\0thr".utf8)) == ["two"])
        #expect(splitter.append([]).isEmpty)
        #expect(splitter.append(Array("ee\0".utf8)) == ["three"])
    }
}
