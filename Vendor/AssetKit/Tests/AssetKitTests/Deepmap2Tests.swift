import Foundation
import Testing
@testable import AssetKit

/// The fixtures are bitmaps from Xcode 26.6's Assets.car files for the ColorProbe and
/// AssetKindsProbe apps and of IconVariantsProbe's flat images, with their decoded pixels.
@Suite("deepmap2 image compression")
struct Deepmap2Tests {
    struct Reference: Sendable, CustomTestStringConvertible {
        var name: String
        var width: Int, height: Int
        var layout: Deepmap2.PixelLayout
        var testDescription: String { name }
    }

    @Test("Images are compressed to the same bytes as actool's", arguments: [
        Reference(name: "transformed-color", width: 32, height: 32, layout: .color),
        Reference(name: "transformed-gray", width: 64, height: 64, layout: .grayAlpha),
        Reference(name: "transformed-wide", width: 70, height: 70, layout: .wideColor),
        Reference(name: "lossless-gray", width: 70, height: 36, layout: .grayAlpha),
        Reference(name: "palette", width: 40, height: 56, layout: .color),
        Reference(name: "palette-16", width: 300, height: 300, layout: .color),
        Reference(name: "palette-clear", width: 300, height: 300, layout: .color),
    ])
    func matchesXcode(_ reference: Reference) throws {
        func fixture(_ suffix: String) throws -> [UInt8] {
            let url = try #require(Bundle.module.url(
                forResource: reference.name, withExtension: suffix, subdirectory: "Fixtures/Deepmap2"
            ))
            return [UInt8](try Data(contentsOf: url))
        }
        let encoded = Deepmap2.encode(
            width: reference.width, height: reference.height,
            pixels: LZFSE.decode(try fixture("pixels.lzfse")), layout: reference.layout
        )
        #expect(try encoded == fixture("deepmap2"))
    }

    @Test("Images are cut into pieces of at most 2 MB")
    func pieces() throws {
        // actool puts 332 rows in the first piece of Convoy's 900x585 car images.
        // A gradient with some noise, like a photo.
        var noise: UInt32 = 1
        var pixels: [UInt8] = []
        for pixel in 0..<900 * 585 {
            noise = noise &* 1_103_515_245 &+ 12345
            let (x, y, grain) = (pixel % 900, pixel / 900, Int(noise >> 16 & 3))
            pixels += [UInt8(x / 4 + grain), UInt8(y / 3 + grain), UInt8((x + y) / 7 + grain), 255]
        }
        let encoded = try #require(Deepmap2.encode(width: 900, height: 585, pixels: pixels, layout: .color))
        #expect(encoded[20] == 2)
        #expect(Int(encoded[26]) | Int(encoded[27]) << 8 == 332)
    }

    @Test("An image over 4 MB is cut into chunks of up to 4 MB", arguments: [
        // As in IconVariantsProbe's reference: 2600x1800 in chunks of 403 rows (palette-large).
        (width: 2600, height: 410, mode: 3, chunks: [403, 7]),
        (width: 2600, height: 400, mode: 2, chunks: []),
    ])
    func chunks(width: Int, height: Int, mode: Int, chunks: [Int]) throws {
        let pixels = [UInt8](repeating: 255, count: width * height * 4)
        let data = try #require(MLECBody.deepmap2(
            width: width, height: height, pixels: pixels, layout: .color, isOpaque: true
        ))
        func u32(_ offset: Int) -> Int {
            Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian })
        }
        #expect(u32(4) == mode)
        var rows: [Int] = [], offset = 16
        while !chunks.isEmpty, offset < data.count {
            rows.append(u32(offset + 12))
            offset += 20 + u32(offset + 16)
        }
        #expect(rows == chunks)
        #expect(offset == (chunks.isEmpty ? 16 : data.count))
    }

    @Test("The metadata describes actool's bitmap, and app icons stay LZFSE")
    func renditions() {
        /// The compression, the MLEC mode and the row length of a flat 32x32 image.
        func written(_ kind: BitmapBody.Kind, _ pixel: [UInt8]) -> [UInt32] {
            let body = BitmapBody(
                width: 32, height: 32, pixelsBGRA: Array(repeatElement(pixel, count: 32 * 32).joined()),
                colorSpaceID: 1, kind: kind, renditionName: "a.png"
            )
            let data = CSIWriter.bitmap(name: "a", body: body, scaleFactor: 100)
            func u32(_ offset: Int) -> UInt32 {
                data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian }
            }
            let start = 184 + Int(u32(168))
            return [u32(start + 8), u32(start + 4), u32(start - 4)]
        }
        #expect(written(.image, [10, 20, 30, 255]) == [11, 2, 128])
        #expect(written(.image, [10, 20, 30, 128]) == [11, 0, 128])
        #expect(written(.image, [10, 10, 10, 255]) == [11, 2, 32])
        #expect(written(.image, [10, 10, 10, 128]) == [11, 0, 128])
        #expect(written(.appIcon, [10, 20, 30, 255]) == [4, 3, 128])
    }

    @Test("An image that doesn't get smaller is left to LZFSE")
    func tiny() {
        #expect(Deepmap2.encode(width: 1, height: 1, pixels: [1, 2, 3, 255], layout: .color) == nil)
    }
}
