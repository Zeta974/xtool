import Foundation
import RCodesign

/// Puts the entitlements of an app that was just built into its programs, where signing looks for them.
///
/// SwiftBuild leaves that to `codesign`, which builds on the iPhone don't have.
public enum BuiltEntitlements {
    /// - Parameters:
    ///   - derivedData: Where SwiftBuild wrote the entitlements, as `<Bundle>.xcent`
    ///   - configuration: What was built, e.g. Debug
    /// - Returns: the entitlements' names, by bundle
    @discardableResult
    public static func add(to app: URL, from derivedData: URL, configuration: String) throws -> [String: [String]] {
        let files = files(in: derivedData, configuration: configuration)
        var added: [String: [String]] = [:]
        for bundle in [app] + app.appExtensions {
            guard let file = files[bundle.lastPathComponent] else { continue }
            let data = try Data(contentsOf: file)
            guard let entitlements = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  !entitlements.isEmpty
            else { continue }
            try add(data, to: bundle)
            added[bundle.lastPathComponent] = entitlements.keys.sorted()
        }
        return added
    }

    /// The newest file for each bundle
    private static func files(in derivedData: URL, configuration: String) -> [String: URL] {
        // Intermediates.noindex/<Project>.build/<Configuration>-iphoneos/<Target>.build/<Bundle>.xcent
        let files = derivedData.appendingPathComponent("Intermediates.noindex").implicitContents
            .flatMap(\.implicitContents)
            .filter { $0.lastPathComponent == "\(configuration)-iphoneos" }
            .flatMap(\.implicitContents)
            .flatMap(\.implicitContents)
            .filter { $0.pathExtension == "xcent" }
        func date(_ file: URL) -> Date {
            (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        return Dictionary(files.map { ($0.deletingPathExtension().lastPathComponent, $0) }) {
            date($0) < date($1) ? $1 : $0
        }
    }

    /// Without a certificate: signing the app replaces the signature, but keeps the entitlements.
    private static func add(_ entitlements: Data, to bundle: URL) throws {
        let info = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: bundle.appendingPathComponent("Info.plist")), format: nil
        ) as? [String: Any]
        guard let name = info?["CFBundleExecutable"] as? String else { throw CocoaError(.propertyListReadCorrupt) }
        let program = bundle.appendingPathComponent(name)
        let signed = bundle.appendingPathComponent("\(name).signed-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: signed) }
        try RCodesign.sign(
            at: program, to: signed, identity: .adHoc,
            options: .init(identifier: info?["CFBundleIdentifier"] as? String, entitlements: ["": entitlements])
        )
        let mode = try FileManager.default.attributesOfItem(atPath: program.path)[.posixPermissions]
        if let mode { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: signed.path) }
        try FileManager.default.removeItem(at: program)
        try FileManager.default.moveItem(at: signed, to: program)
    }
}
