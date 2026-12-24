import Foundation
import Testing
@testable import AssetKit

/// `Fixtures/IconVariants.xcassets` holds IconVariantsProbe's icons: AppIcon and IconStar with
/// dark and tinted versions, IconPlain without. `Fixtures/Reference/IconVariants.car` is what
/// Xcode 26.6 made of them, with IconStar and IconPlain as alternate icons.
@Suite("Dark, tinted and alternate app icons")
struct AppIconVariantsTests {
    @Test("Icons are stored with the same bytes as actool's")
    func matchesXcode() async throws {
        let fixtures = try #require(Bundle.module.resourceURL).appendingPathComponent("Fixtures")
        let result = try await compiler(AppIconSelection(primary: "AppIcon", alternates: ["IconStar", "IconPlain"]))
            .compile(catalog: fixtures.appendingPathComponent("IconVariants.xcassets"))
        #expect(result.warnings.isEmpty)

        let expected = try Data(contentsOf: fixtures.appendingPathComponent("Reference/IconVariants.car"))
        // 2 devices x (3 + 3 + 1 images, and the list of sizes of each icon)
        #expect(renditions(in: expected).values.reduce(0, +) == 20)
        #expect(renditions(in: try #require(result.carData)) == renditions(in: expected))
        #expect(result.carData?.range(of: Data("ISAppearanceTintable".utf8)) != nil)

        let bundle = try #require(result.appIconBundle)
        #expect(bundle.primaryIconName == "AppIcon")
        // Alternate icons have no loose PNGs.
        #expect(bundle.looseFiles.map(\.name) == ["AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png"])
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            let icons = try #require(bundle.infoPlistAdditions[key] as? [String: any Sendable])
            #expect(Set(icons.keys) == ["CFBundlePrimaryIcon", "CFBundleAlternateIcons"])
            let alternates = icons["CFBundleAlternateIcons"] as? [String: [String: any Sendable]]
            #expect(alternates?.mapValues { $0 as? [String: String] } == [
                "IconStar": ["CFBundleIconName": "IconStar"], "IconPlain": ["CFBundleIconName": "IconPlain"],
            ])
        }
    }

    @Test("Only the chosen icon sets are alternate icons")
    func selection() {
        #expect(!AppIconSelection(primary: "AppIcon").isAlternate("Other"))
        #expect(AppIconSelection(primary: "AppIcon", alternates: ["Other"]).isAlternate("Other"))
        #expect(AppIconSelection(primary: "AppIcon", includesAll: true).isAlternate("Other"))
        #expect(!AppIconSelection(primary: "AppIcon", alternates: ["AppIcon"], includesAll: true).isAlternate("AppIcon"))
    }

    @Test("Loose PNGs follow --standalone-icon-behavior", arguments: [
        (AppIconSelection.StandaloneIcons.none, [], nil, nil),
        (.all, ["AppIcon1024x1024.png", "AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png"],
         ["AppIcon1024x1024", "AppIcon60x60"], ["AppIcon1024x1024", "AppIcon76x76"]),
    ] as [(AppIconSelection.StandaloneIcons, [String], [String]?, [String]?)])
    func standaloneIcons(
        behavior: AppIconSelection.StandaloneIcons, files: [String], phone: [String]?, pad: [String]?
    ) throws {
        // actool only writes the 1024 pixel image for an icon with dark or tinted versions.
        let icon = try plainIcon(entries: """
        , { "appearances": [{ "appearance": "luminosity", "value": "tinted" }],
            "filename": "icon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024" }
        """)
        defer { try? FileManager.default.removeItem(at: icon.directory) }
        let result = try AppIconPlistEmitter.emit(icon, standaloneIcons: behavior)
        #expect(Set(result.looseFiles.map(\.name)) == Set(files))
        for (key, expected) in [("CFBundleIcons", phone), ("CFBundleIcons~ipad", pad)] {
            let icons = result.infoPlistAdditions[key] as? [String: any Sendable]
            let primary = icons?["CFBundlePrimaryIcon"] as? [String: any Sendable]
            #expect(primary?["CFBundleIconName"] as? String == "AppIcon")
            #expect(primary?["CFBundleIconFiles"] as? [String] == expected)
        }
    }

    @Test("A dark version that can't be read is left out with a warning")
    func unreadableVariant() throws {
        let icon = try plainIcon(entries: """
        , { "appearances": [{ "appearance": "luminosity", "value": "dark" }],
            "filename": "dark.png", "idiom": "universal", "platform": "ios", "size": "1024x1024" }
        """)
        defer { try? FileManager.default.removeItem(at: icon.directory) }
        let result = try AppIconPlistEmitter.emit(icon, targetDevices: [.iphone], standaloneIcons: .none)
        #expect(result.iconFiles.map(\.appearance) == [0])
        #expect(result.warnings.count == 1)
        #expect(result.warnings.first?.contains("dark.png") == true)
    }

    private func compiler(_ icons: AppIconSelection) -> XCAssetCompiler {
        XCAssetCompiler(deploymentTarget: "18.0", targetDevices: [.iphone, .ipad], appIcons: icons)
    }

    /// An icon made of the fixture's smallest image, plus `entries`.
    private func plainIcon(entries: String) throws -> LoadedAppIcon {
        let source = try #require(Bundle.module.resourceURL)
            .appendingPathComponent("Fixtures/IconVariants.xcassets/AppIcon.appiconset/tinted.png")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Icon-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: directory.appendingPathComponent("icon.png"))
        let contents = try JSONDecoder().decode(AppIconContents.self, from: Data("""
        { "images": [
            { "filename": "icon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024" }\(entries)
          ], "info": { "author": "xcode", "version": 1 } }
        """.utf8))
        return LoadedAppIcon(name: "AppIcon", directory: directory, contents: contents)
    }

    /// The car's images, each with its header and metadata, in no particular order.
    private func renditions(in car: Data) -> [Data: Int] {
        let bytes = [UInt8](car)
        func u32(_ offset: Int) -> Int {
            (0..<4).reduce(0) { $0 | Int(bytes[offset + $1]) << ($1 * 8) }
        }
        var found: [Data: Int] = [:]
        var search = car.startIndex..<car.endIndex
        while let start = car.range(of: Data("ISTC".utf8), in: search)?.lowerBound {
            let end = start + 184 + u32(start + 168) + u32(start + 180)
            found[Data(bytes[start..<end]), default: 0] += 1
            search = end..<car.endIndex
        }
        return found
    }
}
