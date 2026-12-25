import Foundation
import XKit

/// Compares an app with Xcode's build of the same project, the way `scripts/compare-app.py` in
/// xtool-android-port does: files, Info.plist keys, SDK and minimum OS, entitlements, strings,
/// asset names and the contents of everything else.
///
/// Property lists compare by value, and Mach-O files without their signature and UUID, which
/// differ between any two builds.
public struct AppComparison: Sendable, Hashable {
    public enum Area: String, Sendable, Hashable, CaseIterable {
        case bundles = "Bundles"
        case files = "Files"
        case infoPlist = "Info.plist"
        case binary = "Binary headers"
        case entitlements = "Entitlements"
        case strings = "Strings"
        case assets = "Asset catalogs"
        case contents = "File contents"
    }

    public struct Difference: Sendable, Hashable, Identifiable {
        public var area: Area
        /// The extension it's in, e.g. "PlugIns/Widget.appex"; nil for the app itself.
        public var bundle: String?
        /// What differs: a file, a key or an asset.
        public var subject: String
        public var detail: String

        public var id: String { "\(area.rawValue)|\(bundle ?? "")|\(subject)|\(detail)" }
    }

    public enum Error: LocalizedError {
        case noApp(String)

        public var errorDescription: String? {
            switch self {
            case .noApp(let file): "There's no app in \(file)."
            }
        }
    }

    public var appName: String
    public var differences: [Difference]
    /// Files in both builds that match, out of every file in either.
    public var matchingFiles: Int
    public var totalFiles: Int
    /// Things that couldn't be compared.
    public var notes: [String]

    public var isIdentical: Bool { differences.isEmpty }

    /// Compares two apps, each an .app folder, an .ipa or a .zip of one.
    public init(reference: URL, candidate: URL) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("xtool-parity-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let old = try Self.app(at: reference, unpackingInto: directory.appendingPathComponent("reference"))
        let new = try Self.app(at: candidate, unpackingInto: directory.appendingPathComponent("candidate"))
        var comparer = Comparer()
        try comparer.compare(old, new)
        appName = new.lastPathComponent
        differences = comparer.differences
        matchingFiles = comparer.matching
        totalFiles = comparer.total
        notes = comparer.notes
    }

    /// The report as text, to share.
    public var text: String {
        var lines = differences.map { difference in
            let bundle = difference.bundle.map { "[\($0)] " } ?? ""
            return "\(difference.area.rawValue): \(bundle)\(difference.subject): \(difference.detail)"
        }
        lines += notes.map { "note: \($0)" }
        lines.append(isIdentical
            ? "\(appName) is identical to the Xcode build."
            : "\(differences.count) difference(s) from the Xcode build; \(matchingFiles) of \(totalFiles) files match.")
        return lines.joined(separator: "\n")
    }

    private static func app(at url: URL, unpackingInto directory: URL) throws -> URL {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return url
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try ZIPArchive.unpack(url, into: directory)
        for folder in [directory.appendingPathComponent("Payload"), directory] {
            let children = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            if let app = children?.first(where: { $0.pathExtension == "app" }) { return app }
        }
        let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
        while let child = enumerator?.nextObject() as? URL {
            if child.pathExtension == "app" { return child }
        }
        throw Error.noApp(url.lastPathComponent)
    }
}

/// What's in one bundle: the app, or an extension.
private struct BundleContents {
    let url: URL
    /// Path in the bundle -> size.
    let files: [String: Int]
    let info: [String: PlistValue]

    // Differ between any two builds, or are added by signing and installing.
    private static let ignored: Set<String> = [
        "_CodeSignature/CodeResources", "embedded.mobileprovision", "archived-expanded-entitlements.xcent",
    ]

    init(_ url: URL) throws {
        self.url = url
        var files: [String: Int] = [:]
        func walk(_ directory: URL, prefix: String) throws {
            for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) {
                let child = directory.appendingPathComponent(name)
                let path = prefix + name
                let attributes = try FileManager.default.attributesOfItem(atPath: child.path)
                if attributes[.type] as? FileAttributeType == .typeDirectory {
                    if child.pathExtension != "appex" { try walk(child, prefix: path + "/") }
                } else if !Self.ignored.contains(path), !path.hasSuffix("/_CodeSignature/CodeResources") {
                    files[path] = (attributes[.size] as? NSNumber)?.intValue ?? 0
                }
            }
        }
        try walk(url, prefix: "")
        self.files = files
        info = (try? Data(contentsOf: url.appendingPathComponent("Info.plist")))
            .flatMap { PlistValue(plist: $0) }?.dictionary ?? [:]
    }

    func data(_ path: String) throws -> Data {
        try Data(contentsOf: url.appendingPathComponent(path), options: .mappedIfSafe)
    }

    var executable: MachO? {
        guard let name = info["CFBundleExecutable"]?.string, let data = try? data(name) else { return nil }
        return MachO(data)
    }
}

