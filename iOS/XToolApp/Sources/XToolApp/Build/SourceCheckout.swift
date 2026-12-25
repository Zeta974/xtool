import Dependencies
import Foundation
#if canImport(XKit)
import XKit

/// A project's files on this iPhone, as they are on GitHub.
struct SourceCheckout: Sendable {
    /// The same for every build, so that SwiftBuild can go on from the last one.
    let folder: URL
    private let base: URL
    private static let all = URL.applicationSupportDirectory.appendingPathComponent("Projects", isDirectory: true)

    init(project: Project) {
        base = Self.all.appendingPathComponent(project.fullName, isDirectory: true)
        folder = base.appendingPathComponent("source", isDirectory: true)
    }

    /// The commit that the files are from
    var commit: String? { try? String(contentsOf: commitFile, encoding: .utf8) }
    private var commitFile: URL { base.appendingPathComponent("commit") }

    /// Gets a branch's newest commit. Returns false if it was here already.
    @concurrent
    func update(to branch: String, of repo: String) async throws -> Bool {
        @Dependency(\.gitHub) var gitHub
        @Dependency(\.zipCompressor) var zip
        let files = FileManager.default
        let commit = try await gitHub.newestCommit(repo, branch: branch)
        if self.commit == commit { return false }

        let download = base.appendingPathComponent("download", isDirectory: true)
        try? files.removeItem(at: download)
        try files.createDirectory(at: download, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: download) }
        // GitHub has all of it, so it isn't part of the iPhone's backups.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var all = Self.all
        try all.setResourceValues(values)
        let archive = download.appendingPathComponent("source.zip")
        try await gitHub.downloadSource(repo, commit: commit, to: archive)
        let unpacked = download.appendingPathComponent("unpacked", isDirectory: true)
        try await zip.decompress(file: archive, in: unpacked) { _ in }
        // GitHub puts everything in one folder, named after the repo and the commit.
        guard let name = try files.contentsOfDirectory(atPath: unpacked.path).first else {
            throw CocoaError(.fileReadCorruptFile)
        }

        try? files.removeItem(at: commitFile)
        try FolderSync.make(folder, like: unpacked.appendingPathComponent(name, isDirectory: true))
        try Data(commit.utf8).write(to: commitFile, options: .atomic)
        return true
    }
}
#endif

/// Makes one folder like another by moving only what differs. Files that stay the same keep their
/// dates, which is how SwiftBuild knows that it doesn't have to compile them again.
enum FolderSync {
    /// Files that a build adds. They stay, also the packages' versions: Xcode keeps those too.
    private static let builds: Set = ["xtool", ".build", "Package.resolved"]

    static func make(_ folder: URL, like new: URL) throws {
        let files = FileManager.default
        guard kind(of: folder) == .typeDirectory else {
            if kind(of: folder) != nil { try files.removeItem(at: folder) }
            try files.moveItem(at: new, to: folder)
            return
        }
        let newNames = Set(try files.contentsOfDirectory(atPath: new.path))
        for name in try files.contentsOfDirectory(atPath: folder.path)
        where !newNames.contains(name) && !builds.contains(name) {
            try files.removeItem(at: folder.appendingPathComponent(name))
        }
        for name in newNames {
            let (old, new) = (folder.appendingPathComponent(name), new.appendingPathComponent(name))
            if kind(of: new) == .typeDirectory {
                try make(old, like: new)
            } else if !isSame(old, new) {
                if kind(of: old) != nil { try files.removeItem(at: old) }
                try files.moveItem(at: new, to: old)
            }
        }
    }

    private static func kind(of file: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.type] as? FileAttributeType
    }

    private static func isSame(_ old: URL, _ new: URL) -> Bool {
        let files = FileManager.default
        guard let oldAttributes = try? files.attributesOfItem(atPath: old.path),
              let newAttributes = try? files.attributesOfItem(atPath: new.path),
              oldAttributes[.type] as? FileAttributeType == newAttributes[.type] as? FileAttributeType,
              oldAttributes[.posixPermissions] as? Int == newAttributes[.posixPermissions] as? Int
        else { return false }
        if newAttributes[.type] as? FileAttributeType == .typeSymbolicLink {
            return (try? files.destinationOfSymbolicLink(atPath: old.path))
                == (try? files.destinationOfSymbolicLink(atPath: new.path))
        }
        return files.contentsEqual(atPath: old.path, andPath: new.path)
    }
}
