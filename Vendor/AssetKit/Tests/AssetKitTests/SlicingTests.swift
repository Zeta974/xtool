import Foundation
import Testing
@testable import AssetKit

/// Resizable images (Slices) and alignment insets against actool (Xcode 26.6,
/// AssetKindsProbe reference xcode-ref-assetkindsprobe-67778ebe74f8-xcode26.6). Every
/// sliced rendition there matches AssetKit's in size, layout, TVL 1001/1003 and pixels.
@Suite("Slicing")
struct SlicingTests {
    private func resizing(_ json: String) throws -> ImageSetContents.Resizing {
        try JSONDecoder().decode(ImageSetContents.Resizing.self, from: Data(json.utf8))
    }

    /// A `width` x `height` image whose pixel (x, y) is B=x, G=y.
    private func gradient(width: Int, height: Int) -> [UInt8] {
        var out: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width { out += [UInt8(x), UInt8(y), 0, 255] }
        }
        return out
    }

    private func rects(_ list: [(UInt32, UInt32, UInt32, UInt32)]) -> [Slicing.Rect] {
        list.map { Slicing.Rect(x: $0.0, y: $0.1, width: $0.2, height: $0.3) }
    }

    @Test("9-part tile: layout 30, nine rects from the top row, y from the bottom")
    func ninePartTile() throws {
        let r = try resizing("""
        { "mode": "9-part", "cap-insets": { "top": 6, "left": 6, "bottom": 6, "right": 6 },
          "center": { "mode": "tile", "width": 4, "height": 4 } }
        """)
        let out = try #require(Slicing.apply(r, width: 20, height: 20, pixels: gradient(width: 20, height: 20)))
        #expect(out.width == 16 && out.height == 16)
        #expect(out.slicing.layout == 30)
        #expect(out.slicing.rects == rects([
            (0, 10, 6, 6), (6, 10, 4, 6), (10, 10, 6, 6),
            (0, 6, 6, 4), (6, 6, 4, 4), (10, 6, 6, 4),
            (0, 0, 6, 6), (6, 0, 4, 6), (10, 0, 6, 6),
        ]))
        // Kept columns: 0..<10 (caps + center right after them), then 14..<20.
        let firstRow = stride(from: 0, to: 16 * 4, by: 4).map { out.pixels[$0] }
        #expect(firstRow == Array(0..<10) + Array(14..<20))
        let firstColumn = stride(from: 0, to: 16 * 16 * 4, by: 16 * 4).map { out.pixels[$0 + 1] }
        #expect(firstColumn == Array(0..<10) + Array(14..<20))
    }

    @Test("9-part stretch: layout 31")
    func ninePartStretch() throws {
        let r = try resizing("""
        { "mode": "9-part", "cap-insets": { "top": 5, "left": 5, "bottom": 5, "right": 5 },
          "center": { "mode": "stretch", "width": 3, "height": 3 } }
        """)
        let out = try #require(Slicing.apply(r, width: 13, height: 13, pixels: gradient(width: 13, height: 13)))
        #expect(out.width == 13 && out.height == 13 && out.slicing.layout == 31)
    }

    @Test("3-part horizontal stretch: layout 21, three rects of full height")
    func threePartHorizontal() throws {
        let r = try resizing("""
        { "mode": "3-part-horizontal", "cap-insets": { "left": 8, "right": 5 },
          "center": { "mode": "stretch", "width": 1 } }
        """)
        let out = try #require(Slicing.apply(r, width: 20, height: 12, pixels: gradient(width: 20, height: 12)))
        #expect(out.width == 14 && out.height == 12 && out.slicing.layout == 21)
        #expect(out.slicing.rects == rects([(0, 0, 8, 12), (8, 0, 1, 12), (9, 0, 5, 12)]))
    }

    @Test("3-part vertical tile: layout 23, insets in pixels of each scale")
    func threePartVertical() throws {
        let r = try resizing("""
        { "mode": "3-part-vertical", "cap-insets": { "bottom": 5, "top": 8 },
          "center": { "mode": "tile", "height": 2 } }
        """)
        let out = try #require(Slicing.apply(r, width: 24, height: 20, pixels: gradient(width: 24, height: 20)))
        #expect(out.width == 24 && out.height == 15 && out.slicing.layout == 23)
        #expect(out.slicing.rects == rects([(0, 7, 24, 8), (0, 5, 24, 2), (0, 0, 24, 5)]))
    }

    @Test("Insets that don't fit leave the image alone")
    func tooLarge() throws {
        let r = try resizing(#"{ "mode": "9-part", "cap-insets": { "left": 8, "right": 8 } }"#)
        #expect(Slicing.apply(r, width: 10, height: 10, pixels: gradient(width: 10, height: 10)) == nil)
    }

    @Test("CSI: slices in TVL 1001, alignment insets in TVL 1003, layout in the header")
    func csiBytes() throws {
        let r = try resizing("""
        { "mode": "9-part", "cap-insets": { "bottom": 4, "left": 7, "right": 3, "top": 5 },
          "center": { "mode": "stretch", "width": 2, "height": 3 } }
        """)
        let sliced = try #require(Slicing.apply(r, width: 12, height: 12, pixels: gradient(width: 12, height: 12)))
        var body = BitmapBody(
            width: sliced.width, height: sliced.height, pixelsBGRA: sliced.pixels,
            colorSpaceID: 1, kind: .image, renditionName: "ninepartalign@2x.png"
        )
        body.slicing = sliced.slicing
        body.alignment = AlignmentInsets(ImageSetContents.Insets(top: 3, bottom: 1, left: 2, right: 0))
        let data = CSIWriter.bitmap(name: "NinePartAlign", body: body, scaleFactor: 200)
        let layout = data.subdata(in: 36..<38).withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) }
        #expect(layout == 31)
        let tvl = data.subdata(in: 184..<data.count)
        let expected1001 = tlv(1001, [
            9, 0, 7, 7, 5, 7, 7, 2, 5, 9, 7, 3, 5,
            0, 4, 7, 3, 7, 4, 2, 3, 9, 4, 3, 3,
            0, 0, 7, 4, 7, 0, 2, 4, 9, 0, 3, 4,
        ])
        #expect(tvl.starts(with: expected1001))
        #expect(tvl.dropFirst(expected1001.count).starts(with: tlv(1003, [1, 2, 3, 0, 1, 10, 8])))
    }

    private func tlv(_ type: UInt32, _ values: [UInt32]) -> Data {
        var out = Data()
        for v in [type, UInt32(values.count * 4)] + values {
            withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) }
        }
        return out
    }
}