private struct Comparer {
    // Say which machine built the app.
    private static let ignoredInfoKeys: Set<String> = ["BuildMachineOSBuild", "DTXcodeBuild", "DTCompiler"]

    var differences: [AppComparison.Difference] = []
    var notes: [String] = []
    var matching = 0
    var total = 0
    private var bundle: String?

    private mutating func add(_ area: AppComparison.Area, _ subject: String, _ detail: String) {
        differences.append(.init(area: area, bundle: bundle, subject: subject, detail: detail))
    }

    mutating func compare(_ reference: URL, _ candidate: URL) throws {
        try compareBundle(reference, candidate)
        let old = Self.extensions(of: reference)
        let new = Self.extensions(of: candidate)
        for name in Set(old.keys).union(new.keys).sorted() {
            bundle = nil
            switch (old[name], new[name]) {
            case (let old?, let new?):
                bundle = name
                try compareBundle(old, new)
            case (_?, nil): add(.bundles, name, "missing")
            default: add(.bundles, name, "only in this build")
            }
        }
    }

    private static func extensions(of app: URL) -> [String: URL] {
        var result: [String: URL] = [:]
        for folder in ["PlugIns", "Extensions"] {
            let directory = app.appendingPathComponent(folder)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            for name in names where name.hasSuffix(".appex") {
                result["\(folder)/\(name)"] = directory.appendingPathComponent(name)
            }
        }
        return result
    }

    private mutating func compareBundle(_ oldURL: URL, _ newURL: URL) throws {
        try Task.checkCancellation()
        let old = try BundleContents(oldURL)
        let new = try BundleContents(newURL)

        compareInfo(old.info, new.info)
        compareExecutables(old, new)

        for path in Set(old.files.keys).union(new.files.keys).sorted() {
            try Task.checkCancellation()
            total += 1
            guard let oldSize = old.files[path] else {
                add(.files, path, "only in this build")
                continue
            }
            guard let newSize = new.files[path] else {
                add(.files, path, "missing")
                continue
            }
            let before = differences.count
            // compared key by key above
            if path != "Info.plist" {
                try compareFile(path, old.data(path), new.data(path), sizes: (oldSize, newSize))
            } else if differences.contains(where: { $0.area == .infoPlist && $0.bundle == bundle }) {
                continue
            }
            if differences.count == before { matching += 1 }
        }
    }

    private mutating func compareKeys(
        _ area: AppComparison.Area, _ old: [String: PlistValue], _ new: [String: PlistValue], prefix: String = ""
    ) {
        for key in Set(old.keys).union(new.keys).sorted() where old[key] != new[key] {
            switch (old[key], new[key]) {
            case (let old?, nil): add(area, prefix + key, "missing, Xcode has \(old)")
            case (nil, let new?): add(area, prefix + key, "only in this build: \(new)")
            case (let old?, let new?): add(area, prefix + key, "\(new), Xcode has \(old)")
            case (nil, nil): break
            }
        }
    }

    private mutating func compareInfo(_ old: [String: PlistValue], _ new: [String: PlistValue]) {
        compareKeys(
            .infoPlist,
            old.filter { !Self.ignoredInfoKeys.contains($0.key) },
            new.filter { !Self.ignoredInfoKeys.contains($0.key) }
        )
    }

    private mutating func compareExecutables(_ old: BundleContents, _ new: BundleContents) {
        guard let oldBinary = old.executable, let newBinary = new.executable else { return }
        let oldVersions = (try? oldBinary.buildVersions()) ?? []
        let newVersions = (try? newBinary.buildVersions()) ?? []
        if oldVersions != newVersions {
            let list = { (versions: [MachO.BuildVersion]) in versions.map(\.description).joined(separator: "; ") }
            add(.binary, "Build version", "\(list(newVersions)), Xcode has \(list(oldVersions))")
        }

        let oldEntitlements = (try? oldBinary.entitlements()) ?? nil
        let newEntitlements = (try? newBinary.entitlements()) ?? nil
        if let oldEntitlements, let newEntitlements {
            compareKeys(
                .entitlements, Self.withoutTeam(oldEntitlements), Self.withoutTeam(newEntitlements)
            )
        } else if oldEntitlements != nil || newEntitlements != nil {
            let unsigned = oldEntitlements == nil ? "Xcode's build" : "This build"
            notes.append("\(bundle.map { "\($0): " } ?? "")\(unsigned) isn't signed, so entitlements weren't compared.")
        }
    }

