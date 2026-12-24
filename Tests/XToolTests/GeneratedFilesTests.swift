import Foundation
import Testing
@testable import PackLib

struct GeneratedFilesTests {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("xtool-generated-\(UUID().uuidString)")

    private func generate(_ files: [String: String], links: [String: String] = [:]) throws {
        try GeneratedFiles.regenerate(["Package.swift", "Sources"], in: directory) {
            for (path, contents) in files {
                let url = directory.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(contents.utf8).write(to: url)
            }
            for (path, destination) in links {
                try FileManager.default.createSymbolicLink(
                    atPath: directory.appendingPathComponent(path).path, withDestinationPath: destination
                )
            }
        }
    }

    /// llbuild compares both to tell whether a file changed.
    private func identity(_ path: String) throws -> [String] {
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(path).path)
        let date = try #require(attributes[.modificationDate] as? Date)
        return ["\(attributes[.systemFileNumber] ?? "none")", "\(date.timeIntervalSince1970)"]
    }

    @Test func keepsUnchangedFiles() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = ["Package.swift": "package", "Sources/App/stub.c": "", "Sources/Kit/Kit.swift": "1"]
        let links = ["Sources/App/link.swift": "/a.swift", "Sources/App/moved.swift": "/b.swift"]
        try generate(files, links: links)
        // everything in it, and the folder itself
        let same = ["Package.swift", "Sources", "Sources/App", "Sources/App/stub.c", "Sources/App/link.swift"]
        let before = try same.map(identity)

        try generate(files, links: links)
        #expect(try same.map(identity) == before)

        // one file and one link change, one file goes away
        let kit = try identity("Sources/Kit/Kit.swift")
        try generate(
            ["Package.swift": "package", "Sources/App/stub.c": "", "Sources/Kit/Kit.swift": "2"],
            links: ["Sources/App/link.swift": "/a.swift", "Sources/App/moved.swift": "/c.swift"]
        )
        #expect(try identity("Sources/App/stub.c") == before[3])
        #expect(try identity("Sources/App/link.swift") == before[4])
        #expect(try identity("Sources/Kit/Kit.swift") != kit)
        let contents = try String(contentsOf: directory.appendingPathComponent("Sources/Kit/Kit.swift"), encoding: .utf8)
        #expect(contents == "2")
        let moved = directory.appendingPathComponent("Sources/App/moved.swift").path
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: moved) == "/c.swift")

        try generate(["Package.swift": "package"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["Package.swift"])
    }

    @Test func leavesOtherFilesAlone() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        // SwiftBuild's build folder is next to the generated package.
        let product = directory.appendingPathComponent("DerivedData/product")
        try FileManager.default.createDirectory(at: product.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: product)
        try generate(["Package.swift": "package"])
        #expect(FileManager.default.fileExists(atPath: product.path))
    }

    @Test func sharedModuleCacheFollowsTheCompilerAndExpires() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let old = try SharedModuleCache.directory(identities: ["sdk", "swift 1"], in: directory)
        #expect(try SharedModuleCache.directory(identities: ["sdk", "swift 1"], in: directory) == old)

        let new = try SharedModuleCache.directory(identities: ["sdk", "swift 2"], in: directory)
        #expect(new != old)
        #expect(FileManager.default.fileExists(atPath: old.path))

        let later = Date().addingTimeInterval(15 * 24 * 60 * 60)
        _ = try SharedModuleCache.directory(identities: ["sdk", "swift 2"], in: directory, now: later)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: new.path))
    }
}
