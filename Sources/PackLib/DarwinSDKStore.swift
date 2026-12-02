import Foundation

/// Several Darwin SDKs, one per Xcode version, so each project can build with the SDK of the
/// Xcode it's made with.
///
/// SwiftPM only sees the SDK in `swift-sdks/darwin.artifactbundle` (the active one). The others
/// wait in `xtool-darwin-sdks`, next to `swift-sdks` on the same disk, and switching is a rename.
extension DarwinSDK {
    static func storeDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.xtoolHomeDirectory
    ) throws -> URL {
        try swiftPMDirectory(environment: environment, homeDirectory: homeDirectory)
            .appendingPathComponent("xtool-darwin-sdks", isDirectory: true)
    }

    /// The iOS SDK version, e.g. "26.2".
    public var iOSVersion: String? {
        platformSDKVersion(platform: "iPhoneOS")
    }

    /// The version of the Xcode the SDK was made from, e.g. "26.3", if it was recorded.
    public var xcodeVersion: String? {
        xcodeInfoPlistKeys()["DTXcode"].flatMap(Self.xcodeVersion(fromDTXcode:))
    }

    /// Whether SwiftPM builds with this SDK.
    public var isActive: Bool {
        bundle.lastPathComponent == "darwin.artifactbundle"
    }

    /// A name for the SDK in lists and messages, e.g. "iOS 26.2 (Xcode 26.3)".
    public var displayName: String {
        let xcode = xcodeVersion.map { " (Xcode \($0))" } ?? ""
        return "iOS \(iOSVersion ?? "unknown")\(xcode)"
    }

    /// "26.3" for `DTXcode = 2630`.
    static func xcodeVersion(fromDTXcode value: String) -> String? {
        guard value.count >= 3, value.allSatisfy(\.isNumber) else { return nil }
        let major = Int(value.dropLast(2)) ?? 0
        let minor = Int(String(value.dropLast().suffix(1))) ?? 0
        let patch = Int(String(value.suffix(1))) ?? 0
        return patch == 0 ? "\(major).\(minor)" : "\(major).\(minor).\(patch)"
    }

    /// The installed SDKs that aren't active.
    public static func stored() throws -> [DarwinSDK] {
        let directory = try storeDirectory()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.sorted().compactMap { name in
            guard name.hasSuffix(".artifactbundle") else { return nil }
            return DarwinSDK(bundle: directory.appendingPathComponent(name, isDirectory: true))
        }
    }

    /// Every installed SDK, the active one first.
    public static func installed() throws -> [DarwinSDK] {
        try [current()].compactMap { $0 } + stored()
    }

    /// The installed SDK matching `version`: an iOS SDK version ("26.2") or, failing that,
    /// the Xcode version it came from ("26.3").
    public static func installed(matching version: String) throws -> DarwinSDK? {
        let all = try installed()
        return all.first { $0.iOSVersion == version } ?? all.first { $0.xcodeVersion == version }
    }

    /// Puts the active SDK aside, keeping it installed.
    public static func storeActive() throws {
        guard let active = try current() else { return }
        let directory = try storeDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let label = active.iOSVersion.map { "iPhoneOS\($0)" } ?? "darwin-\(UUID().uuidString)"
        let destination = directory.appendingPathComponent("\(label).artifactbundle", isDirectory: true)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: active.bundle, to: destination)
    }

    /// Makes this stored SDK the one SwiftPM builds with, putting the active one aside.
    @discardableResult
    public func activate() throws -> DarwinSDK {
        guard !isActive else { return self }
        try Self.storeActive()
        let destination = try Self.swiftSDKsDirectory().appendingPathComponent("darwin.artifactbundle", isDirectory: true)
        try FileManager.default.moveItem(at: bundle, to: destination)
        guard let sdk = DarwinSDK(bundle: destination) else {
            throw StringError("Invalid Darwin SDK at '\(destination.path)'")
        }
        return sdk
    }

    /// Orders versions like "26.10" after "26.9".
    public static func isOlder(_ lhs: String, than rhs: String) -> Bool {
        let left = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let right = rhs.split(separator: ".").map { Int($0) ?? 0 }
        return left.lexicographicallyPrecedes(right)
    }
}
