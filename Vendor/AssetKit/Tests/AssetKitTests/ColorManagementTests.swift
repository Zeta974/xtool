import Foundation
import Testing
@testable import AssetKit

/// PNGs with color information are converted to sRGB like actool. Expected values are
/// the pixels Xcode 26.6 stored for the same files (ColorProbe reference
/// xcode-ref-colorprobe-d99f5c54dfb2-xcode26.6, decoded from its packed images).
/// Each fixture is 32x32: one color on the left half, another on the right.
@Suite("Color management")
struct ColorManagementTests {
    static let cases: [(file: String, left: [UInt8], right: [UInt8])] = [
        // Display P3 profile: P3 red is clipped, P3 (0, 200, 0) is sRGB (0, 204, 0). BGRA.
        ("p3.png", [0, 0, 255, 255], [0, 204, 0, 255]),
        // Adobe RGB (gamma 563/256 curv): (0, 200, 0) is sRGB (0, 201, 0).
        ("adobe.png", [0, 0, 255, 255], [0, 201, 0, 255]),
        // gAMA 0.55556 (gamma 1.8): gray 128 is sRGB 146.
        ("gamma.png", [0, 0, 255, 255], [146, 146, 146, 255]),
        // Gray gamma 2.2 ICC profile: 64 and 192 are 62 and 193.
        ("grayicc.png", [62, 62, 62, 255], [193, 193, 193, 255]),
    ]

    @Test("Converted to sRGB like actool", arguments: cases.indices)
    func convertsLikeActool(index: Int) throws {
        let item = Self.cases[index]
        let url = try #require(Bundle.module.url(forResource: "Fixtures/ColorManaged/" + item.file, withExtension: nil))
        let (width, height, pixels) = try PNGSource.decodeBGRA(try Data(contentsOf: url))
        for y in 0..<Int(height) {
            for x in 0..<Int(width) {
                let o = (y * Int(width) + x) * 4
                #expect(Array(pixels[o..<o + 4]) == (x < 16 ? item.left : item.right), "\(item.file) at \(x),\(y)")
            }
        }
    }

    @Test("Untagged and sRGB-chunk PNGs are left alone")
    func sRGBIsUntouched() {
        #expect(SourceColor(iccProfile: nil, gamma: nil, hasSRGBChunk: false).isSRGB)
        #expect(SourceColor(iccProfile: nil, gamma: 0.45455, hasSRGBChunk: false).isSRGB)
        #expect(SourceColor(iccProfile: nil, gamma: 0.55556, hasSRGBChunk: true).isSRGB)
    }

    /// Colors of the AppIconProbe Display P3 icon and what Xcode 26.6 stored for them:
    /// the 8-bit sRGB copy and the bits of the half floats in the 16-bit one.
    private static let wideCases: [(source: [UInt16], bytes: [UInt8], halves: [UInt16])] = [
        ([215, 119, 55], [230, 113, 31], [15158, 14096, 12252]),
        ([27, 5, 86], [30, 3, 90], [12184, 8832, 13731]),
        ([57, 227, 68], [0, 231, 8], [46633, 15166, 10248]),
        ([134, 111, 30], [138, 110, 0], [14424, 14053, 43224]),
        ([114, 243, 80], [14, 247, 32], [11016, 15292, 12290]),
    ]

