import Foundation

/// The pixels of very small app icons, row by row (MLEC compression 1):
///
///   format            u32  (4 = BGRA, 3 = gray and alpha)
///   width, height     u32
///   offsets           u32 per row, from the start; a row like the one above has its offset
///   rows              u32 count, then that many pixels, until the row is full; with the
///                     highest bit set in the count, one pixel to repeat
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
            write(Array(row), bytesPerPixel: bytesPerPixel, to: &rows)
        }
        var out = ByteWriter()
        out.writeLE(UInt32(bytesPerPixel == 2 ? 3 : 4))
        out.writeLE(UInt32(width))
        out.writeLE(UInt32(height))
        for offset in offsets { out.writeLE(UInt32(offset)) }
        out.write(rows.data)
        return Array(out.data)
    }

    /// Pixels are only repeated where that is shorter than listing them, also counting that a
    /// new list may have to follow.
    private static func write(_ row: [UInt8], bytesPerPixel: Int, to rows: inout ByteWriter) {
        func pixel(_ x: Int) -> ArraySlice<UInt8> { row[x * bytesPerPixel..<(x + 1) * bytesPerPixel] }
        let width = row.count / bytesPerPixel
        var listed = 0, x = 0
        func writeList(to end: Int) {
            guard listed < end else { return }
            rows.writeLE(UInt32(end - listed))
            rows.write(Array(row[listed * bytesPerPixel..<end * bytesPerPixel]))
        }
        while x < width {
            var end = x + 1
            while end < width, pixel(end) == pixel(x) { end += 1 }
            if (end - x) * bytesPerPixel > bytesPerPixel + 8 {
                writeList(to: x)
                rows.writeLE(UInt32(end - x) | 1 << 31)
                rows.write(Array(pixel(x)))
                listed = end
            }
            x = end
        }
        writeList(to: width)
    }
}
