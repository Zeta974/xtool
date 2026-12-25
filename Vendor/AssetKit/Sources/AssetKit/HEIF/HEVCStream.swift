import Foundation

/// The pictures of a HEIF file as a stream that an HEVC decoder can read, and what the
/// decoder's answer looks like.
struct HEVCStream {
    /// How a picture's values are stored.
    struct Format: Equatable {
        /// Pixels per color value, across and down; nil for a gray picture.
        var chroma: (across: Int, down: Int)?
        var bitDepth: Int

        static func == (a: Format, b: Format) -> Bool {
            a.bitDepth == b.bitDepth && a.chroma?.across == b.chroma?.across && a.chroma?.down == b.chroma?.down
        }

        func byteCount(width: Int, height: Int) -> Int {
            let colors = chroma.map { 2 * Self.half(width, $0.across) * Self.half(height, $0.down) } ?? 0
            return (width * height + colors) * (bitDepth > 8 ? 2 : 1)
        }

        static func half(_ size: Int, _ divisor: Int) -> Int { (size + divisor - 1) / divisor }
    }

    let data: Data
    let format: Format
    /// From the first picture's sequence parameters.
    let color: HEVCColor?

    /// `items` are pictures (`hvc1`) of the same format.
    init(_ items: [HEIFFile.Item]) throws {
        var format: Format?
        var color: HEVCColor?
        var data = Data()
        func append(_ unit: ArraySlice<UInt8>) {
            data.append(contentsOf: [0, 0, 0, 1])
            data.append(contentsOf: unit)
        }
        for item in items {
            guard item.type == "hvc1", let configuration = item.property("hvcC"), configuration.count >= 23 else {
                throw HEIFFile.malformed("picture that isn't HEVC")
            }
            let head = Array(configuration.prefix(23))
            let depths = (Int(head[17] & 7) + 8, Int(head[18] & 7) + 8)
            let chroma: (Int, Int)? = switch head[16] & 3 {
            case 0: nil
            case 1: (2, 2)
            case 2: (2, 1)
            default: (1, 1)
            }
            guard chroma == nil || depths.0 == depths.1 else { throw HEIFFile.malformed("mixed bit depths") }
            let own = Format(chroma: chroma.map { (across: $0.0, down: $0.1) }, bitDepth: depths.0)
            guard format == nil || format == own else { throw HEIFFile.malformed("tiles of several formats") }
            format = own

            // The parameters, then the picture: units with their length in front.
            var reader = HEIFFile.Reader(configuration.dropFirst(22))
            for _ in 0..<(try reader.number(1)) {
                let type = try reader.number(1) & 63
                for _ in 0..<(try reader.number(2)) {
                    let unit = try reader.bytes(reader.number(2))
                    if type == 33, color == nil { color = HEVCColor(sequenceParameters: Array(unit)) }
                    append(unit)
                }
            }
            reader = HEIFFile.Reader(item.data[...])
            while !reader.rest.isEmpty {
                append(try reader.bytes(reader.number(Int(head[21] & 3) + 1)))
            }
        }
        guard let format else { throw HEIFFile.malformed("no picture") }
        self.data = data
        self.format = format
        self.color = color
    }
}

/// The color coding that HEVC sequence parameters give, for files that say it nowhere else.
struct HEVCColor: Equatable {
    var isFullRange = false
    var matrixCoefficients = 2

    /// Nil when there is none, or behind parameters that still pictures don't use.
    init?(sequenceParameters unit: [UInt8]) {
        // Without the bytes that keep start codes out of the data.
        var bytes: [UInt8] = []
        var zeros = 0
        for byte in unit.dropFirst(2) {
            if zeros >= 2, byte == 3 {
                zeros = 0
                continue
            }
            zeros = byte == 0 ? zeros + 1 : 0
            bytes.append(byte)
        }
        var bits = BitReader(bytes)
        bits.skip(4)
        let subLayers = bits.read(3)
        guard subLayers == 0 else { return nil }
        bits.skip(1 + 96)
        _ = bits.exponential()
        if bits.exponential() == 3 { bits.skip(1) }
        _ = (bits.exponential(), bits.exponential())
        if bits.read(1) == 1 { for _ in 0..<4 { _ = bits.exponential() } }
        _ = (bits.exponential(), bits.exponential())
        let pictureOrderBits = bits.exponential() + 4
        bits.skip(1)
        for _ in 0..<3 { _ = bits.exponential() }
        for _ in 0..<6 { _ = bits.exponential() }
        if bits.read(1) == 1, bits.read(1) == 1 { return nil } // scaling lists
        bits.skip(2)
        if bits.read(1) == 1 { // PCM
            bits.skip(8)
            _ = (bits.exponential(), bits.exponential())
            bits.skip(1)
        }
        guard bits.exponential() == 0 else { return nil } // reference pictures
        if bits.read(1) == 1 {
            for _ in 0..<min(bits.exponential(), 33) { bits.skip(min(pictureOrderBits, 16) + 1) }
        }
        bits.skip(2)
        guard bits.read(1) == 1 else { return nil }
        if bits.read(1) == 1, bits.read(8) == 255 { bits.skip(32) } // aspect ratio
        if bits.read(1) == 1 { bits.skip(1) } // overscan
        guard bits.read(1) == 1 else { return nil }
        bits.skip(3)
        isFullRange = bits.read(1) == 1
        if bits.read(1) == 1 {
            bits.skip(16)
            matrixCoefficients = bits.read(8)
        }
        guard !bits.isPastEnd else { return nil }
    }

    private struct BitReader {
        private let bytes: [UInt8]
        private var position = 0
        var isPastEnd: Bool { position > bytes.count * 8 }

        init(_ bytes: [UInt8]) { self.bytes = bytes }

        mutating func skip(_ count: Int) { position += count }

        /// Zeros past the end.
        mutating func read(_ count: Int) -> Int {
            var value = 0
            for _ in 0..<count {
                let index = position / 8
                value = value << 1 | (index < bytes.count ? Int(bytes[index] >> (7 - position % 8)) & 1 : 0)
                position += 1
            }
            return value
        }

        /// An Exp-Golomb number, or its code for signed ones.
        mutating func exponential() -> Int {
            var zeros = 0
            while zeros < 32, !isPastEnd, read(1) == 0 { zeros += 1 }
            return zeros < 32 ? 1 << zeros - 1 + read(zeros) : 0
        }
    }
}
