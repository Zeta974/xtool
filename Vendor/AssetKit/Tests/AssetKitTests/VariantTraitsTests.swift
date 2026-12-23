import Foundation
import Testing
@testable import AssetKit

/// The expected numbers are those of Xcode 26.6 (CatalogKeysProbe).
@Suite("Image variants")
struct VariantTraitsTests {
    private func imageSet(_ entries: String) throws -> LoadedImageSet {
        let json = #"{ "info": { "version": 1, "author": "xcode" }, "images": [\#(entries)] }"#
        let contents = try JSONDecoder().decode(ImageSetContents.self, from: Data(json.utf8))
        return LoadedImageSet(name: "I", directory: URL(fileURLWithPath: "/"), contents: contents)
    }

    @Test("Reads what an image is for")
    func traits() throws {
        let set = try imageSet("""
        { "idiom": "iphone", "locale": "fr", "language-direction": "right-to-left", "width-class": "compact",
          "height-class": "regular", "memory": "4GB", "graphics-feature-set": "apple5", "subtype": "retina4" }
        """)
        let (traits, unknown) = VariantTraits.parse(try #require(set.contents.images.first))
        #expect(unknown.isEmpty)
        #expect(traits.locale == "fr")
        #expect(traits.layoutDirection == 4)
        #expect(traits.widthClass == 1 && traits.heightClass == 2)
        #expect(traits.memory == 3 && traits.graphicsFeatureSet == 6)
        #expect(traits.subtype == 568)
    }

    @Test("Knows Xcode's numbers for devices", arguments: [
        ("memory", "3GB", 4), ("memory", "16GB", 16), ("graphics-feature-set", "apple3", 4),
        ("graphics-feature-set", "metal4v1", 5), ("subtype", "667h", 569), ("subtype", "2436h", 2436),
    ])
    func devices(key: String, value: String, number: UInt16) throws {
        let set = try imageSet(#"{ "idiom": "iphone", "\#(key)": "\#(value)" }"#)
        let (traits, unknown) = VariantTraits.parse(try #require(set.contents.images.first))
        #expect(unknown.isEmpty)
        #expect([traits.memory, traits.graphicsFeatureSet, traits.subtype].filter { $0 != 0 } == [number])
    }

    @Test("Leaves out an image for something unknown, and says so")
    func unknown() throws {
        let set = try imageSet(#"{ "idiom": "universal", "filename": "i.png", "memory": "512GB" }"#)
        let warnings = ImageRenderer.warnings(for: set)
        #expect(warnings.count == 1)
        #expect(warnings.first?.contains("512GB") == true)
    }

    @Test("Languages get their numbers from Xcode's formula")
    func locales() {
        #expect(LocalizationKeys.identifiers(for: ["fr", "de", "zh-Hans"]) == ["fr": 25626, "de": 4651, "zh-Hans": 44691])
    }

    @Test("Large values have small bits in BITMAPKEYS")
    func masks() {
        let keys = [RenditionKey(localization: 25626, subtype: 568), RenditionKey()]
        let data = BitmapKeys.descriptor(keys: keys, attributes: [.localization, .subtype])
        #expect([UInt8](data.suffix(8)) == [3, 0, 0, 0, 3, 0, 0, 0])
    }
}
