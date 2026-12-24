import Foundation

/// What an app says about itself, read without unpacking its .ipa.
public struct AppSummary: Hashable, Sendable {
    public var name: String
    public var bundleID: String
    public var version: String?
    public var build: String?
    public var minimumOS: String?
    /// Of the .ipa, or of all files in the .app
    public var size: Int
    /// A PNG file, as large as there is. Nil when the app only has it in Assets.car.
    public var icon: Data?
    /// The bundle IDs of its app extensions. Each needs an App ID of its own.
    public var extensions: [String]

    /// Reads an .ipa file or a .app folder.
    public init(of app: URL) throws {
        var isDirectory: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: app.path, isDirectory: &isDirectory)
        self = try isDirectory.boolValue ? Self(folder: app) : Self(archive: app)
    }

    private init(folder: URL) throws {
        var files: [String: Int] = [:]
        let enumerator = FileManager.default.enumerator(atPath: folder.path)
        while let path = enumerator?.nextObject() as? String {
            guard let attributes = enumerator?.fileAttributes,
                  attributes[.type] as? FileAttributeType == .typeRegular else { continue }
            files[path] = (attributes[.size] as? NSNumber)?.intValue
        }
        try self.init(size: files.values.reduce(0, +), files: files) {
            try Data(contentsOf: folder.appendingPathComponent($0))
        }
    }

    private init(archive: URL) throws {
        let input = try FileHandle(forReadingFrom: archive)
        defer { try? input.close() }
        let records = try ZIPArchive.records(in: input)
        guard let info = records.first(where: { record in
            let parts = record.name.split(separator: "/")
            return parts.count == 3 && parts[0] == "Payload" && parts[1].hasSuffix(".app") && parts[2] == "Info.plist"
        }) else { throw Error.noApp }
        let root = info.name.dropLast("Info.plist".count)
        let files = Dictionary(
            records.compactMap { record in
                record.name.hasPrefix(root) ? (String(record.name.dropFirst(root.count)), record) : nil
            }
        ) { first, _ in first }
        try self.init(size: Int(try input.seekToEnd()), files: files.mapValues(\.size)) { path in
            guard let record = files[path] else { throw Error.noApp }
            return try ZIPArchive.contents(of: record, in: input)
        }
    }

    /// - Parameter files: The size of each file, by its path in the app.
    private init(size: Int, files: [String: Int], read: (String) throws -> Data) throws {
        func plist(_ path: String) throws -> [String: Any] {
            // Large enough for any Info.plist, and a file that claims more can't fill the memory.
            guard let size = files[path], size < Self.largestFile else { throw Error.noApp }
            let plist = try PropertyListSerialization.propertyList(from: read(path), format: nil)
            guard let plist = plist as? [String: Any] else { throw Error.noApp }
            return plist
        }
        let info = try plist("Info.plist")
        guard let bundleID = info["CFBundleIdentifier"] as? String else { throw Error.noApp }
        func text(_ key: String) -> String? {
            (info[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        self.bundleID = bundleID
        name = text("CFBundleDisplayName") ?? text("CFBundleName") ?? bundleID
        version = text("CFBundleShortVersionString")
        build = text("CFBundleVersion")
        minimumOS = text("MinimumOSVersion")
        self.size = size
        icon = Self.icon(info, files: files).flatMap { try? read($0) }
        extensions = files.keys.sorted()
            .filter { path in
                let parts = path.split(separator: "/")
                return parts.count == 3 && ["PlugIns", "Extensions"].contains(parts[0])
                    && parts[1].hasSuffix(".appex") && parts[2] == "Info.plist"
            }
            .compactMap { try? plist($0)["CFBundleIdentifier"] as? String }
    }

    private static let largestFile = 8 << 20

    /// The largest file of the app's own icon.
    private static func icon(_ info: [String: Any], files: [String: Int]) -> String? {
        var names: [String] = []
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            let primary = (info[key] as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any]
            names += primary?["CFBundleIconFiles"] as? [String] ?? []
        }
        names += info["CFBundleIconFiles"] as? [String] ?? []
        if let name = info["CFBundleIconFile"] as? String { names.append(name) }
        // "AppIcon60x60" stands for AppIcon60x60@2x.png and more.
        names = names.map { $0.hasSuffix(".png") ? String($0.dropLast(4)) : $0 }.filter { !$0.isEmpty }
        return files
            .filter { path, size in
                guard path.hasSuffix(".png"), !path.contains("/"), size < largestFile else { return false }
                let name = path.dropLast(4)
                return names.contains { name == $0 || name.hasPrefix($0 + "@") || name.hasPrefix($0 + "~") }
            }
            .max { ($0.value, $0.key) < ($1.value, $1.key) }?
            .key
    }

    enum Error: LocalizedError {
        case noApp

        var errorDescription: String? { "There's no app in this file." }
    }
}
