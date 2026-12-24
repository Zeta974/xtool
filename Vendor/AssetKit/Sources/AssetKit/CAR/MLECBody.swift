import Foundation

/// MLEC wrapper for bitmap pixels, framed in KCBC chunks.
///
/// Layout verified against actool's reference Assets.car:
///
///   MLEC magic        4 bytes
///   pixelMode         u32  (1 = with alpha, 3 = opaque, see PixelMode)
///   compression       u32  (4 = LZFSE, 11 = deepmap2)
///   chunkCount        u32
///   then chunkCount * KCBC chunks
///
/// Each KCBC chunk:
///
///   KCBC magic        4 bytes
///   reserved          8 zero bytes
///   chunkHeight       u32  (rows covered by this chunk)
///   payloadSize       u32  (bytes of compressed payload following)
///   payload[]         LZFSE bvx2 stream
///
/// Chunks cover a third of the rows, rounded down but at least 32, and one more
/// takes the rows left over, like actool (Xcode 26.6 AppIconProbe reference):
/// 1024 -> 341, 341, 341, 1; 180 -> 3x60; 64 -> 32, 32.
///
/// deepmap2 bodies have one payload and no KCBC chunks; its length takes the place of
/// the chunk count (see `wrap(deepmap2:isOpaque:)`).
enum MLECBody {
    /// Rows are padded to a multiple of 32 bytes, like actool, and the
    /// `bytesPerRow` TLV says so. App Store Connect never finishes processing
    /// a build whose catalog stores tightly packed rows that are not already
    /// a multiple of 32 bytes (a 180 px icon: 720 bytes instead of 736).
    static func bytesPerRow(width: UInt32, bytesPerPixel: Int = 4) -> Int {
        (Int(width) * bytesPerPixel + 31) & ~31
    }

    /// The u32 after the MLEC magic. actool writes 1 for every image with
    /// transparency (534 of 534 renditions in Xcode's own catalogs) and 3 only
    /// for opaque app icons (the store icon, icon atlases). iOS treats a 3
    /// bitmap as opaque: its transparent pixels come out black.
    enum PixelMode: UInt32 {
        case alpha = 1
        case opaque = 3
    }

    static func encode(
        width: UInt32,
        height: UInt32,
        pixels: [UInt8],
        bytesPerPixel: Int = 4,
        pixelMode: PixelMode = .alpha
    ) -> Data {
        let packedRow = Int(width) * bytesPerPixel
        let bytesPerRow = Self.bytesPerRow(width: width, bytesPerPixel: bytesPerPixel)
        var padded = pixels
        if bytesPerRow != packedRow {
            padded = [UInt8](repeating: 0, count: bytesPerRow * Int(height))
            for row in 0..<Int(height) {
                padded.replaceSubrange(
                    row * bytesPerRow..<row * bytesPerRow + packedRow,
                    with: pixels[row * packedRow..<(row + 1) * packedRow]
                )
            }
        }
        let rowsPerChunk = max(32, Int(height) / 3)
        var chunks: [(rows: UInt32, payload: [UInt8])] = []
        for start in stride(from: 0, to: Int(height), by: rowsPerChunk) {
            let end = min(start + rowsPerChunk, Int(height))
            let slice = Array(padded[start * bytesPerRow..<end * bytesPerRow])
            chunks.append((rows: UInt32(end - start), payload: LZFSE.encode(slice, streamed: true)))
        }

        var w = ByteWriter()
        w.writeFourCC("MLEC")
        w.writeLE(pixelMode.rawValue)           // 1 = with alpha, 3 = opaque (app icons)
        w.writeLE(UInt32(4))                    // compression: 4 = LZFSE
        w.writeLE(UInt32(chunks.count))

        for chunk in chunks {
            w.writeFourCC("KCBC")
            w.writeZeros(8)                     // reserved
            w.writeLE(chunk.rows)               // chunkHeight (rows)
            w.writeLE(UInt32(chunk.payload.count))
            w.write(chunk.payload)
        }
        return w.data
    }

    /// A deepmap2 payload (see `Deepmap2`). The u32 after the magic is 2 for an opaque
    /// image and 0 for one with transparency.
    static func wrap(deepmap2 payload: [UInt8], isOpaque: Bool) -> Data {
        var w = ByteWriter()
        w.writeFourCC("MLEC")
        w.writeLE(UInt32(isOpaque ? 2 : 0))
        w.writeLE(UInt32(11))
        w.writeLE(UInt32(payload.count))
        w.write(payload)
        return w.data
    }
}
