import Foundation
import Testing
@testable import AssetKit

@Suite("CSI writer")
struct CSIWriterTests {
    @Test("Bitmap CSI header is 184 bytes with reference field layout (risk-vector-flag)")
    func bitmapHeader() {
        let body = BitmapBody(
            width: 60, height: 60,
            pixelsBGRA: [[UInt8]](repeating: [1, 2, 3, 255], count: 60 * 60).flatMap { $0 },
            colorSpaceID: 1,
            kind: .appIcon,
            renditionName: "icon@2x.png"
        )
        let data = CSIWriter.bitmap(name: "AppIcon", body: body, scaleFactor: 200)
        let bytes = [UInt8](data)
        // tag 'CTSI' written as LE multi-char constant -> file bytes 'I','S','T','C'
        #expect(bytes[0] == 0x49)
        #expect(bytes[1] == 0x53)
        #expect(bytes[2] == 0x54)
        #expect(bytes[3] == 0x43)
        // version u32 LE = 1
        #expect(bytes[4] == 0x01)
        // renditionFlags u32 LE = 0 -> bit 1 (vector) cleared
        #expect(bytes[8] == 0)
        #expect(bytes[9] == 0)
        #expect(bytes[10] == 0)
        #expect(bytes[11] == 0)
        // scaleFactor u32 LE = 200 (= scale*100 for 2x)
        #expect(bytes[0x14] == 0xc8)
        #expect(bytes[0x15] == 0x00)
        #expect(bytes[0x16] == 0x00)
        #expect(bytes[0x17] == 0x00)
        // pixelFormat 'ARGB' LE: bytes 'B','G','R','A'
        #expect(bytes[0x18] == 0x42)
        #expect(bytes[0x19] == 0x47)
        #expect(bytes[0x1A] == 0x52)
        #expect(bytes[0x1B] == 0x41)
        // colorSpace u32 LE = 1
        #expect(bytes[0x1C] == 0x01)
        // layout u16 LE = 12 (bitmapIcon)
        #expect(bytes[0x24] == 0x0c)
        #expect(bytes[0x25] == 0x00)
        // name field (128 bytes from offset 0x28) starts with "icon@2x.png"
        let nameStart = 0x28
        let nameBytes = Array(bytes[nameStart..<(nameStart + 11)])
        #expect(nameBytes == Array("icon@2x.png".utf8))
        // bitmap CSI header alone is 184 bytes; body follows
        #expect(data.count >= 184)
    }

    @Test("An all-gray image is stored as gray and alpha bytes, any color as BGRA")
    func grayBitmap() {
        func header(_ pixels: [UInt8]) -> (format: String, colorSpace: UInt8) {
            let body = BitmapBody(
                width: 2, height: 1, pixelsBGRA: pixels, colorSpaceID: 1, kind: .image, renditionName: "a.png"
            )
            let bytes = [UInt8](CSIWriter.bitmap(name: "a", body: body, scaleFactor: 100))
            return (String(decoding: bytes[0x18..<0x1C].reversed(), as: UTF8.self), bytes[0x1C])
        }
        #expect(header([9, 9, 9, 255, 4, 4, 4, 8]) == ("GA8 ", 2))
        #expect(header([9, 9, 9, 255, 4, 4, 5, 8]) == ("ARGB", 1))
    }

    @Test("Bitmap rows are chunked like actool's")
    func chunks() {
        func rows(_ height: Int) -> [UInt32] {
            let pixels = [UInt8](repeating: 0, count: height * 4)
            let data = MLECBody.encode(width: 1, height: UInt32(height), pixels: pixels)
            func u32(_ offset: Int) -> UInt32 {
                data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian }
            }
            var offset = 16
            return (0..<u32(12)).map { _ in
                defer { offset += 20 + Int(u32(offset + 16)) }
                return u32(offset + 12)
            }
        }
        // Heights and chunks seen in the Xcode 26.6 AppIconProbe reference.
        #expect(rows(1024) == [341, 341, 341, 1])
        #expect(rows(184) == [61, 61, 61, 1])
        #expect(rows(170) == [56, 56, 56, 2])
        #expect(rows(180) == [60, 60, 60])
        #expect(rows(64) == [32, 32])
    }

    @Test("Color CSI body starts with COLR magic and four IEEE-754 doubles")
    func colorBody() {
        let body = ColorBody(components: [1, 0, 0.5, 1], colorSpaceID: 1)
        let data = CSIWriter.color(name: "Accent", body: body)
        // 184-byte CSI header, 28-byte TVL, then the body
        #expect(data.count == 184 + 28 + 4 + 4 + 4 + 4 + 8 * 4)
        let payloadStart = 184 + 28
        let magic = data.subdata(in: payloadStart..<(payloadStart + 4))
        #expect(Array(magic) == Array("RLOC".utf8))
    }

    @Test("MLEC pixel mode is 1 for images and 3 only when asked (app icon catalogs)")
    func mlecPixelMode() {
        func mode(_ pixelMode: MLECBody.PixelMode?) -> UInt32 {
            let pixels: [UInt8] = [0, 0, 0, 255, 0, 0, 0, 255]
            let data = pixelMode.map { MLECBody.encode(width: 2, height: 1, pixels: pixels, pixelMode: $0) }
                ?? MLECBody.encode(width: 2, height: 1, pixels: pixels)
            return UInt32(littleEndian: data.subdata(in: 4..<8).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        }
        // actool writes 1 even for fully opaque images outside app icon catalogs.
        #expect(mode(nil) == 1)
        #expect(mode(.alpha) == 1)
        #expect(mode(.opaque) == 3)
    }
}
