import Foundation

/// MLEC wrapper for bitmap pixels, framed in KCBC chunks.
///
/// Layout verified against actool's reference Assets.car:
///
///   MLEC magic        4 bytes
///   mode              u32  (1 = in chunks, + 2 = opaque)
///   compression       u32  (0 = none, 1 = plain rows, 4 = LZFSE, 11 = deepmap2)
///   chunkCount        u32
///   then chunkCount * KCBC chunks
///
/// or, for bodies in one piece, the length of the payload and the payload itself.
///
/// Each KCBC chunk:
///
///   KCBC magic        4 bytes
///   reserved          8 zero bytes
///   chunkHeight       u32  (rows covered by this chunk)
///   payloadSize       u32  (bytes of compressed payload following)
///   payload[]         LZFSE bvx2 stream
///
/// LZFSE bodies are cut into thirds of the rows, rounded down, and one more chunk takes the
/// rows left over, like actool's (Xcode 26.6, AppIconProbe and CatalogKeysProbe):
/// 1024 -> 341, 341, 341, 1; 180 -> 3x60. Those under 20 KB are cut in two, and under 16 KB
/// not at all, counting 4 bytes per pixel also for gray ones. deepmap2 bodies are cut at 4 MB (see
/// `deepmap2(width:height:pixels:layout:isOpaque:)`).
enum MLECBody {
    /// Rows are padded to a multiple of 32 bytes, like actool, and the
    /// `bytesPerRow` TLV says so. App Store Connect never finishes processing
    /// a build whose catalog stores tightly packed rows that are not already
    /// a multiple of 32 bytes (a 180 px icon: 720 bytes instead of 736).
    static func bytesPerRow(width: UInt32, bytesPerPixel: Int = 4) -> Int {
        (Int(width) * bytesPerPixel + 31) & ~31
    }

    /// The pixels in LZFSE, or as plain rows when there are very few.
    static func encode(
        width: UInt32,
        height: UInt32,
        pixels: [UInt8],
        bytesPerPixel: Int = 4,
        isOpaque: Bool = false,
        isPhoto: Bool = false
    ) -> Data {
        let packedRow = Int(width) * bytesPerPixel
        let bytesPerRow = Self.bytesPerRow(width: width, bytesPerPixel: bytesPerPixel)
        // The numbers of pixels seen: stored plain 841, whole 1600...3784, halved 4096 and 4884,
        // cut in thirds 5184 and more.
        // Photos of 2 bytes per pixel count what they take, with the padding: as they are 256...3168,
        // whole 4224...4416, halved 8192...12288, cut in thirds from 22400 on.
        let isSmallPhoto = isPhoto && bytesPerPixel == 2
        let pageCount = isSmallPhoto
            ? bytesPerRow * Int(height) / 4096
            : Int(width) * Int(height) * max(bytesPerPixel, 4) / 4096
        if pageCount < 1, !isSmallPhoto {
            return whole(
                PlainRows.encode(width: Int(width), height: Int(height), pixels: pixels, bytesPerPixel: bytesPerPixel),
                compression: 1, isOpaque: isOpaque
            )
        }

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
        if isSmallPhoto, pageCount < 1 {
            // Seen for one pixel only: the pixels take 4 bytes there.
            let wide = stride(from: 0, to: pixels.count, by: 2).flatMap { index -> [UInt8] in
                [pixels[index], pixels[index + 1], 0, 0]
            }
            let rows = PlainRows.encode(width: Int(width), height: Int(height), pixels: wide, bytesPerPixel: 4)
            return rows.count < padded.count
                ? whole(rows, compression: 1, isOpaque: isOpaque) : whole(padded, compression: 0, isOpaque: isOpaque)
        }
        if pageCount < (isSmallPhoto ? 2 : 4) {
            return whole(LZFSE.encode(padded, streamed: true), compression: 4, isOpaque: isOpaque)
        }
        let rowsPerChunk = max(1, Int(height) / (pageCount < (isSmallPhoto ? 4 : 5) ? 2 : 3))
        var chunks: [(rows: Int, payload: [UInt8])] = []
        for start in stride(from: 0, to: Int(height), by: rowsPerChunk) {
            let end = min(start + rowsPerChunk, Int(height))
            let slice = Array(padded[start * bytesPerRow..<end * bytesPerRow])
            chunks.append((rows: end - start, payload: LZFSE.encode(slice, streamed: true)))
        }
        return chunked(chunks, compression: 4, isOpaque: isOpaque)
    }

    private static let deepmapLimit = 1 << 22

    /// The pixels as deepmap2 (see `Deepmap2`), or nil when that doesn't make them smaller.
    /// An image over 4 MB is cut into chunks of as many rows as fit in 4 MB, each compressed
    /// on its own. Gray images count as 4 bytes per pixel too.
    static func deepmap2(
        width: Int, height: Int, pixels: [UInt8], layout: Deepmap2.PixelLayout, isOpaque: Bool
    ) -> Data? {
        let bytesPerRow = width * layout.bytesPerPixel
        guard bytesPerRow > 0, pixels.count == bytesPerRow * height else { return nil }
        let rowsPerChunk = max(1, deepmapLimit / (width * max(4, layout.bytesPerPixel)))
        var chunks: [(rows: Int, payload: [UInt8])] = []
        for start in stride(from: 0, to: height, by: rowsPerChunk) {
            let rows = min(rowsPerChunk, height - start)
            guard let payload = Deepmap2.encode(
                width: width, height: rows,
                pixels: Array(pixels[start * bytesPerRow..<(start + rows) * bytesPerRow]), layout: layout
            ) else { return nil }
            chunks.append((rows, payload))
        }

        return chunks.count == 1
            ? whole(chunks[0].payload, compression: 11, isOpaque: isOpaque)
            : chunked(chunks, compression: 11, isOpaque: isOpaque)
    }

    private static func whole(_ payload: [UInt8], compression: UInt32, isOpaque: Bool) -> Data {
        var w = ByteWriter()
        w.writeFourCC("MLEC")
        w.writeLE(UInt32(isOpaque ? 2 : 0))
        w.writeLE(compression)
        w.writeLE(UInt32(payload.count))
        w.write(payload)
        return w.data
    }

    private static func chunked(
        _ chunks: [(rows: Int, payload: [UInt8])], compression: UInt32, isOpaque: Bool
    ) -> Data {
        var w = ByteWriter()
        w.writeFourCC("MLEC")
        w.writeLE(UInt32(isOpaque ? 3 : 1))
        w.writeLE(compression)
        w.writeLE(UInt32(chunks.count))
        for chunk in chunks {
            writeChunk(rows: chunk.rows, payload: chunk.payload, to: &w)
        }
        return w.data
    }

    private static func writeChunk(rows: Int, payload: [UInt8], to w: inout ByteWriter) {
        w.writeFourCC("KCBC")
        w.writeZeros(8)                     // reserved
        w.writeLE(UInt32(rows))
        w.writeLE(UInt32(payload.count))
        w.write(payload)
    }
}
