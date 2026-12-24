import Foundation

/// Builds an app as if with another iOS SDK version than the installed one.
///
/// iOS picks how an app looks and behaves (e.g. how the tab bar draws a search tab) from the
/// SDK version recorded in the app. An app built with a newer SDK than the project's Xcode
/// uses can look different from that Xcode's build, so xtool records the version of the SDK
/// that Xcode ships.
public struct SDKVersionOverride: Sendable, Equatable {
    /// The iOS SDK version to record, e.g. "26.2".
    public var sdkVersion: String
    /// The Xcode version it comes from, if known, e.g. "26.3".
    public var xcodeVersion: String?

    public init(sdkVersion: String, xcodeVersion: String? = nil) {
        self.sdkVersion = sdkVersion
        self.xcodeVersion = xcodeVersion
    }

    /// The iOS SDK that a given Xcode version ships.
    public init(xcodeVersion: String) {
        self.init(sdkVersion: Self.iOSSDKVersion(forXcode: xcodeVersion), xcodeVersion: xcodeVersion)
    }

    /// iOS SDK versions of Xcode releases whose SDK doesn't share their version number.
    static let knownSDKs: [String: String] = [
        "15.0": "17.0", "15.0.1": "17.0", "15.1": "17.2", "15.2": "17.2", "15.3": "17.4", "15.4": "17.5",
        "16.0": "18.0", "16.1": "18.1", "16.2": "18.2", "16.3": "18.4", "16.4": "18.5",
        "26.0": "26.0", "26.0.1": "26.0", "26.1": "26.1", "26.1.1": "26.1", "26.2": "26.2",
        "26.3": "26.2", "26.4": "26.4", "26.4.1": "26.4", "26.5": "26.5", "26.6": "26.5",
    ]

    /// The iOS SDK version that `xcode` (e.g. "26.3") ships: from the table above, or else
    /// assumed from the version number (iOS was two majors ahead of Xcode up to Xcode 16).
    public static func iOSSDKVersion(forXcode xcode: String) -> String {
        let parts = xcode.split(separator: ".").compactMap { Int($0) }
        guard let major = parts.first else { return xcode }
        let minor = parts.count > 1 ? parts[1] : 0
        if let known = knownSDKs[xcode] ?? knownSDKs["\(major).\(minor)"] {
            return known
        }
        return "\(major < 26 ? major + 2 : major).\(minor)"
    }

    /// `DTXcode` for an Xcode version: "2630" for "26.3".
    static func dtXcode(_ version: String) -> String? {
        let parts = version.split(separator: ".").compactMap { Int($0) }
        guard let major = parts.first else { return nil }
        let minor = parts.count > 1 ? parts[1] : 0
        let patch = parts.count > 2 ? parts[2] : 0
        return String(format: "%d%d%d", major, min(minor, 9), min(patch, 9))
    }

    /// The `DT*` Info.plist keys for this SDK on `platform` (e.g. `iPhoneOS`). Build numbers
    /// aren't known for an SDK that isn't installed, so they're left out.
    func infoPlistKeys(platform: String) -> [String: String] {
        let name = platform.lowercased()
        var keys = [
            "DTPlatformName": name,
            "DTPlatformVersion": sdkVersion,
            "DTSDKName": "\(name)\(sdkVersion)",
        ]
        if let xcodeVersion, let dtXcode = Self.dtXcode(xcodeVersion) {
            keys["DTXcode"] = dtXcode
        }
        return keys
    }
}

/// Where the version of Xcode a project is built with comes from.
public enum ProjectXcodeVersion {
    /// The version in an `.xcode-version` file (used by xcodes, xcenv and CI setups) in
    /// `directory`, e.g. "26.3".
    public static func fromFile(in directory: URL) -> String? {
        let file = directory.appendingPathComponent(".xcode-version")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let version = text.split(whereSeparator: \.isNewline).first?
            .trimmingCharacters(in: .whitespaces) ?? ""
        guard let first = version.first, first.isNumber else { return nil }
        return String(version.prefix { $0.isNumber || $0 == "." })
    }
}
