import Foundation
import Testing
@testable import AssetKit

@Suite("Atlases")
struct AtlasesTests {
    @Test("Images are placed where Xcode 26.6 puts them (CatalogKeysProbe, atlas-scales)")
    func placement() {
        let sizes = [(31, 23), (28, 24), (25, 25), (22, 26), (19, 27), (16, 28), (13, 29), (10, 30)]
        let placement = AtlasPacker.place(sizes.map { AtlasPacker.Size(width: $0.0, height: $0.1) })
        #expect(placement.size == AtlasPacker.Size(width: 116, height: 82))
        let expected = [(2, 2), (2, 27), (35, 2), (62, 2), (2, 53), (86, 2), (86, 32), (104, 2)]
        #expect(placement.origins == expected.map { AtlasPacker.Point(x: $0.0, y: $0.1) })
    }

    @Test("An atlas repeats the images' edges and is named after what's in it")
    func atlas() throws {
        let layout = CARLayout(renditions: [Self.image("a", [10, 20, 30, 255]), Self.image("b", [40, 50, 60, 255])])
        let atlas = try #require(layout.renditions.first { $0.key.element == 9 })
        guard case .bitmap(let body) = atlas.rendition.body else {
            Issue.record("not a bitmap")
            return
        }
        #expect(body.renditionName == "ZZZZPackedAsset-1.1.0-gamut0")
        #expect(body.isOpaque)
        #expect((body.width, body.height) == (10, 6))
        // 'a' and 'b' are 2x2 and 2 pixels away from the bottom left corner; around them are
        // their edges and one free row or column on the left and at the bottom.
        let blue = stride(from: 0, to: body.pixelsBGRA.count, by: 4).map { body.pixelsBGRA[$0] }
        let filled = blue.filter { $0 != 0 }.count
        #expect(filled == 32)
        #expect(blue[40..<50].allSatisfy { $0 == 0 } == false)
        #expect(blue[50..<60].allSatisfy { $0 == 0 })
        let links = layout.renditions.compactMap(\.link)
        #expect(Set(links.map(\.x)) == [2, 6])
        #expect(links.allSatisfy { $0.y == 2 && $0.atlas == atlas.key })
    }

    @Test("Opaque and transparent images don't share an atlas, and one image alone needs none")
    func groups() {
        let layout = CARLayout(renditions: [
            Self.image("a", [10, 20, 30, 255]), Self.image("b", [40, 50, 60, 255]),
            Self.image("c", [10, 20, 30, 128]), Self.image("d", [40, 50, 60, 0]),
            Self.image("e", [10, 10, 10, 255]),
        ])
        let atlases = layout.renditions.filter { $0.key.element == 9 }
        #expect(atlases.map(\.rendition.name).sorted() == [
            "ZZZZPackedAsset-1.0.0-gamut0", "ZZZZPackedAsset-1.1.0-gamut0",
        ])
        #expect(Set(atlases.map(\.key.dimension1)) == [0, 1])
        #expect(layout.renditions.filter { $0.link == nil }.map(\.rendition.name).contains("e"))
        #expect(!layout.assets.contains { $0.name.hasPrefix("ZZZZ") })
    }

    @Test("Atlases of one group are numbered like files sorted by name")
    func numbers() throws {
        // Two of these images fill an atlas, so 24 of them make 12.
        let images = (0..<24).map { Self.image("i\($0)", [10, 20, 30, 255], size: 96) }
        let layout = CARLayout(renditions: images)
        let filled = Dictionary(grouping: layout.renditions.filter { $0.link != nil }) { $0.link!.atlas.dimension1 }
        #expect(filled.count == 12)
        #expect(filled.values.allSatisfy { $0.count == 2 })
        // The images are in the order of their identifiers: the eleventh atlas is number 2.
        let identifiers = layout.assets.map(\.identifier).sorted()
        #expect(Set(try #require(filled[2]).map(\.key.identifier)) == Set(identifiers[20..<22]))
        #expect(Set(try #require(filled[4]).map(\.key.identifier)) == Set(identifiers[4..<6]))
    }

    @Test("A P3 atlas has 16 bits per channel, even with ordinary images")
    func wideAtlas() throws {
        let images = ["a", "b"].map { name in
            var image = Self.image(name, [0, 0, 255, 255])
            image.gamut = .displayP3
            return image
        }
        let atlas = try #require(CARLayout(renditions: images).renditions.first { $0.key.element == 9 })
        guard case .bitmap(let body) = atlas.rendition.body else {
            Issue.record("not a bitmap")
            return
        }
        // The first image's repeated corner: red, as half floats.
        let start = (Int(body.width) + 1) * 8
        #expect(Array(try #require(body.widePixels)[start..<start + 8]) == [0x00, 0x3C, 0, 0, 0, 0, 0x00, 0x3C])
    }

    private static func image(_ name: String, _ color: [UInt8], size: Int = 2) -> Rendition {
        Rendition(
            name: name, idiom: .universal, scale: .x1, appearance: 0, gamut: .sRGB,
            body: .bitmap(BitmapBody(
                width: UInt32(size), height: UInt32(size),
                pixelsBGRA: Array([[UInt8]](repeating: color, count: size * size).joined()),
                colorSpaceID: 1, kind: .image, renditionName: "\(name).png"
            ))
        )
    }
}
