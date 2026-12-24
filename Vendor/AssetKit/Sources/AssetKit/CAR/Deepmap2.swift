import Foundation

/// The "deepmap2" compression actool uses for images (not for app icons).
///
/// An image is stored in whichever of these forms takes the fewest bytes:
///
/// - transformed (2): the colors as brightness and two color differences, and each row as
///   the difference from its neighbours. The two differences lose their lowest bit, so a
///   color can come out off by 1, in Xcode's files too.
/// - lossless (3): the pixels as they are.
/// - palette (4): at most 256 colors and one byte per pixel; the alpha channel can be kept
///   apart from the colors.
///
/// The first two are cut into pieces of at most 2 MB before compression. The layout was read
/// with carfile-go's decoder (MIT, https://github.com/devcxm/carfile-go); the choices an
/// encoder has to make come from Xcode 26's own files.
enum Deepmap2 {
    enum PixelLayout: UInt8 {
        /// Gray and alpha, one byte each.
        case grayAlpha = 2
        /// Four one-byte channels, alpha last.
        case color = 4
        /// Four half-floats, alpha last.
        case wideColor = 20

        var channels: Int { self == .grayAlpha ? 2 : 4 }
        var bytesPerPixel: Int { self == .wideColor ? 8 : channels }
    }

    private struct Form {
        var method: UInt8
        var rows: Int
        var content: [UInt8]
    }

    private static let pieceLimit = 1 << 21

    /// The compressed image, or nil if none of the forms makes it smaller.
    static func encode(width: Int, height: Int, pixels: [UInt8], layout: PixelLayout) -> [UInt8]? {
        guard width > 0, height > 0, width <= Int(UInt16.max), height <= Int(UInt16.max),
              pixels.count == width * height * layout.bytesPerPixel
        else { return nil }

        var forms = [transformed(width: width, height: height, pixels: pixels, layout: layout)]
        if layout != .wideColor {
            forms.append(lossless(width: width, height: height, pixels: pixels, layout: layout))
        }
        // actool doesn't use palettes for gray images, even where one would be smaller.
        if layout == .color {
            forms.append(palette(pixels: pixels, height: height, separateAlpha: false))
            forms.append(palette(pixels: pixels, height: height, separateAlpha: true))
        }
        guard let best = forms.compactMap({ $0 }).min(by: { $0.content.count < $1.content.count })
        else { return nil }

        var w = ByteWriter()
        w.writeLE(UInt32(1))                                // version
        w.writeLE(UInt32(layout.rawValue))
        w.writeLE(UInt64(12 + best.content.count))
        w.writeFourCC("dmp2")
        w.write([best.method, 1, 10, layout.rawValue])
        w.writeLE(UInt16(width))
        w.writeLE(UInt16(best.rows))                        // rows in the first piece
        w.write(best.content)
        return [UInt8](w.data)
    }

    // MARK: - Forms

    private static func lossless(width: Int, height: Int, pixels: [UInt8], layout: PixelLayout) -> Form? {
        let bytesPerRow = width * layout.bytesPerPixel
        return pieces(method: 3, height: height, bytesPerRow: bytesPerRow) { rows in
            Array(pixels[rows.lowerBound * bytesPerRow..<rows.upperBound * bytesPerRow])
        }
    }

    private static func transformed(width: Int, height: Int, pixels: [UInt8], layout: PixelLayout) -> Form? {
        let planes = layout.channels == 2 ? 1 : 3
        let (values, alpha) = transform(pixels, layout: layout)
        // Per row: alpha, which prediction was used, then two bytes per value. actool counts it
        // as a multiple of 16 when it cuts the image into pieces.
        let bytesPerRow = (width + 1 + 2 * planes * width + 15) & ~15
        return pieces(method: 2, height: height, bytesPerRow: bytesPerRow) { rows in
            var predictions: [UInt8] = []
            var high: [UInt8] = [], low: [UInt8] = []
            high.reserveCapacity(rows.count * width * planes)
            low.reserveCapacity(rows.count * width * planes)
            var predictor = RowPredictor(width: width, planes: planes)
            for row in rows {
                let start = row * width * planes
                let choice = predictor.predict(values[start..<start + width * planes])
                predictions.append(choice.method)
                for value in choice.differences {
                    let stored = UInt16(truncatingIfNeeded: value.magnitude << 1 | (value < 0 ? 1 : 0))
                    high.append(UInt8(stored >> 8))
                    low.append(UInt8(stored & 0xFF))
                }
            }
            var piece = Array(alpha[rows.lowerBound * width..<rows.upperBound * width])
            piece += predictions
            piece += high
            piece += low
            piece += [UInt8](repeating: 0, count: -piece.count & 15)
            return piece
        }
    }

