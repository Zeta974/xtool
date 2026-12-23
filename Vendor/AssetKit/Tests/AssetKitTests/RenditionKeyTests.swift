import Foundation
import Testing
@testable import AssetKit

@Suite("RenditionKey")
struct RenditionKeyTests {
    private let allButSymbols: [AttributeID] = [
        .appearance, .localization, .scale, .idiom, .subtype, .dimension2, .displayGamut, .identifier, .element, .part,
    ]

    @Test("The key format lists an attribute when a key has a value for it, like actool 26.6", arguments: [
        ([RenditionKey(scale: 1)], [12, 15, 16, 17, 1, 2, 10]),
        ([RenditionKey(scale: 1), RenditionKey(appearance: 1, dimension2: 2)], [7, 12, 15, 16, 9, 17, 1, 2, 10]),
        ([RenditionKey(appearance: 1, displayGamut: 1)], [7, 12, 15, 16, 24, 17, 1, 2, 10]),
    ] as [([RenditionKey], [UInt32])])
    func keyFormats(keys: [RenditionKey], expected: [UInt32]) {
        #expect(keyFormat(for: keys).map(\.rawValue) == expected)
    }

    @Test("Encodes as little-endian UInt16 tuples in KEYFORMAT order")
    func bytewiseLayout() {
        let key = RenditionKey(
            appearance: 0x0201,
            localization: 0x0403,
            scale: 0x0605,
            idiom: 0x0807,
            subtype: 0x0a09,
            dimension2: 0x0c0b,
            displayGamut: 0x0e0d,
            identifier: 0x100f,
            element: 0x1211,
            part: 0x1413
        )
        let bytes = [UInt8](key.encode(attributes: allButSymbols))
        #expect(bytes == [
            0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
            0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f, 0x10,
            0x11, 0x12, 0x13, 0x14,
        ])
    }

    @Test("Sort order is lexicographic by byte, matching BOM tree binary search")
    func sortOrder() {
        // First differing byte determines the order. Scale lives at bytes 4-5;
        // with appearance/localization both zero, scale orders ascending.
        let scale2 = RenditionKey(scale: 2, idiom: 1).encode(attributes: allButSymbols)
        let scale3 = RenditionKey(scale: 3, idiom: 1).encode(attributes: allButSymbols)
        #expect(BOMTree.byteCompare(scale2, scale3) < 0)
        // Idiom is at bytes 6-7, so it only breaks ties when earlier slots match.
        let idiom1 = RenditionKey(scale: 2, idiom: 1).encode(attributes: allButSymbols)
        let idiom2 = RenditionKey(scale: 2, idiom: 2).encode(attributes: allButSymbols)
        #expect(BOMTree.byteCompare(idiom1, idiom2) < 0)
        // Appearance is the highest-priority slot.
        let appAny = RenditionKey(appearance: 0, scale: 3).encode(attributes: allButSymbols)
        let appDark = RenditionKey(appearance: 1, scale: 0).encode(attributes: allButSymbols)
        #expect(BOMTree.byteCompare(appAny, appDark) < 0)
    }

    @Test("Preserved-source SVG rendition keys land at part=42, scale=1 (matches reference)")
    func preservedSourceSVGKey() {
        let rendition = Rendition(
            name: "Svg",
            idiom: .universal,
            scale: .x1,
            appearance: 0,
            gamut: nil,
            body: .preservedSource(PreservedSourceBody(
                format: .svg,
                sourceData: Data("<svg/>".utf8),
                renditionName: "Svg.svg"
            ))
        )
        let key = RenditionKey(rendition: rendition)
        // Reference Assets.car: SVG vector source rendition sits under
        // (scale=1, element=85, part=42). Drifting either value here orphans
        // the rendition from CoreUI's lookup tree — silently, because the
        // CSI bytes still parse cleanly.
        #expect(key.scale == 1)
        #expect(key.element == 85)
        #expect(key.part == 42)
        #expect(key.dimension2 == 0)
    }

    @Test("Preserved-source JPG rendition keys land at part=181, scale matches @Nx (matches reference)")
    func preservedSourceJPGKey() {
        let rendition = Rendition(
            name: "Jpg",
            idiom: .universal,
            scale: .x2,
            appearance: 0,
            gamut: nil,
            body: .preservedSource(PreservedSourceBody(
                format: .jpeg(width: 120, height: 120),
                sourceData: Data([0xFF, 0xD8]),
                renditionName: "Jpg@2x.jpg"
            ))
        )
        let key = RenditionKey(rendition: rendition)
        // Reference Assets.car: JPG renditions share the generic-image
        // category with PNGs — same element/part as a PNG imageset entry.
        // Only the CSI body encoding differs.
        #expect(key.scale == 2)
        #expect(key.element == 85)
        #expect(key.part == 181)
        #expect(key.dimension2 == 0)
    }

    @Test("Only a declared display-P3 gamut sets the displayGamut attribute")
    func displayGamutKey() throws {
        let json = """
        {
          "info": { "version": 1, "author": "xcode" },
          "colors": [
            { "idiom": "universal", "color": { "color-space": "display-p3", "components": { "red": "1.0", "green": "0.0", "blue": "0.0", "alpha": "1.0" } } },
            { "idiom": "universal", "display-gamut": "sRGB", "color": { "color-space": "srgb", "components": { "red": "1.0", "green": "0.0", "blue": "0.0", "alpha": "1.0" } } },
            { "idiom": "universal", "display-gamut": "display-P3", "color": { "color-space": "display-p3", "components": { "red": "0.0", "green": "1.0", "blue": "0.0", "alpha": "1.0" } } }
          ]
        }
        """
        let contents = try JSONDecoder().decode(ColorSetContents.self, from: Data(json.utf8))
        let set = LoadedColorSet(name: "Gamut", directory: URL(fileURLWithPath: "/"), contents: contents)
        let keys = try ColorRenderer.renditions(for: set).map(RenditionKey.init(rendition:))
        #expect(keys.map(\.displayGamut) == [0, 0, 1])
    }

    @Test("nameHash is stable across calls for the same name")
    func nameHashStable() {
        // CoreUI only requires the identifier to match across our own FACETKEYS
        // and RENDITIONS trees in the same .car; the exact algorithm doesn't
        // need to match actool. We use CRC32-IEEE so the value is reproducible.
        let a = FacetKeys.nameHash("AppIcon")
        let b = FacetKeys.nameHash("AppIcon")
        #expect(a == b)
        #expect(FacetKeys.nameHash("AppIcon") != FacetKeys.nameHash("Accent"))
    }
}
