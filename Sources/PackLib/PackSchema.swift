import AssetKit
import Foundation
import Yams
import XUtils

public struct PackSchemaBase: Codable, Sendable {
    public enum Version: Int, Codable, Sendable {
        case v1 = 1
    }

    public var version: Version

    public var orgID: String?
    public var bundleID: String?

    public var product: String?

    public var infoPath: String?
    public var entitlementsPath: String?

    public var iconPath: String?
    public var resources: [String]?

    public var extensions: [Extension]?

    /// Frameworks embedded in the app as `Frameworks/<product>.framework`, each built from a
    /// dynamic library product the app or its extensions use.
    public var frameworks: [Framework]?

    /// Metal shader files (`.metal`) to compile into the app's `default.metallib`.
    public var metalSources: [String]?
    /// Flags for compiling `metalSources` (Xcode's MTL_* settings). Defaults to Xcode's
    /// defaults: `-ffast-math`, plus `-gline-tables-only -frecord-sources` in Debug.
    public var metalFlags: [String]?

    /// The app icon sets of the asset catalogs to use. By default the one called "AppIcon".
    public var appIcons: AppIcons?

    /// Skip auto-creating the LSP support file if it's missing.
    public var skipLSP: Bool?

    /// The Apple Developer team to sign with (like Xcode's DEVELOPMENT_TEAM), if the
    /// logged-in account belongs to it. `--team` overrides it.
    public var teamID: String?

    /// The version of Xcode the app is built with elsewhere (e.g. "26.3"). xtool then records
    /// that Xcode's iOS SDK version in the app, so iOS treats it the same. `--sdk-version`
    /// overrides it.
    public var xcodeVersion: String?

    /// The iOS SDK version to record in the app (e.g. "26.2") instead of the installed SDK's.
    public var sdkVersion: String?

    /// Xcode's ASSETCATALOG_COMPILER_* settings for app icons.
    public struct AppIcons: Codable, Sendable {
        /// The app's icon.
        public var primary: String?
        /// The icons the app can switch to with `setAlternateIconName`.
        public var alternates: [String]?
        /// Whether every other app icon set is an alternate icon.
        public var includeAll: Bool?
        /// Which icons are also written as PNGs: "default", "none" or "all".
        public var standalone: String?

        package var selection: AppIconSelection {
            AppIconSelection(
                primary: primary,
                alternates: alternates ?? [],
                includesAll: includeAll ?? false,
                standaloneIcons: standalone.flatMap(AppIconSelection.StandaloneIcons.init) ?? .default
            )
        }
    }

    public struct Extension: Codable, Sendable {
        public var product: String
        public var bundleID: String?
        public var infoPath: String
        public var resources: [String]?
        public var entitlementsPath: String?
        public var metalSources: [String]?
        public var metalFlags: [String]?
    }

    public struct Framework: Codable, Sendable {
        /// The dynamic library product, which names the framework and its binary.
        public var product: String
        public var bundleID: String?
        public var infoPath: String
        public var resources: [String]?
        public var metalSources: [String]?
        public var metalFlags: [String]?
    }
}

@dynamicMemberLookup
public struct PackSchema: Sendable {
    public typealias Extension = PackSchemaBase.Extension

    public enum IDSpecifier: Sendable {
        case orgID(String)
        case bundleID(String)

        package func formBundleID(product: String) -> String {
            switch self {
            case .orgID(let orgID): "\(orgID).\(product)"
            case .bundleID(let bundleID): bundleID
            }
        }
    }

    public let base: PackSchemaBase
    public let idSpecifier: IDSpecifier

    public init(validating base: PackSchemaBase) throws {
        self.base = base

        if base.version != .v1 {
            throw StringError("xtool.yml: Unsupported schema version: \(base.version.rawValue)")
        }

        switch (base.bundleID, base.orgID) {
        case (let bundleID?, _):
            idSpecifier = .bundleID(bundleID)
        case (nil, let orgID?):
            idSpecifier = .orgID(orgID)
        case (nil, nil):
            throw StringError("xtool.yml: Must specify either orgID or bundleID")
        }

        if let iconPath = base.iconPath {
            let ext = URL(fileURLWithPath: iconPath).pathExtension
            guard ext == "png" else {
                throw StringError("xtool.yml: iconPath should have a 'png' path extension. Got '\(ext)'.")
            }
        }
    }

    // swiftlint:disable:next force_try
    public static let `default` = try! PackSchema(validating: .init(
        version: .v1,
        orgID: "com.example"
    ))

    public init(url: URL) async throws {
        let data = try await Data(reading: url)
        let base = try YAMLDecoder().decode(PackSchemaBase.self, from: data)
        try self.init(validating: base)
    }

    public subscript<Subject>(dynamicMember keyPath: KeyPath<PackSchemaBase, Subject>) -> Subject {
        self.base[keyPath: keyPath]
    }
}