    /// The two builds may be signed by different teams.
    private static func withoutTeam(_ entitlements: [String: PlistValue]) -> [String: PlistValue] {
        guard let team = entitlements["com.apple.developer.team-identifier"]?.string, !team.isEmpty else {
            return entitlements
        }
        return entitlements.mapValues { $0.replacing(team, with: "<TEAM>") }
    }

    private mutating func compareFile(_ path: String, _ old: Data, _ new: Data, sizes: (Int, Int)) throws {
        guard old != new else { return }
        let bytes = "\(sizes.1) bytes, Xcode has \(sizes.0)"

        let isStrings = path.hasSuffix(".strings") || path.hasSuffix(".stringsdict")
        if let oldPlist = PlistValue(plist: old, allowingOldStyle: isStrings),
           let newPlist = PlistValue(plist: new, allowingOldStyle: isStrings) {
            guard oldPlist != newPlist else { return }
            if isStrings, let oldStrings = oldPlist.dictionary, let newStrings = newPlist.dictionary {
                compareStrings(path, oldStrings, newStrings)
            } else if let oldValues = oldPlist.dictionary, let newValues = newPlist.dictionary {
                // Bundles of Swift packages say too which machine built them.
                let ignored = path.hasSuffix("/Info.plist") ? Self.ignoredInfoKeys : []
                compareKeys(
                    .contents, oldValues.filter { !ignored.contains($0.key) },
                    newValues.filter { !ignored.contains($0.key) }, prefix: "\(path) › "
                )
            } else {
                add(.contents, path, "values differ (\(bytes))")
            }
            return
        }
        if let oldBinary = MachO(old), let newBinary = MachO(new) {
            if let oldCode = try? oldBinary.unsigned(), let newCode = try? newBinary.unsigned(), oldCode == newCode {
                return
            }
            let oldSize = sizes.0 - ((try? oldBinary.signatureSize()) ?? 0)
            let newSize = sizes.1 - ((try? newBinary.signatureSize()) ?? 0)
            add(
                .contents, path, "code differs, besides signature and UUID "
                    + "(\(newSize) bytes, Xcode has \(oldSize))\(Self.sizes(oldBinary, newBinary))"
            )
            return
        }
        if path.hasSuffix(".car"),
           let oldAssets = try? AssetCatalogNames.read(old), let newAssets = try? AssetCatalogNames.read(new) {
            compareAssets(path, oldAssets, newAssets)
        }
        add(.contents, path, "contents differ (\(bytes))")
    }

    /// The parts of a binary whose sizes differ most
    private static func sizes(_ old: MachO, _ new: MachO) -> String {
        guard let old = try? old.sectionSizes(), let new = try? new.sectionSizes() else { return "" }
        let changes = Set(old.keys).union(new.keys).map { ($0, (new[$0] ?? 0) - (old[$0] ?? 0)) }
            .filter { $0.1 != 0 }
            .sorted { (abs($0.1), $1.0) > (abs($1.1), $0.0) }
            .prefix(6).map { "\($0.0) \($0.1 > 0 ? "+" : "")\($0.1)" }
        return changes.isEmpty ? "" : "; sizes: \(changes.joined(separator: ", "))"
    }

    /// Changed values one by one; whole missing sets (often hundreds of keys) in one line.
    private mutating func compareStrings(_ path: String, _ old: [String: PlistValue], _ new: [String: PlistValue]) {
        let missing = Set(old.keys).subtracting(new.keys).sorted()
        let extra = Set(new.keys).subtracting(old.keys).sorted()
        if !missing.isEmpty {
            add(.strings, path, "\(missing.count) missing, e.g. \(missing.prefix(3).joined(separator: ", "))")
        }
        if !extra.isEmpty {
            add(.strings, path, "\(extra.count) only in this build, e.g. \(extra.prefix(3).joined(separator: ", "))")
        }
        compareKeys(
            .strings, old.filter { new[$0.key] != nil }, new.filter { old[$0.key] != nil }, prefix: "\(path) › "
        )
    }

    private mutating func compareAssets(_ path: String, _ old: [String: Set<String>], _ new: [String: Set<String>]) {
        for name in Set(old.keys).union(new.keys).sorted() where old[name] != new[name] {
            guard let oldVariants = old[name] else {
                add(.assets, name, "only in this build")
                continue
            }
            guard let newVariants = new[name] else {
                add(.assets, name, "missing")
                continue
            }
            let missing = oldVariants.subtracting(newVariants).count
            let extra = newVariants.subtracting(oldVariants).count
            add(.assets, name, "\(missing) variants missing, \(extra) extra")
        }
    }
}
