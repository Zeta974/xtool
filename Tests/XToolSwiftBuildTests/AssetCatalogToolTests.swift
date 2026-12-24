#if !os(macOS)
import Foundation
import Testing
import XEmulatedTools
@testable import XToolSwiftBuild

struct AssetCatalogToolTests {
    /// Files and Info.plist keys as in Xcode's builds of Convoy (iPhone only) and
    /// AppIconProbe (iPhone and iPad): only the icon name under `~ipad` depends on the devices.
    @Test(arguments: [["iphone"], ["iphone", "ipad"]])
    func actoolCompilesTheAppIconForTheTargetDevices(devices: [String]) async throws {
        let catalog = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "XToolTests/Fixtures/AppIconProbe/Probe/Assets.xcassets/AppIcon.appiconset")
        let root = FileManager.default.temporaryDirectory.appending(path: "actool-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let output = root.appending(path: "out")
        let assets = root.appending(path: "Assets.xcassets")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: catalog, to: assets.appending(path: "AppIcon.appiconset"))
        let plist = root.appending(path: "partial.plist")

        let result = try await AssetCatalogTool().execute(
            commandLine: [
                "actool", assets.path, "--compile", output.path, "--app-icon", "AppIcon",
                "--output-partial-info-plist", plist.path,
                "--minimum-deployment-target", "26.0", "--platform", "iphoneos",
            ] + devices.flatMap { ["--target-device", $0] },
            workingDirectory: root.path,
            environment: [:]
        )
        guard case let .result(.exit(code), stdout, _) = result else {
            Issue.record("actool didn't finish")
            return
        }
        #expect(code == 0, "\(String(decoding: stdout, as: UTF8.self))")
        let written = try FileManager.default.contentsOfDirectory(atPath: output.path)
        #expect(Set(written) == ["Assets.car", "AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png"])
        let info = try #require(
            PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any]
        )
        #expect(Set(info.keys) == ["CFBundleIcons", "CFBundleIcons~ipad"])
        let phone = (info["CFBundleIcons"] as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any]
        #expect(phone?["CFBundleIconFiles"] as? [String] == ["AppIcon60x60"])
        #expect(phone?["CFBundleIconName"] as? String == "AppIcon")
        let pad = (info["CFBundleIcons~ipad"] as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any]
        #expect(pad?["CFBundleIconFiles"] as? [String] == ["AppIcon60x60", "AppIcon76x76"])
        #expect(pad?["CFBundleIconName"] as? String == (devices.contains("ipad") ? "AppIcon" : nil))
    }

    /// SwiftBuild's flags for alternate icons reach the compiler.
    @Test(arguments: [["--include-all-app-icons"], ["--alternate-app-icon", "IconStar", "--alternate-app-icon", "IconPlain"]])
    func actoolCompilesAlternateIcons(options: [String]) async throws {
        let catalog = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "XToolTests/Fixtures/IconVariantsProbe/Probe/Assets.xcassets")
        let root = FileManager.default.temporaryDirectory.appending(path: "actool-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let plist = root.appending(path: "partial.plist")
        let result = try await AssetCatalogTool().execute(
            commandLine: [
                "actool", catalog.path, "--compile", root.appending(path: "out").path, "--app-icon", "AppIcon",
                "--output-partial-info-plist", plist.path, "--standalone-icon-behavior", "none",
                "--minimum-deployment-target", "18.0", "--platform", "iphoneos", "--target-device", "iphone",
            ] + options,
            workingDirectory: FileManager.default.temporaryDirectory.path,
            environment: [:]
        )
        guard case let .result(.exit(code), stdout, _) = result else {
            Issue.record("actool didn't finish")
            return
        }
        #expect(code == 0, "\(String(decoding: stdout, as: UTF8.self))")
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "out").path) == ["Assets.car"])
        let info = try #require(
            PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any]
        )
        let icons = try #require(info["CFBundleIcons"] as? [String: Any])
        #expect((icons["CFBundleAlternateIcons"] as? [String: Any])?.keys.sorted() == ["IconPlain", "IconStar"])
    }

    /// The Swift, Objective-C and index files SwiftBuild asks actool for before compiling
    /// (`Image(.logo)`). AssetKit's own tests compare the texts with Xcode's.
    @Test func actoolWritesNamesForAssets() async throws {
        let catalog = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "XToolTests/Fixtures/AssetNamesProbe/Probe/Assets.xcassets")
        let root = FileManager.default.temporaryDirectory.appending(path: "actool-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        func generate(_ arguments: [String]) async throws -> (swift: String, header: String) {
            let result = try await AssetCatalogTool().execute(
                commandLine: [
                    "actool", catalog.path, "--output-format", "human-readable-text",
                    "--bundle-identifier", "com.example.Hello", "--platform", "iphoneos",
                    "--target-device", "iphone",
                    "--generate-swift-asset-symbols", "Names.swift", "--generate-objc-asset-symbols", "Names.h",
                    "--generate-asset-symbol-index", "Names-Index.plist",
                ] + arguments,
                workingDirectory: root.path,
                environment: [:]
            )
            guard case let .result(.exit(code), stdout, _) = result else { throw CancellationError() }
            #expect(code == 0, "\(String(decoding: stdout, as: UTF8.self))")
            #expect(FileManager.default.fileExists(atPath: root.appending(path: "Names-Index.plist").path))
            return (
                try String(contentsOf: root.appending(path: "Names.swift"), encoding: .utf8),
                try String(contentsOf: root.appending(path: "Names.h"), encoding: .utf8)
            )
        }

        let names = try await generate([
            "--minimum-deployment-target", "17.0", "--generate-swift-asset-symbol-extensions", "NO",
            "--generate-asset-symbol-framework-support", "SwiftUI",
        ])
        #expect(names.swift.contains("static let abcDef = DeveloperToolsSupport.ImageResource(name: \"ABCDef\""))
        #expect(!names.swift.contains("Symbol Extensions"))
        #expect(names.header.contains("ACBundleID AC_SWIFT_PRIVATE = @\"com.example.Hello\""))
        // actool adds the extensions unless told not to.
        #expect(try await generate(["--minimum-deployment-target", "17.0"]).swift.contains("Symbol Extensions"))
        // Below iOS 17 without backwards deployment there is nothing to name.
        #expect(try await generate([
            "--minimum-deployment-target", "16.0", "--generate-asset-symbol-backwards-deployment-support", "NO",
        ]).swift.isEmpty)
    }
}
#endif
