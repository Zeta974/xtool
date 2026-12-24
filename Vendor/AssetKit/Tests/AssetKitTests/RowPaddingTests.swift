import Foundation
import Testing
@testable import AssetKit

@Suite("Bitmap row padding")
struct RowPaddingTests {
    @Test("Rows are padded to 32 bytes, in the TLV and in the pixels")
    func rowPadding() throws {
        for (width, expected) in [(20, 96), (29, 128), (87, 352), (167, 672), (180, 736), (256, 1024)] {
            #expect(MLECBody.bytesPerRow(width: UInt32(width)) == expected, "\(width)")
        }
        // 61 px wide: each stored row is 256 bytes, the last 12 zero
        let width = 61, height = 96
        let pixels = [UInt8](repeating: 0xAB, count: width * 4 * height)
        let body = MLECBody.encode(width: UInt32(width), height: UInt32(height), pixels: pixels)
        func le32(_ o: Int) -> Int {
            Int(body[body.startIndex + o]) | Int(body[body.startIndex + o + 1]) << 8
                | Int(body[body.startIndex + o + 2]) << 16 | Int(body[body.startIndex + o + 3]) << 24
        }
        // 96 rows: three KCBC chunks of 32. MLEC header 16 bytes, chunk header 20 bytes
        var offset = 16
        for _ in 0..<3 {
            let size = le32(offset + 16)
            let raw = LZFSE.decode(Array(body[body.startIndex + offset + 20..<body.startIndex + offset + 20 + size]))
            #expect(raw.count == 32 * 256)
            #expect(raw.prefix(244).allSatisfy { $0 == 0xAB })
            #expect(raw.suffix(12).allSatisfy { $0 == 0 })
            offset += 20 + size
        }
    }
}
