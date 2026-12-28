import Basics
import Dispatch
import Foundation
import SourceControl
import class TSCBasic.RerootedFileSystemView

/// Gives SwiftPM the packages' source code without the `git` program.
///
/// A "repository" is a folder with the list of branches and tags, and the commits that were needed.
struct PackageRepositories: RepositoryProvider {
    var log: @Sendable (String) -> Void

    func fetch(
        repository: RepositorySpecifier, to path: AbsolutePath, progressHandler: FetchProgress.Handler?
    ) async throws {
        log("Fetching \(repository.location)")
        try PackageRepository(repository, at: path).fetch()
    }

    func open(repository: RepositorySpecifier, at path: AbsolutePath) async throws -> Repository {
        try PackageRepository(repository, at: path)
    }

    func createWorkingCopy(
        repository: RepositorySpecifier, sourcePath: AbsolutePath, at destinationPath: AbsolutePath, editable: Bool
    ) async throws -> WorkingCheckout {
        try localFileSystem.createDirectory(destinationPath, recursive: true)
        try Data(sourcePath.pathString.utf8).write(to: PackageCheckout.sourceFile(destinationPath))
        return PackageCheckout(folder: destinationPath)
    }

    func workingCopyExists(at path: AbsolutePath) throws -> Bool {
        localFileSystem.exists(try AbsolutePath(validating: PackageCheckout.sourceFile(path).path))
    }

    func openWorkingCopy(at path: AbsolutePath) async throws -> WorkingCheckout { PackageCheckout(folder: path) }

    func copy(from sourcePath: AbsolutePath, to destinationPath: AbsolutePath) throws {
        try localFileSystem.copy(from: sourcePath, to: destinationPath)
    }

    func isValidDirectory(_ directory: AbsolutePath) throws -> Bool {
        localFileSystem.exists(directory.appending(PackageRepository.referencesFile))
    }

    func isValidDirectory(_ directory: AbsolutePath, for repository: RepositorySpecifier) throws -> Bool {
        try isValidDirectory(directory)
    }

    func cancel(deadline: DispatchTime) throws {}
}

struct PackageRepository: Repository {
    static let referencesFile = "references.json"

    let remote: GitRemote
    let folder: AbsolutePath

    init(_ repository: RepositorySpecifier, at folder: AbsolutePath) throws {
        remote = try GitRemote(repository.location.description)
        self.folder = folder
    }

    private func references() throws -> [String: String] {
        try JSONDecoder().decode([String: String].self, from: Data(contentsOf: folder.appending(Self.referencesFile).asURL))
    }

    func getTags() throws -> [String] {
        try references().keys.filter { $0.hasPrefix("refs/tags/") }.map { String($0.dropFirst(10)) }.sorted()
    }

    func resolveRevision(tag: String) throws -> Revision {
        guard let commit = try references()["refs/tags/\(tag)"] else {
            throw GitRemote.RequestError(description: "\(remote.url) has no tag \(tag)")
        }
        return Revision(identifier: commit)
    }

    func resolveRevision(identifier: String) throws -> Revision {
        if identifier.wholeMatch(of: /[0-9a-f]{40}/) != nil { return Revision(identifier: identifier) }
        let references = try references()
        for name in ["refs/heads/\(identifier)", "refs/tags/\(identifier)", identifier] {
            if let commit = references[name] { return Revision(identifier: commit) }
        }
        throw GitRemote.RequestError(description: "\(remote.url) has no branch or commit \(identifier)")
    }

    func fetch() throws {
        try localFileSystem.createDirectory(folder, recursive: true)
        try JSONEncoder().encode(remote.references()).write(
            to: folder.appending(Self.referencesFile).asURL, options: .atomic
        )
    }

    func exists(revision: Revision) -> Bool {
        revision.identifier.wholeMatch(of: /[0-9a-f]{40}/) != nil && (try? files(of: revision)) != nil
    }

    func openFileView(revision: Revision) throws -> FileSystem {
        RerootedFileSystemView(localFileSystem, rootedAt: .init(try files(of: revision)))
    }

    func openFileView(tag: String) throws -> FileSystem { try openFileView(revision: resolveRevision(tag: tag)) }

    /// A folder with the files of a commit, downloaded if it isn't here yet
    func files(of revision: Revision) throws -> AbsolutePath {
        let commits = folder.appending("commits")
        let files = commits.appending(revision.identifier)
        guard !localFileSystem.exists(files) else { return files }
        let download = commits.appending(".\(UUID().uuidString)")
        defer { try? localFileSystem.removeFileTree(download) }
        try remote.checkOut(commit: revision.identifier, to: download.asURL)
        do {
            try localFileSystem.move(from: download, to: files)
        } catch where localFileSystem.exists(files) {
            // Another package needed it at the same time.
        }
        return files
    }
}

/// The files that a package is built from
struct PackageCheckout: WorkingCheckout {
    struct NotSupported: Error, CustomStringConvertible {
        var description: String { "Packages can't be edited here." }
    }

    let folder: AbsolutePath

    /// Next to the files, where the package can't see them
    static func sourceFile(_ folder: AbsolutePath) -> URL { file(folder, "source") }
    private static func file(_ folder: AbsolutePath, _ name: String) -> URL {
        folder.parentDirectory.appending(".\(folder.basename).\(name)").asURL
    }
    private var commitFile: URL { Self.file(folder, "commit") }

    private func repository() throws -> AbsolutePath {
        let saved = try AbsolutePath(validating: String(contentsOf: Self.sourceFile(folder), encoding: .utf8))
        if localFileSystem.exists(saved) { return saved }
        // iOS moved the app's files. SwiftPM has both in .build.
        return folder.parentDirectory.parentDirectory.appending(components: "repositories", saved.basename)
    }

    private func references() throws -> [String: String] {
        try JSONDecoder().decode(
            [String: String].self,
            from: Data(contentsOf: repository().appending(PackageRepository.referencesFile).asURL)
        )
    }

    func getTags() throws -> [String] {
        try references().keys.filter { $0.hasPrefix("refs/tags/") }.map { String($0.dropFirst(10)) }
    }

    func getCurrentRevision() throws -> Revision {
        Revision(identifier: try String(contentsOf: commitFile, encoding: .utf8))
    }

    func checkout(tag: String) throws {
        guard let commit = try references()["refs/tags/\(tag)"] else { throw NotSupported() }
        try checkout(revision: Revision(identifier: commit))
    }

    func checkout(revision: Revision) throws {
        guard (try? getCurrentRevision()) != revision else { return }
        let files = try repository().appending(components: "commits", revision.identifier)
        try? FileManager.default.removeItem(at: commitFile)
        try localFileSystem.removeFileTree(folder)
        try localFileSystem.copy(from: files, to: folder)
        try Data(revision.identifier.utf8).write(to: commitFile, options: .atomic)
    }

    func fetch() throws {}
    func hasUnpushedCommits() throws -> Bool { false }
    func hasUncommittedChanges() -> Bool { false }
    func exists(revision: Revision) -> Bool {
        (try? repository()).map { localFileSystem.exists($0.appending(components: "commits", revision.identifier)) } ?? false
    }
    func checkout(newBranch: String) throws { throw NotSupported() }
    func isAlternateObjectStoreValid(expected: AbsolutePath) -> Bool { true }
    func areIgnored(_ paths: [AbsolutePath]) throws -> [Bool] { paths.map { _ in false } }
}
