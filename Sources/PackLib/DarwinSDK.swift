import Foundation
import XUtils
#if canImport(Subprocess)
import Subprocess
#endif
import Superutils

public struct DarwinSDK: Sendable {
    package struct TemporaryBundle: ~Copyable {
        package let url: URL

        fileprivate init(url: URL) {
            self.url = url
        }

        package consuming func install() async throws {
            guard DarwinSDK(bundle: url) != nil else {
                throw StringError("Invalid Darwin SDK at '\(url.path)'")
            }

            #if canImport(Subprocess)
            try await DarwinSDK.addHostClangResourceDir(to: url)
            #endif

            let destination = url.deletingLastPathComponent()
                .appendingPathComponent("darwin.artifactbundle", isDirectory: true)
            try FileManager.default.moveItem(at: url, to: destination)
        }

        deinit {
            try? FileManager.default.removeItem(at: url)
        }
    }

    public enum Flavor: Sendable {
        // can't be updated in place
        case slim
        // can be updated in place, includes a whole copy of Xcode.app
        case normal
        // from before the slim/normal split existed (version "develop")
        case legacy
    }

    public let bundle: URL
    public let version: String
    public let flavor: Flavor

    /// The SDK's Xcode developer directory (`Platforms`, `Toolchains`, ...): `Developer` in
    /// SDKs built by this fork, `Xcode.app/Contents/Developer` in xtool 2.0's layout.
    package var developerDirectory: URL {
        let developer = bundle.appendingPathComponent("Developer", isDirectory: true)
        if developer.dirExists { return developer }
        return bundle.appendingPathComponent("Xcode.app/Contents/Developer", isDirectory: true)
    }

