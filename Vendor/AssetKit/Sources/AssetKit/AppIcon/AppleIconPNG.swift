import CDeflate
import Foundation

/// Writes a PNG the way Xcode does for the app icons it leaves next to `Assets.car`:
/// Apple's CgBI variant (premultiplied BGRA, raw deflate without the zlib wrapper) with an
/// iDOT chunk that splits the rows into two independently compressed halves, so iOS can
/// decode them in parallel. Given the same pixels, the file is byte-identical to Xcode's.
enum AppleIconPNG {
    /// `isGenerated` is false for one of the icon set's own images, whose file has no Exif data.
    static func encode(_ bitmap: PNGResizer.Bitmap, isGenerated: Bool = true) -> Data {
        encode(width: bitmap.width, height: bitmap.height, pixelsBGRA: bitmap.pixels, isGenerated: isGenerated)
    }

    static func encode(width: Int, height: Int, pixelsBGRA: [UInt8], isGenerated: Bool = true) -> Data {
        let stride = width * 4
        // Every row uses PNG filter 0 (none), as Xcode's do.
        var rows = [UInt8]()
        rows.reserveCapacity(height * (stride + 1))
        for y in 0..<height {
            rows.append(0)
            rows.append(contentsOf: pixelsBGRA[y * stride..<(y + 1) * stride])
        }
        let isOpaque = Swift.stride(from: 3, to: pixelsBGRA.count, by: 4).allSatisfy { pixelsBGRA[$0] == 255 }
        let firstRows = height / 2
        let split = firstRows * (stride + 1)
        let first = deflate(rows[..<split], finish: false)
        let second = deflate(rows[split...], finish: true)

        var out = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        // A CGBitmapInfo: 32-bit little endian, alpha first, 6 = ignored, 2 = premultiplied.
        out.appendChunk("CgBI", [0x50, 0x00, 0x20, isOpaque ? 0x06 : 0x02])
        out.appendChunk("IHDR", bigEndian(width, height) + [8, 6, 0, 0, 0])
        out.appendChunk("gAMA", bigEndian(45455))
        out.appendChunk("sRGB", [0])
        out.appendChunk("cHRM", bigEndian(31270, 32900, 64000, 33000, 30000, 60000, 15000, 6000))
        if isGenerated { out.appendChunk("eXIf", exif(width: width, height: height)) }
        // Segments, first row of the first one, its rows, offset from this chunk to its IDAT
        // (this chunk is 40 bytes), then the same for the second segment.
        out.appendChunk("iDOT", bigEndian(
            2, 0, firstRows, 40, firstRows, height - firstRows, 40 + first.count + 12
        ))
        out.appendChunk("IDAT", first)
        out.appendChunk("IDAT", second)
        out.appendChunk("IEND", [])
        return out
    }

    /// Big-endian TIFF: an Exif directory holding ColorSpace (1 = sRGB) and the pixel size.
    private static func exif(width: Int, height: Int) -> [UInt8] {
        func entry(_ tag: Int, type: Int, _ value: [UInt8]) -> [UInt8] {
            bigEndian(tag << 16 | type, 1) + value
        }
        return Array("MM".utf8) + [0, 0x2A] + bigEndian(8)
            + [0, 1] + entry(0x8769, type: 4, bigEndian(26)) + bigEndian(0)
            + [0, 3] + entry(0xA001, type: 3, [0, 1, 0, 0])
            + entry(0xA002, type: 4, bigEndian(width))
            + entry(0xA003, type: 4, bigEndian(height)) + bigEndian(0)
    }

    private static func bigEndian(_ values: Int...) -> [UInt8] {
        values.flatMap { value in withUnsafeBytes(of: UInt32(value).bigEndian, Array.init) }
    }

    private static func deflate(_ bytes: ArraySlice<UInt8>, finish: Bool) -> [UInt8] {
        let capacity = assetkit_deflate_bound(bytes.count)
        return [UInt8](unsafeUninitializedCapacity: capacity) { buffer, count in
            count = bytes.withUnsafeBufferPointer { source in
                assetkit_deflate(source.baseAddress, source.count, buffer.baseAddress, capacity, finish ? 1 : 0)
            }
            precondition(count > 0, "zlib failed to compress an app icon")
        }
    }
}

private extension Data {
    mutating func appendChunk(_ type: String, _ body: [UInt8]) {
        let tagged = Array(type.utf8) + body
        append(contentsOf: Swift.withUnsafeBytes(of: UInt32(body.count).bigEndian, Array.init))
        append(contentsOf: tagged)
        append(contentsOf: Swift.withUnsafeBytes(of: assetkit_crc32(tagged, tagged.count).bigEndian, Array.init))
    }
}
