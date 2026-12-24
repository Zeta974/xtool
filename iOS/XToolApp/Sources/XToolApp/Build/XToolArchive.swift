import Dependencies
import Foundation
#if canImport(XKit)
import XKit
#endif

/// The version of xtool that xtool just built, before it's signed.
enum XToolArchive {
    /// In Info.plist: the commit that the app was built from
    static let commitKey = "XToolCommit"

    /// Writes the commit into the app, so that it can tell later whether there's something newer.
    static func mark(_ app: URL, commit: String?) throws {
        guard let commit else { return }
        let file = app.appendingPathComponent("Info.plist")
        var format = PropertyListSerialization.PropertyListFormat.binary
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: &format)
        guard var info = plist as? [String: Any] else { throw CocoaError(.propertyListReadCorrupt) }
        info[commitKey] = commit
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
