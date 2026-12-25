import Foundation
import Testing
@testable import AssetKit

@Suite("AppIconPlist")
struct AppIconPlistTests {
    private func emit(
        _ slots: [(idiom: String, size: String, scale: Int)],
        filenames: Bool = true,
        pixels: Int? = nil,
        targetDevices: Set<TargetDevice> = [],
        standaloneIcons: AppIconSelection.StandaloneIcons = .default
    ) throws -> AppIconPlistResult {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppIcon-\(UUID().uuidString).appiconset", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let images = try slots.enumerated().map { index, slot in
            let points = try #require(Double(slot.size.prefix { $0 != "x" }))
            let side = pixels ?? Int(points * Double(slot.scale))
            let image = try side == 1024 ? masterPNG() : solidPNG(size: side, rgba: (1, 2, 3, 255))
            try image.write(to: directory.appendingPathComponent("\(index).png"))
            let filename = filenames ? #", "filename": "\#(index).png""# : ""
            return #"{"idiom": "\#(slot.idiom)", "size": "\#(slot.size)", "scale": "\#(slot.scale)x"\#(filename)}"#
        }
        let json = #"{"images": [\#(images.joined(separator: ","))], "info": {"version": 1, "author": "xcode"}}"#
        let contents = try JSONDecoder().decode(AppIconContents.self, from: Data(json.utf8))
        return try AppIconPlistEmitter.emit(
            LoadedAppIcon(name: "MyIcon", directory: directory, contents: contents),
            targetDevices: targetDevices, standaloneIcons: standaloneIcons
        )
    }

    private func primaryIcon(_ result: AppIconPlistResult, _ key: String) -> [String: any Sendable]? {
        (result.infoPlistAdditions[key] as? [String: any Sendable])?["CFBundlePrimaryIcon"] as? [String: any Sendable]
    }

    // Expected values from CatalogKeysProbe's key-sized catalogs (Xcode 26.6).
    @Test("Icons with one image per size are listed like Xcode's")
    func sizedIcon() throws {
        let result = try emit([
            ("iphone", "20x20", 2), ("iphone", "60x60", 2), ("iphone", "60x60", 3),
            ("ipad", "20x20", 1), ("ipad", "76x76", 2), ("ipad", "83.5x83.5", 2), ("ios-marketing", "1024x1024", 1),
        ], targetDevices: [.iphone])

        #expect(Set(result.infoPlistAdditions.keys) == ["CFBundleIcons", "CFBundleIcons~ipad"])
        let phone = primaryIcon(result, "CFBundleIcons"), pad = primaryIcon(result, "CFBundleIcons~ipad")
        #expect(phone?["CFBundleIconName"] as? String == "MyIcon")
        #expect(phone?["CFBundleIconFiles"] as? [String] == ["MyIcon60x60"])
        #expect(pad?["CFBundleIconName"] as? String == "MyIcon")
        #expect(pad?["CFBundleIconFiles"] as? [String] == ["MyIcon60x60", "MyIcon76x76"])
        #expect(result.looseFiles.map(\.name) == ["MyIcon60x60@2x.png", "MyIcon76x76@2x~ipad.png"])

        // The icon index is the size's position among all sizes: 20, 60, 76, 83.5, 90, 1024.
        #expect(result.iconFiles.map(\.iconIndex) == [1, 2, 2, 1, 3, 4, 6, 5])
        let tall = try #require(result.iconFiles.last)
        #expect(tall.subtype == 1792 && tall.scale == 2 && tall.sourceName == "2.png")
        let sizes = Dictionary(uniqueKeysWithValues: result.multiSized.map {
            ("\($0.idiom.rawValue)-\($0.subtype)", $0.sizes.map { [Int($0.width), Int($0.index)] })
        })
        #expect(sizes == [
            "iphone-0": [[20, 1], [60, 2]], "iphone-1792": [[90, 5]],
            "ipad-0": [[20, 1], [76, 3], [83, 4]], "ios-marketing-0": [[1024, 6]],
        ])
    }

    @Test("An icon set without iPad images has no iPad files")
    func sizedIconForIPhone() throws {
        let result = try emit([("iphone", "60x60", 2), ("ios-marketing", "1024x1024", 1)])
        let pad = primaryIcon(result, "CFBundleIcons~ipad")
        #expect(pad?["CFBundleIconName"] as? String == "MyIcon")
        #expect(pad?["CFBundleIconFiles"] == nil)
        #expect(result.looseFiles.map(\.name) == ["MyIcon60x60@2x.png"])
        #expect(result.multiSized.allSatisfy { $0.subtype == 0 })
    }

    @Test("An app only for iPhone, without iPad images, has no iPad keys")
    func sizedIconForIPhoneOnly() throws {
        let result = try emit([("iphone", "60x60", 2)], targetDevices: [.iphone])
        #expect(Set(result.infoPlistAdditions.keys) == ["CFBundleIcons"])
    }

    // CatalogKeysProbe's icon-loose-all-sized.
    @Test("All sizes but the store's can be written next to the car")
    func allStandaloneIcons() throws {
        let result = try emit([
            ("iphone", "20x20", 2), ("iphone", "60x60", 2), ("iphone", "60x60", 3), ("ipad", "20x20", 1),
            ("ipad", "83.5x83.5", 2), ("ios-marketing", "1024x1024", 1),
        ], standaloneIcons: .all)
        #expect(Set(result.looseFiles.map(\.name)) == [
            "MyIcon20x20@2x.png", "MyIcon60x60@2x.png", "MyIcon60x60@3x.png",
            "MyIcon20x20~ipad.png", "MyIcon83.5x83.5@2x~ipad.png",
        ])
        let phone = primaryIcon(result, "CFBundleIcons"), pad = primaryIcon(result, "CFBundleIcons~ipad")
        #expect(phone?["CFBundleIconFiles"] as? [String] == ["MyIcon20x20", "MyIcon60x60"])
        #expect(pad?["CFBundleIconFiles"] as? [String] == ["MyIcon20x20", "MyIcon60x60", "MyIcon83.5x83.5"])
    }

    // CatalogKeysProbe's icon-single-and-sized.
    @Test("A universal image next to sized ones is stored for each device")
    func universalImage() throws {
        let result = try emit([("iphone", "60x60", 2), ("universal", "1024x1024", 1)])
        #expect(result.iconFiles.map(\.idiom) == [.iphone, .iphone, .ipad])
        #expect(result.iconFiles.map(\.iconIndex) == [1, 2, 2])
    }

    // CatalogKeysProbe's icon-universal-loose-all and icon-universal-phone-only.
    @Test("An icon with all sizes for every device")
    func allSizes() throws {
        let slots = [("universal", "20x20", 2), ("universal", "60x60", 2), ("universal", "76x76", 2)]
        let all = try emit(slots, standaloneIcons: .all)
        #expect(Set(all.looseFiles.map(\.name)) == [
            "MyIcon20x20@2x.png", "MyIcon60x60@2x.png", "MyIcon76x76@2x.png", "MyIcon76x76@2x~ipad.png",
        ])
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            #expect(primaryIcon(all, key)?["CFBundleIconFiles"] as? [String] == [
                "MyIcon20x20", "MyIcon60x60", "MyIcon76x76",
            ])
        }

        let phone = try emit(slots, targetDevices: [.iphone])
        #expect(phone.looseFiles.map(\.name) == ["MyIcon60x60@2x.png", "MyIcon76x76@2x~ipad.png"])
        let pad = primaryIcon(phone, "CFBundleIcons~ipad")
        #expect(pad?["CFBundleIconName"] == nil)
        #expect(pad?["CFBundleIconFiles"] as? [String] == ["MyIcon60x60", "MyIcon76x76"])
        #expect(phone.iconFiles.allSatisfy { $0.idiom == .iphone })
    }

    @Test("Images of another size than their slot, or in a taken slot, are left out with a warning")
    func unusableImages() throws {
        let wrong = try emit([("iphone", "60x60", 2)], pixels: 100)
        #expect(wrong.iconFiles.isEmpty)
        #expect(wrong.warnings.first == "MyIcon.appiconset/0.png is 100x100 but should be 120x120.")
        let twice = try emit([("iphone", "60x60", 2), ("iphone", "60x60", 2)])
        #expect(twice.iconFiles.map(\.sourceName) == ["0.png"])
        #expect(twice.warnings.count == 1)
        #expect(try emit([("ipad", "57x57", 1)]).iconFiles.isEmpty)
    }

    @Test("Empty slots are skipped")
    func emptySlots() throws {
        let result = try emit([("iphone", "60x60", 2)], filenames: false)
        #expect(result.iconFiles.isEmpty && result.infoPlistAdditions.isEmpty)
        #expect(result.warnings.count == 1)
    }
}
