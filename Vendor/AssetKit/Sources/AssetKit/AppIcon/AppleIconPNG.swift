import CDeflate
import Foundation

/// Writes a PNG the way Xcode does for the app icons it leaves next to `Assets.car`:
/// Apple's CgBI variant (premultiplied BGRA, raw deflate without the zlib wrapper) with an
/// iDOT chunk that splits the rows into two independently compressed halves, so iOS can
/// decode them in parallel. Given the same pixels, the file is byte-identical to Xcode's.
enum AppleIconPNG {
    /// `isGenerated` is false for one of the icon set's own images, whose file has no Exif data.
    /// Gray ones of those become standard PNGs, with the same iDOT chunk.
    static func encode(_ bitmap: PNGResizer.Bitmap, isGenerated: Bool = true, isGray: Bool = false) -> Data {
        let width = bitmap.width, height = bitmap.height
        let pixels = isGray ? stride(from: 0, to: bitmap.pixels.count, by: 4).map { bitmap.pixels[$0] } : bitmap.pixels
        let stride = width * (isGray ? 1 : 4)
        // Every row uses PNG filter 0 (none), as Xcode's do.
        var rows = [UInt8]()
        rows.reserveCapacity(height * (stride + 1))
        for y in 0..<height {
            rows.append(0)
            rows.append(contentsOf: pixels[y * stride..<(y + 1) * stride])
        }
        let firstRows = height / 2
        let split = firstRows * (stride + 1)
        var first = deflate(rows[..<split], finish: false)
        var second = deflate(rows[split...], finish: true)
        if isGray {
            first = zlibHeader(byteCount: rows.count) + first
            second += adler32(rows)
        }

        var out = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        if !isGray {
            let isOpaque = Swift.stride(from: 3, to: pixels.count, by: 4).allSatisfy { pixels[$0] == 255 }
            // A CGBitmapInfo: 32-bit little endian, alpha first, 6 = ignored, 2 = premultiplied.
            out.appendChunk("CgBI", [0x50, 0x00, 0x20, isOpaque ? 0x06 : 0x02])
        }
        out.appendChunk("IHDR", bigEndian(width, height) + [8, isGray ? 0 : 6, 0, 0, 0])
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

    /// Whether a PNG file is gray without transparency.
    static func isGray(_ file: Data) -> Bool {
        file.count > 25 && file[file.startIndex + 25] == 0
    }

    /// For the best compression level and the smallest window that holds all the data.
    private static func zlibHeader(byteCount: Int) -> [UInt8] {
        let windowBits = (8..<15).first { byteCount <= 1 << $0 } ?? 15
        let method = UInt8((windowBits - 8) << 4 | 8), level: UInt8 = 3 << 6
        let remainder = (Int(method) << 8 | Int(level)) % 31
        return [method, level | UInt8((31 - remainder) % 31)]
    }

    private static func adler32(_ bytes: [UInt8]) -> [UInt8] {
        var low = 1, high = 0
        for byte in bytes {
            low = (low + Int(byte)) % 65521
            high = (high + low) % 65521
        }
        return bigEndian(high << 16 | low)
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
