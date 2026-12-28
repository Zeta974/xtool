import Foundation
import Testing
@testable import XToolPackages

@Suite struct PackageLoaderTests {
    @Test func readsManifestCommand() throws {
        let command = try #require(ManifestCommand([
            "-vfsoverlay", "/tmp/vfs.yaml", "-L", "/lib", "-lPackageDescription", "-Xlinker", "-rpath", "-Xlinker", "/lib",
            "-swift-version", "6", "-I", "/modules", "-package-description-version", "6.0.0", "/p/Package.swift",
            "-o", "/tmp/p-manifest",
        ]))
        #expect(command.output == "/tmp/p-manifest")
        #expect(command.options == [
            "-vfsoverlay", "/tmp/vfs.yaml", "-swift-version", "6", "-I", "/modules",
            "-package-description-version", "6.0.0", "/p/Package.swift",
        ])
        #expect(ManifestCommand(["-print-target-info"]) == nil)
    }

    @Test func namesDownloads() {
        #expect(PackageUsage.download(in: "downloading https://a.b/1.0/A.xcframework.zip to /c/A.zip") == "A.xcframework.zip")
        #expect(PackageUsage.download(in: "downloading binary artifact for https://a.b/A.zip to cache at /c") == nil)
    }

    @Test func namesWhatTakesLong() {
        let usage = PackageUsage { _ in }
        let first = usage.begin("compiling")
        _ = usage.begin("asking")
        #expect(usage.slowActivities(at: Date()).isEmpty)
        #expect(usage.slowActivities(at: Date(timeIntervalSinceNow: 60)).count == 2)
        first.end()
        #expect(usage.slowActivities(at: Date(timeIntervalSinceNow: 60.5)) == ["asking (60 s)"])
        usage.finish()
    }

    /// iOS moves the app's files when it updates the app.
    @Test func findsMovedRepositories() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("moved-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = folder.appendingPathComponent("repositories/a-1/commits/abc")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: files.appendingPathComponent("file"))
        let checkout = PackageCheckout(folder: try .init(validating: folder.appendingPathComponent("checkouts/a").path))
        try FileManager.default.createDirectory(at: checkout.folder.asURL, withIntermediateDirectories: true)
        try Data("/old/place/repositories/a-1".utf8).write(to: PackageCheckout.sourceFile(checkout.folder))
        try checkout.checkout(revision: .init(identifier: "abc"))
        #expect(try String(contentsOf: checkout.folder.appending("file").asURL, encoding: .utf8) == "new")
    }

    /// Made with Python's zipfile: a packed file that can be run, a link to it, and a stored one.
    @Test func unpacksZip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("unzip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let zip = folder.appendingPathComponent("a.zip")
        try #require(Data(base64Encoded: Self.zip)).write(to: zip)
        try Unzip.run(["-t", zip.path])
        let output = folder.appendingPathComponent("out")
        try Unzip.run([zip.path, "-d", output.path])
        let tool = output.appendingPathComponent("bin/tool")
        #expect(try String(contentsOf: tool, encoding: .utf8) == String(repeating: "hello ", count: 50))
        #expect(FileManager.default.isExecutableFile(atPath: tool.path))
        #expect(try FileManager.default.destinationOfSymbolicLink(
            atPath: output.appendingPathComponent("link").path
        ) == "bin/tool")
        #expect(try String(contentsOf: output.appendingPathComponent("plain"), encoding: .utf8) == "x")
        #expect(!FileManager.default.isExecutableFile(atPath: output.appendingPathComponent("plain").path))
    }

    @Test func refusesFilesOutsideTheFolder() throws {
        let zip = FileManager.default.temporaryDirectory.appendingPathComponent("bad-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: zip) }
        try #require(Data(base64Encoded: Self.badZip)).write(to: zip)
        #expect(throws: Unzip.ReadError.self) { try Unzip.unpack(zip, to: zip.appendingPathExtension("out")) }
    }

    private static let zip = """
    UEsDBBQAAAAAAAAAIQAAAAAAAAAAAAAAAAAEAAAAYmluL1BLAwQUAAAACAAAACEAwUhCWQwAAAAsAQAACAAAAGJpbi90b29sy0jN\
    yclXyBgliSABUEsDBBQAAAAAAAAAIQCrRhqZCAAAAAgAAAAEAAAAbGlua2Jpbi90b29sUEsDBBQAAAAAAAAAIQCDFtyMAQAAAAEA\
    AAAFAAAAcGxhaW54UEsBAhQDFAAAAAAAAAAhAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAO1BAAAAAGJpbi9QSwECFAMUAAAACAAA\
    ACEAwUhCWQwAAAAsAQAACAAAAAAAAAAAAAAA7YEiAAAAYmluL3Rvb2xQSwECFAMUAAAAAAAAACEAq0YamQgAAAAIAAAABAAAAAAA\
    AAAAAAAA/6FUAAAAbGlua1BLAQIUAxQAAAAAAAAAIQCDFtyMAQAAAAEAAAAFAAAAAAAAAAAAAACkgX4AAABwbGFpblBLBQYAAAAA\
    BAAEAM0AAACiAAAAAAA=
    """
    private static let badZip = """
    UEsDBBQAAAAAAAAAIQCDFtyMAQAAAAEAAAAEAAAALi4veHhQSwECFAMUAAAAAAAAACEAgxbcjAEAAAABAAAABAAAAAAAAAAAAAAA\
    pIEAAAAALi4veFBLBQYAAAAAAQABADIAAAAjAAAAAAA=
    """
}