    private static func palette(pixels: [UInt8], height: Int, separateAlpha: Bool) -> Form? {
        let count = pixels.count / 4
        // Every reference is far smaller than a piece; how larger ones are cut isn't known.
        guard count * (separateAlpha ? 2 : 1) <= pieceLimit else { return nil }
        var alpha: [UInt8] = [], colorOfPixel: [UInt32] = []
        var colors: Set<UInt32> = []
        colorOfPixel.reserveCapacity(count)
        for pixel in 0..<count {
            let bytes = pixels[pixel * 4..<pixel * 4 + 4]
            var color = bytes.reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            if separateAlpha {
                alpha.append(UInt8(color >> 24))
                color &= 0xFF_FFFF
            }
            if colors.insert(color).inserted, colors.count > 256 { return nil }
            colorOfPixel.append(color)
        }
        // actool lists the colors by hash: their bytes xored together.
        let sorted = DarwinSort.sorted(colors.sorted()) { Int(hash($0)) }
        let indices = Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($1, UInt8($0)) })
        let indexed = colorOfPixel.map { indices[$0]! }
        guard let compressed = compress(alpha + indexed) else { return nil }
        var w = ByteWriter()
        w.writeLE(UInt16(indices.count))
        w.writeLE(UInt16(separateAlpha ? 3 : 4))
        for color in sorted { w.writeLE(color) }
        w.writeLE(UInt32(compressed.count))
        w.write(compressed)
        return Form(method: 4, rows: height, content: [UInt8](w.data))
    }

    private static func hash(_ color: UInt32) -> UInt8 {
        UInt8(truncatingIfNeeded: color ^ color >> 8 ^ color >> 16 ^ color >> 24)
    }

    private static func pieces(
        method: UInt8, height: Int, bytesPerRow: Int, _ piece: (Range<Int>) -> [UInt8]
    ) -> Form? {
        let rows = min(height, pieceLimit / bytesPerRow)
        guard rows > 0 else { return nil }
        var w = ByteWriter()
        for start in stride(from: 0, to: height, by: rows) {
            guard let compressed = compress(piece(start..<min(start + rows, height))) else { return nil }
            w.writeLE(UInt32(compressed.count))
            w.write(compressed)
        }
        return Form(method: method, rows: rows, content: [UInt8](w.data))
    }

    /// LZFSE. Short inputs become one LZVN block, which is stored without LZFSE's frame.
    private static func compress(_ bytes: [UInt8]) -> [UInt8]? {
        let stream = LZFSE.encode(bytes)
        switch stream.prefix(4) {
        case [0x62, 0x76, 0x78, 0x32]:                      // bvx2
            return stream
        case [0x62, 0x76, 0x78, 0x6E]:                      // bvxn, two sizes ... bvx$
            return Array(stream[12..<stream.count - 4])
        default:
            return nil
        }
    }

    // MARK: - Colors

    /// Splits the pixels into the values to predict (one per gray pixel, three per color
    /// pixel) and alpha.
    private static func transform(_ pixels: [UInt8], layout: PixelLayout) -> (values: [Int32], alpha: [UInt8]) {
        let count = pixels.count / layout.bytesPerPixel
        var values: [Int32] = [], alpha: [UInt8] = []
        values.reserveCapacity(count * (layout.channels - 1))
        alpha.reserveCapacity(count)
        for pixel in 0..<count {
            let start = pixel * layout.bytesPerPixel
            switch layout {
            case .grayAlpha:
                values.append(Int32(pixels[start]))
                alpha.append(pixels[start + 1])
            case .color:
                append(
                    Int32(pixels[start]), Int32(pixels[start + 1]), Int32(pixels[start + 2]), to: &values
                )
                alpha.append(pixels[start + 3])
            case .wideColor:
                // Fixed point: 512 is 1.0. Alpha has 8 bits here too.
                func channel(_ index: Int, _ one: Float) -> Int32 {
                    let bits = UInt16(pixels[start + index * 2]) | UInt16(pixels[start + index * 2 + 1]) << 8
                    return Int32((ExtendedSRGBConverter.value(halfBits: bits) * one).rounded())
                }
                append(channel(0, 512), channel(1, 512), channel(2, 512), to: &values)
                alpha.append(UInt8(clamping: channel(3, 255)))
            }
        }
        return (values, alpha)
    }

    private static func append(_ first: Int32, _ second: Int32, _ third: Int32, to values: inout [Int32]) {
        let outer = (first - third) / 2
        let middle = third + outer
        let inner = (second - middle) / 2
        values.append(middle + inner)
        values.append(outer)
        values.append(inner)
    }
}

