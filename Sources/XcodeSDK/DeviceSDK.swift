import Foundation

/// The iPhone SDK that the iPhone app builds with, made from an Xcode `.xip`.
///
/// It has the layout of the command line tool's SDK (`darwin.artifactbundle`), without its tools:
/// those are part of the app.
public enum DeviceSDK {
    /// Unpacks the SDK next to `bundle` first, so `bundle` is always complete.
    ///
    /// - Parameters:
    ///   - headers: The headers of the app's own Clang, for `lib/swift/clang/include`. Xcode's
    ///     belong to its Clang, and stay only if this is nil.
    ///   - version: Goes into `darwin-sdk-version.txt`.
    public static func install(
        xip: URL,
        bundle: URL,
        headers: URL?,
        version: String,
        decompressor: XcodeArchive.Decompressor,
        progress: (Double) -> Void
    ) throws {
        let files = FileManager.default
        let temporary = bundle.appendingPathExtension("tmp")
        try? files.removeItem(at: temporary)
        try files.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: temporary) }

        let contents = SDKContents(platforms: ["iPhoneOS"])
        let infoPlist = "Contents/Info.plist"
        let stage = temporary.appendingPathComponent("Xcode")
        try XcodeArchive(url: xip, decompressor: decompressor).extract(
            to: stage,
            wanted: { $0 == infoPlist[...] || contents.includes($0) },
            progress: progress
        )
        let developer = temporary.appendingPathComponent("Developer")
        try files.moveItem(at: stage.appendingPathComponent("Contents/Developer"), to: developer)
        if let info = try SDKContents.xcodeInfo(infoPlist: stage.appendingPathComponent(infoPlist)) {
            try info.write(to: temporary.appendingPathComponent("xcode-info.plist"))
        }
        try files.removeItem(at: stage)

        try contents.prepare(developer: developer)
        if let headers {
            let include = developer
                .appendingPathComponent("Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/clang/include")
            try? files.removeItem(at: include)
            try files.copyItem(at: headers, to: include)
        }
        try Data("\(version)\n".utf8).write(to: temporary.appendingPathComponent("darwin-sdk-version.txt"))

        // Apps can be stopped at any time: without backups of these files, they only take space.
        try? files.removeItem(at: bundle)
        try files.moveItem(at: temporary, to: bundle)
    }

    /// The Xcode version of an installed SDK, e.g. "26.3".
    public static func xcodeVersion(of bundle: URL) -> String? {
        guard let data = try? Data(contentsOf: bundle.appendingPathComponent("xcode-info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let number = (plist["DTXcode"] as? String).flatMap({ Int($0) }) // e.g. 2630
        else { return nil }
        let patch = number % 10
        return "\(number / 100).\(number / 10 % 10)" + (patch == 0 ? "" : ".\(patch)")
    }
}
