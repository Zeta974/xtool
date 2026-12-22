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
}
#endif