/// Chooses, for each row, the prediction that leaves the smallest differences, like actool:
/// the one with the lowest sum of ln(1 + |difference|).
private struct RowPredictor {
    let width: Int
    let planes: Int
    private var above: [Int32]
    private var isFirstRow = true
    private var candidates: [[Int32]]

    /// ln(1 + n). Differences are at most a few times 512 (wide color).
    private static let logarithms: [Float] = (0..<4096).map { Float(log(Double($0 + 1))) }

    /// The order decides ties: none, left, above, gradient, average.
    private static let order = [0, 2, 3, 1, 4]
    /// The gradient is the same as left there, and actool never uses it.
    private static let orderInFirstRow = [0, 2, 3, 4]

    init(width: Int, planes: Int) {
        self.width = width
        self.planes = planes
        above = [Int32](repeating: 0, count: width * planes)
        candidates = [[Int32]](repeating: above, count: 5)
    }

    mutating func predict(_ slice: ArraySlice<Int32>) -> (method: UInt8, differences: [Int32]) {
        let row = Array(slice)
        for index in row.indices {
            let value = row[index], up = above[index]
            candidates[0][index] = value
            candidates[3][index] = value - up
            guard index >= planes else {
                // The first pixel has nothing to its left.
                candidates[1][index] = value - up
                candidates[2][index] = value
                candidates[4][index] = value - up
                continue
            }
            let left = row[index - planes]
            candidates[2][index] = value - left
            let sum = left + up + 1
            candidates[4][index] = value - (sum < 0 ? sum + 1 : sum) >> 1
            // Brightness decides for the whole pixel which neighbour to take.
            let brightness = index - index % planes
            let corner = above[brightness - planes]
            let takesAbove = abs(above[brightness] - corner) > abs(row[brightness - planes] - corner)
            candidates[1][index] = value - (takesAbove ? up : left)
        }
        above = row

        var best = 0, lowest = Float.infinity
        for method in isFirstRow ? Self.orderInFirstRow : Self.order {
            let cost = cost(of: candidates[method], perPixel: method == 1)
            if cost < lowest { (best, lowest) = (method, cost) }
        }
        isFirstRow = false
        return (UInt8(best), candidates[best])
    }

    /// Two predictions often leave the same differences, and then rounding decides. For the
    /// gradient, adding up each pixel first gives actool's choice in nearly all of those rows.
    private func cost(of differences: [Int32], perPixel: Bool) -> Float {
        var total: Float = 0
        let step = perPixel ? planes : 1
        for start in stride(from: 0, to: differences.count, by: step) {
            var part: Float = 0
            for index in start..<start + step {
                part += Self.logarithms[min(Int(differences[index].magnitude), Self.logarithms.count - 1)]
            }
            total += part
        }
        return total
    }
}
