import Dependencies
import Foundation
#if canImport(XKit)
import XKit
#endif

/// The version of xtool that xtool just built, before it's signed.
enum XToolArchive {
    /// In Info.plist: the commit that the app was built from
    static let commitKey = "XToolCommit"

    /// The version for people, e.g. 1.0 (1120)
    /// - Parameter number: The build, which goes up with every commit.
    ///   Only versions that xtool built itself have it in their Info.plist.
    static func version(number: Int?) -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let main = version.split(separator: ".").prefix(2).joined(separator: ".")
        return main + (number.map { " (\($0))" } ?? "")
    }

    /// This app's own version
    static var installedVersion: String {
        let isNumbered = Bundle.main.object(forInfoDictionaryKey: commitKey) != nil
        let number = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        // Those built before versions had numbers say 1.
        return version(number: isNumbered ? number.flatMap(Int.init).flatMap { $0 > 1 ? $0 : nil } : nil)
    }

    /// Writes the commit into the app, so that it can tell later whether there's something newer, and its number.
    static func mark(_ app: URL, commit: String?, number: Int?) throws {
        guard let commit else { return }
        let file = app.appendingPathComponent("Info.plist")
        var format = PropertyListSerialization.PropertyListFormat.binary
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: &format)
        guard var info = plist as? [String: Any] else { throw CocoaError(.propertyListReadCorrupt) }
        info[commitKey] = commit
        if let number { info["CFBundleVersion"] = String(number) }
        try PropertyListSerialization.data(fromPropertyList: info, format: format, options: 0)
            .write(to: file, options: .atomic)
    }

    /// Packs the app as an .ipa in the temporary folder.
    @concurrent
    static func ipa(of app: URL) async throws -> URL {
        #if canImport(XKit)
        @Dependency(\.zipCompressor) var zip
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("update", isDirectory: true)
        try? files.removeItem(at: folder)
        let payload = folder.appendingPathComponent("Payload", isDirectory: true)
        try files.createDirectory(at: payload, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: payload) }
        try files.copyItem(at: app, to: payload.appendingPathComponent(app.lastPathComponent, isDirectory: true))
        let zipped = try await zip.compress(directory: payload) { _ in }
        let ipa = folder.appendingPathComponent("xtool.ipa")
        try files.moveItem(at: zipped, to: ipa)
        return ipa
        #else
        throw CocoaError(.featureUnsupported)
        #endif
    }
}
