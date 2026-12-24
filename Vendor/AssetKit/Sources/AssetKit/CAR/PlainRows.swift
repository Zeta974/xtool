import Foundation

/// The pixels of very small app icons, row by row (MLEC compression 1):
///
///   format            u32  (4 = BGRA, 3 = gray and alpha)
///   width, height     u32
///   offsets           u32 per row, from the start; a row like the one above has its offset
///   rows              u32 count, then that many pixels
enum PlainRows {
    static func encode(width: Int, height: Int, pixels: [UInt8], bytesPerPixel: Int) -> [UInt8] {
        let bytesPerRow = width * bytesPerPixel
        let tableLength = 12 + 4 * height
        var offsets: [Int] = []
        var rows = ByteWriter()
        for y in 0..<height {
            let row = pixels[y * bytesPerRow..<(y + 1) * bytesPerRow]
            if y > 0, row.elementsEqual(pixels[(y - 1) * bytesPerRow..<y * bytesPerRow]) {
                offsets.append(offsets[y - 1])
                continue
            }
            offsets.append(tableLength + rows.offset)
            rows.writeLE(UInt32(width))
            rows.write(Array(row))
        }
        var out = ByteWriter()
        out.writeLE(UInt32(bytesPerPixel == 2 ? 3 : 4))
        out.writeLE(UInt32(width))
        out.writeLE(UInt32(height))
        for offset in offsets { out.writeLE(UInt32(offset)) }
        out.write(rows.data)
        return Array(out.data)
    }
}