    static func swiftPMDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.xtoolHomeDirectory
    ) throws -> URL {
        if let configurationDirectory = environment["XDG_CONFIG_HOME"] {
            guard (configurationDirectory as NSString).isAbsolutePath else {
                throw StringError("XDG_CONFIG_HOME must be an absolute path: '\(configurationDirectory)'")
            }
            return URL(fileURLWithPath: configurationDirectory, isDirectory: true)
                .appendingPathComponent("swiftpm", isDirectory: true)
        } else {
            return homeDirectory.appendingPathComponent(".swiftpm", isDirectory: true)
        }
    }

    static func swiftSDKsDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.xtoolHomeDirectory
    ) throws -> URL {
        try swiftPMDirectory(environment: environment, homeDirectory: homeDirectory)
            .appendingPathComponent("swift-sdks", isDirectory: true)
    }

    public init?(bundle: URL) {
        self.bundle = bundle
        if let version = try? Data(contentsOf: bundle.appendingPathComponent("darwin-sdk-version.txt")) {
            self.version = String(decoding: version, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else if ["darwin.xtoolsdk", "darwin.artifactbundle", "darwin.artifactbundle.tmp"].contains(bundle.lastPathComponent) {
            self.version = "develop"
        } else {
            return nil
        }

        if version == "develop" {
            self.flavor = .legacy
        } else if bundle.appendingPathComponent("Xcode.app").dirExists {
            self.flavor = .normal
        } else {
            self.flavor = .slim
        }
    }

    package static func prepareTemporaryBundle(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.xtoolHomeDirectory
    ) throws -> TemporaryBundle {
        let sdksDirectory = try swiftSDKsDirectory(environment: environment, homeDirectory: homeDirectory)
        try FileManager.default.createDirectory(at: sdksDirectory, withIntermediateDirectories: true)
        let bundle = sdksDirectory.appendingPathComponent("darwin.artifactbundle.tmp", isDirectory: true)
        if FileManager.default.fileExists(atPath: bundle.path) {
            try FileManager.default.removeItem(at: bundle)
        }
        return TemporaryBundle(url: bundle)
    }

    #if canImport(Subprocess)
    private static func addHostClangResourceDir(to sdk: URL) async throws {
        struct SwiftTargetInfo: Decodable {
            struct Paths: Decodable {
                let runtimeResourcePath: String
            }
            let paths: Paths
        }

        let process = try await Subprocess.run(
            .path(try await BuildSettings.swiftcURL()),
            arguments: ["-print-target-info"],
            output: .data(limit: .max)
        ).checkSuccess()
        let targetInfo = try JSONDecoder().decode(
            SwiftTargetInfo.self,
            from: process.standardOutput
        )
        let hostClangResources = URL(filePath: targetInfo.paths.runtimeResourcePath).appending(path: "clang")
        let hostInclude = hostClangResources.appending(path: "include")
        let sdkInclude = sdk.appending(path: "Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/clang/include")
        try await FileManager.default.copyItem(at: hostInclude, to: sdkInclude, preserveOwner: false)
    }
    #endif

    public static func current() throws -> DarwinSDK? {
        let bundle = try swiftSDKsDirectory().appendingPathComponent("darwin.artifactbundle", isDirectory: true)
        guard bundle.dirExists else { return nil }
        return DarwinSDK(bundle: bundle)
    }

    /// The version of the SDK for `platform` (e.g. `iPhoneOS`), such as "27.2".
    public func platformSDKVersion(platform: String) -> String? {
        let sdks = bundle.appendingPathComponent("Developer/Platforms/\(platform).platform/Developer/SDKs")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: sdks.path) else { return nil }
        // the versioned directory, e.g. iPhoneOS27.2.sdk (iPhoneOS.sdk may be a symlink to it)
        for name in names.sorted(by: >) where name.hasPrefix(platform) && name.hasSuffix(".sdk") {
            let settings = sdks.appendingPathComponent("\(name)/SDKSettings.json")
            if let data = try? Data(contentsOf: settings),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let version = json["Version"] as? String {
                return version
            }
            let version = name.dropFirst(platform.count).dropLast(".sdk".count)
            if !version.isEmpty, version.allSatisfy({ $0.isNumber || $0 == "." }) {
                return String(version)
            }
        }
        return nil
    }

    /// The `DT*` keys Xcode writes into every product's Info.plist, naming the SDK it was
    /// built with, e.g. `DTSDKName = iphoneos27.2`.
    public func infoPlistKeys(platform: String) -> [String: String] {
        guard let version = platformSDKVersion(platform: platform) else { return [:] }
        let name = platform.lowercased()
        var keys = [
            "DTPlatformName": name,
            "DTPlatformVersion": version,
            "DTSDKName": "\(name)\(version)",
        ]
        let sdks = bundle.appendingPathComponent("Developer/Platforms/\(platform).platform/Developer/SDKs")
        let systemVersion = ["\(platform)\(version).sdk", "\(platform).sdk"].lazy
            .map { sdks.appendingPathComponent("\($0)/System/Library/CoreServices/SystemVersion.plist") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        if let systemVersion, let data = try? Data(contentsOf: systemVersion),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let build = plist["ProductBuildVersion"] as? String {
            keys["DTSDKBuild"] = build
            keys["DTPlatformBuild"] = build
        }
        keys.merge(xcodeInfoPlistKeys()) { current, _ in current }
        return keys
    }

    /// Name of the file, at the root of an SDK bundle, holding the `DTXcode` and
    /// `DTXcodeBuild` keys of the Xcode it was made from.
    package static let xcodeInfoFileName = "xcode-info.plist"

    /// `DTXcode` (e.g. "2660") and `DTXcodeBuild` of the Xcode the SDK was made from.
    public func xcodeInfoPlistKeys() -> [String: String] {
        for file in [Self.xcodeInfoFileName, "Xcode.app/Contents/Info.plist"] {
            let url = bundle.appendingPathComponent(file)
            guard let data = try? Data(contentsOf: url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { continue }
            let keys = ["DTXcode", "DTXcodeBuild"].reduce(into: [String: String]()) { keys, key in
                keys[key] = plist[key] as? String
            }
            if !keys.isEmpty { return keys }
        }
        return [:]
    }

    public func remove() throws {
        try FileManager.default.removeItem(at: bundle)
        // A stored SDK's own folder (see DarwinSDKStore.swift).
        let folder = bundle.deletingLastPathComponent()
        if folder.deletingLastPathComponent().lastPathComponent == "xtool-darwin-sdks" {
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
