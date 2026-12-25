import Foundation

/// How a photo has to be turned when it's drawn: EXIF's number, 1 (not at all) to 8. Xcode
/// stores it next to the pixels, which stay as they are in the file.
enum ImageOrientation {
    /// From the first EXIF segment of a JPEG.
    static func ofJPEG(_ data: Data) -> UInt32 {
        let bytes = [UInt8](data)
        let start = Array("Exif\0\0".utf8)
        var i = 2
        while i + 4 <= bytes.count, bytes[i] == 0xFF {
            let marker = bytes[i + 1]
            if marker == 0xFF { // a fill byte
                i += 1
                continue
            }
            let length = Int(bytes[i + 2]) << 8 | Int(bytes[i + 3])
            // The metadata comes before the picture (SOS).
            guard marker != 0xDA, length >= 2, i + 2 + length <= bytes.count else { break }
            let segment = bytes[(i + 4)..<(i + 2 + length)]
            if marker == 0xE1, segment.starts(with: start) {
                return ofTIFF(segment.dropFirst(start.count))
            }
            i += 2 + length
        }
        return 1
    }

    /// From a PNG's `eXIf` chunk.
    static func ofPNG(_ data: Data) -> UInt32 {
        let bytes = [UInt8](data)
        var i = 8
        while i + 12 <= bytes.count {
            let length = bytes[i..<i + 4].reduce(0) { $0 << 8 | Int($1) }
            guard i + 12 + length <= bytes.count else { break }
            if bytes[(i + 4)..<(i + 8)].elementsEqual("eXIf".utf8) {
                return ofTIFF(bytes[(i + 8)..<(i + 8 + length)])
            }
            i += 12 + length
        }
        return 1
    }

    /// The number of the entry that has it.
    static let tag: UInt16 = 0x0112

    /// From the first directory of EXIF data, which is a TIFF file.
    static func ofTIFF(_ data: ArraySlice<UInt8>) -> UInt32 {
        guard let entry = entries(ofTIFF: data).first(where: { $0.tag == tag && $0.type == 3 }) else { return 1 }
        return (1...8).contains(entry.value) ? UInt32(entry.value) : 1
    }

    /// What the first directory of EXIF data has entries for.
    static func tags(ofTIFF data: ArraySlice<UInt8>) -> [UInt16] { entries(ofTIFF: data).map(\.tag) }

    private static func entries(ofTIFF slice: ArraySlice<UInt8>) -> [(tag: UInt16, type: Int, value: Int)] {
        let tiff = Array(slice)
        guard tiff.count >= 8, tiff[0] == tiff[1], tiff[0] == 0x4D || tiff[0] == 0x49 else { return [] }
        let isBigEndian = tiff[0] == 0x4D
        func number(at offset: Int, count: Int) -> Int? {
            guard offset >= 0, offset + count <= tiff.count else { return nil }
            let bytes = tiff[offset..<offset + count]
            return (isBigEndian ? Array(bytes) : bytes.reversed()).reduce(0) { $0 << 8 | Int($1) }
        }
        guard number(at: 2, count: 2) == 42, let directory = number(at: 4, count: 4),
              let count = number(at: directory, count: 2) else { return [] }
        return (0..<count).compactMap { index in
            let entry = directory + 2 + index * 12
            // The value of an entry of one 16-bit number.
            guard let tag = number(at: entry, count: 2), let type = number(at: entry + 2, count: 2),
                  let value = number(at: entry + 8, count: 2) else { return nil }
            return (UInt16(tag), type, value)
        }
    }
}
