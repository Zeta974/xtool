import Crypto
import Foundation
import Superutils
import XUtils

/// Compiled asset catalogs of earlier builds, so catalogs that didn't change aren't compiled
/// again (as in Xcode's incremental builds).
struct AssetCatalogCache: Sendable {
    /// What a compilation left behind, next to the `Files` it wrote.
    private struct Entry: Codable {
        var key: String
        var infoPlistAdditions: Data
        var warnings: [String]
    }

    /// Keeps the last compilation of each bundle, in a folder named after it.
    var directory: URL
    /// Identifies the compiler; a new version of xtool may compile the same catalog differently.
    var compiler = Self.currentCompiler

    /// Compiles `catalogs` into `destination` with `builder`, or copies the result of the last
    /// time if nothing changed. Returns the keys to add to the bundle's Info.plist.
    func compile(
        _ catalogs: [URL],
        for bundle: String,
        with builder: AssetCatalogBuilder,
        into destination: URL
    ) async throws -> [String: any Sendable] {
        guard let key = key(for: catalogs, builder: builder) else {
            return try await builder.compile(catalogs: catalogs, into: destination).infoPlistAdditions
        }
        let cached = directory.appendingPathComponent(bundle, isDirectory: true)
        if let additions = try restore(cached, key: key, into: destination, warn: builder.warn) {
            return additions
        }

        let warnings = Warnings()
        var recording = builder
        recording.warn = { warnings.append($0) }
        defer { warnings.all.forEach(builder.warn) }
        let staging = try TemporaryDirectory(name: "Files")
        let additions = try await recording.compile(catalogs: catalogs, into: staging.url).infoPlistAdditions
        try Task.checkCancellation()
        try copyContents(of: staging.url, to: destination)

        // The cache is optional: the build goes on without it (e.g. on a full disk).
        try? save(
            Entry(
                key: key,
                infoPlistAdditions: PropertyListSerialization.data(
                    fromPropertyList: additions, format: .binary, options: 0
                ),
                warnings: warnings.all
            ),
            files: staging.url,
            to: cached
        )
        return additions
    }

    private func restore(
        _ cached: URL,
        key: String,
        into destination: URL,
        warn: (String) -> Void
    ) throws -> [String: any Sendable]? {
        guard let data = try? Data(contentsOf: cached.appendingPathComponent("entry.plist")),
              let entry = try? PropertyListDecoder().decode(Entry.self, from: data),
              entry.key == key,
              let additions = try? PropertyListSerialization.propertyList(
                from: entry.infoPlistAdditions, format: nil
              ) as? [String: any Sendable] else { return nil }
        try copyContents(of: cached.appendingPathComponent("Files"), to: destination)
        entry.warnings.forEach(warn)
        return additions
    }

    private func save(_ entry: Entry, files: URL, to cached: URL) throws {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: cached)
        try fileManager.createDirectory(at: cached, withIntermediateDirectories: true)
        try fileManager.copyItem(at: files, to: cached.appendingPathComponent("Files"))
        // Last: an entry without this file is ignored.
        try PropertyListEncoder().encode(entry)
            .write(to: cached.appendingPathComponent("entry.plist"), options: .atomic)
    }

    private func copyContents(of source: URL, to destination: URL) throws {
        let fileManager = FileManager.default
        for name in try fileManager.contentsOfDirectory(atPath: source.path) {
            let target = destination.appendingPathComponent(name)
            // Like the compiler, replace what's there.
            try? fileManager.removeItem(at: target)
            try fileManager.copyItem(at: source.appendingPathComponent(name), to: target)
        }
    }

    /// A digest of everything the result depends on; `nil` if a file can't be read.
    private func key(for catalogs: [URL], builder: AssetCatalogBuilder) -> String? {
        var hasher = SHA256()
        func add(_ data: Data) {
            withUnsafeBytes(of: UInt64(data.count).littleEndian) { hasher.update(bufferPointer: $0) }
            hasher.update(data: data)
        }
        let options = [
            compiler,
            builder.deploymentTarget,
            builder.targetDevices.map { "\($0)" }.sorted().joined(separator: ","),
            // The names, whether to include all and which PNGs to write.
            builder.appIcons.map { "\($0)" } ?? "no app icons",
        ]
        for option in options { add(Data(option.utf8)) }
        for catalog in catalogs {
            add(Data(catalog.lastPathComponent.utf8))
            guard let paths = try? FileManager.default.subpathsOfDirectory(atPath: catalog.path) else { return nil }
            for path in paths.sorted() {
                let file = catalog.appendingPathComponent(path)
                add(Data(path.utf8))
                if file.dirExists { continue }
                guard let contents = try? Data(contentsOf: file) else { return nil }
                add(contents)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// xtool itself, and the tools it draws vector images with.
    private static let currentCompiler: String = {
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
        let tools = ["rsvg-convert", "pdftocairo", "dec265", "libde265-dec265"].compactMap { tool in
            path.lazy.map { URL(fileURLWithPath: "\($0)/\(tool)") }
                .first { FileManager.default.isExecutableFile(atPath: $0.path) }
        }
        return ([Bundle.main.executableURL].compactMap { $0 } + tools)
            .map(\.fileIdentity)
            .joined(separator: "\n")
    }()
}

private final class Warnings: @unchecked Sendable {
    private let lock = NSLock()
    private var warnings: [String] = []

    func append(_ warning: String) {
        lock.withLock { warnings.append(warning) }
    }

    var all: [String] {
        lock.withLock { warnings }
    }
}
