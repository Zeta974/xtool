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
}