    @Test("Display P3 becomes extended sRGB with Xcode's rounding", arguments: wideCases.indices)
    func displayP3(index: Int) throws {
        let item = Self.wideCases[index]
        let matrix = [[0.51512, 0.29198, 0.1571], [0.2412, 0.69225, 0.06657], [-0.00105, 0.04189, 0.78407]]
        var tag = Data("para".utf8) + Data([0, 0, 0, 0, 0, 3, 0, 0])
        for value in [2.4, 1 / 1.055, 0.055 / 1.055, 1 / 12.92, 0.04045] {
            withUnsafeBytes(of: Int32((value * 65536).rounded()).bigEndian) { tag.append(contentsOf: $0) }
        }
        let curve = try #require(ToneCurve([UInt8](tag)[...]))
        let converter = ExtendedSRGBConverter(toXYZ: matrix, curves: [curve, curve, curve])
        #expect(converter.isWide)
        let color = converter.convert(item.source[0] * 257, item.source[1] * 257, item.source[2] * 257)
        let channels = [color.red, color.green, color.blue]
        #expect(channels.map(ExtendedSRGBConverter.byte) == item.bytes)
        #expect(channels.map { ExtendedSRGBConverter.halfBits(Float($0) / 4096) } == item.halves)
    }

    @Test("Half floats round to nearest even, also below the normal range")
    func halfFloats() {
        let cases: [(Float, UInt16)] = [
            (0, 0), (1, 0x3C00), (-1, 0xBC00), (0.5, 0x3800), (0x1p-14, 0x0400), (0x1p-24, 1), (0x1.8p-24, 2),
            (1 + 0x1p-11, 0x3C00), (1 + 0x1.8p-10, 0x3C02), (2 - 0x1p-12, 0x4000),
        ]
        for (value, bits) in cases {
            #expect(ExtendedSRGBConverter.halfBits(value) == bits, "\(value)")
        }
    }

    @Test("A wide profile adds a 16-bit copy for P3 displays, unless the entry is for one gamut")
    func wideCopy() throws {
        func gamuts(_ file: String, entry: Gamut?) throws -> [String] {
            let url = try #require(Bundle.module.url(forResource: "Fixtures/ColorManaged/" + file, withExtension: nil))
            let context = PNGSource.Context(
                assetName: "a", idiom: .universal, appearance: 0, gamut: entry, filename: file, kind: .image
            )
            return try PNGSource.renditions(bytes: Data(contentsOf: url), context: context).map { rendition in
                guard case .bitmap(let body) = rendition.body else { return "?" }
                return "\(rendition.gamut?.rawValue ?? "-") \(body.widePixels.map { $0.count / 1024 } ?? 4)"
            }
        }
        #expect(try gamuts("p3.png", entry: nil) == ["sRGB 4", "display-P3 8"])
        #expect(try gamuts("adobe.png", entry: nil) == ["sRGB 4", "display-P3 8"])
        #expect(try gamuts("p3.png", entry: .displayP3) == ["display-P3 8"])
        #expect(try gamuts("p3.png", entry: .sRGB) == ["sRGB 4"])
        // actool makes no wide copy for a gAMA chunk or a gray profile.
        #expect(try gamuts("gamma.png", entry: nil) == ["sRGB 4"])
        #expect(try gamuts("grayicc.png", entry: nil) == ["sRGB 4"])
    }

    @Test("An image given only for P3 displays gets a copy for the others too")
    func onlyWideEntry() throws {
        func gamuts(_ entries: String) throws -> [String] {
            let json = #"{ "info": { "version": 1, "author": "xcode" }, "images": [\#(entries)] }"#
            let set = LoadedImageSet(
                name: "I",
                directory: try #require(Bundle.module.url(forResource: "Fixtures/ColorManaged", withExtension: nil)),
                contents: try JSONDecoder().decode(ImageSetContents.self, from: Data(json.utf8))
            )
            return try ImageRenderer.renditions(for: set, svgRasterizer: StubSVGRasterizer())
                .map { $0.gamut?.rawValue ?? "-" }
        }
        let wide = #"{ "idiom": "universal", "display-gamut": "display-P3", "filename": "p3.png" }"#
        let standard = #"{ "idiom": "universal", "display-gamut": "sRGB", "filename": "gamma.png" }"#
        #expect(try gamuts(wide) == ["sRGB", "display-P3"])
        #expect(try gamuts(standard + "," + wide) == ["sRGB", "display-P3"])
        #expect(try gamuts(standard) == ["sRGB"])
    }
}
