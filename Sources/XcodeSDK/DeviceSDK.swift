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
    ///     belong to its Clang.
    ///   - version: Goes into `darwin-sdk-version.txt`.
    public static func install(
        xip: URL,
        bundle: URL,
        headers: URL,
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
        let clang = developer.appendingPathComponent("Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/clang")
        try? files.removeItem(at: clang.appendingPathComponent("include"))
        try files.copyItem(at: headers, to: clang.appendingPathComponent("include"))
        try Data("\(version)\n".utf8).write(to: temporary.appendingPathComponent("darwin-sdk-version.txt"))

        // Apps can be stopped at any time: without backups of these files, they only take space.
        try? files.removeItem(at: bundle)
        try files.moveItem(at: temporary, to: bundle)
    }
}
