import Foundation

/// What the properties of a HEIF picture say about how it's shown.
struct HEIFPicture {
    /// The part of the coded picture to show.
    struct Crop: Equatable {
        var x: Int, y: Int, width: Int, height: Int

        /// Whether it cuts through the squares of pixels that usually share a color value.
        var isOdd: Bool { (x | y | width | height) & 1 == 1 }
    }

    /// The size of the coded picture; `crop` may leave some of it out.
    var width: Int
    var height: Int
    var crop: Crop?
    /// See `ImageOrientation`.
    var orientation: UInt32 = 1
    /// Whether the file says how to turn it, even if that is "not at all".
    var hasRotation = false
    var iccProfile: [UInt8]?
    /// The numbers of an `nclx` color box.
    var matrixCoefficients: Int?
    var isFullRange: Bool?

    /// The size that Xcode gives the picture: cropped, not turned.
    var visibleSize: (width: Int, height: Int) { crop.map { ($0.width, $0.height) } ?? (width, height) }

    init(_ item: HEIFFile.Item) throws {
        guard let size = item.property("ispe") else { throw HEIFFile.malformed("picture without a size") }
        var reader = HEIFFile.Reader(size.dropFirst(4))
        width = try reader.number(4)
        height = try reader.number(4)
        guard width > 0, height > 0, width <= 1 << 16, height <= 1 << 16 else {
            throw HEIFFile.malformed("impossible size")
        }

        var angle = 0
        var axis: Int?
        for property in item.properties {
            let content = property.box.content
            switch property.box.type {
            case "irot":
                angle = Int(content.first ?? 0) & 3
                hasRotation = true
                // Turning the picture by a quarter after mirroring it is mirroring it the other way after.
                if angle & 1 == 1 { axis = axis.map { $0 ^ 1 } }
            case "imir":
                axis = Int(content.first ?? 0) & 1
            case "clap":
                crop = try Self.crop(content, width: width, height: height)
            case "colr" where content.starts(with: "nclx".utf8) && content.count >= 11:
                let bytes = Array(content)
                matrixCoefficients = Int(bytes[8]) << 8 | Int(bytes[9])
                isFullRange = bytes[10] & 0x80 != 0
            case "colr" where content.starts(with: "prof".utf8) || content.starts(with: "rICC".utf8):
                iccProfile = Array(content.dropFirst(4))
            default:
                break
            }
        }
        // By quarter turns to the left, and then not mirrored, top to bottom, left to right.
        let orientations: [[UInt32]] = [[1, 4, 2], [8, 5, 7], [3, 2, 4], [6, 7, 5]]
        orientation = orientations[angle][axis.map { $0 + 1 } ?? 0]
    }

    /// Clean aperture: fractions for the size and for how far its center is from the picture's.
    private static func crop(_ content: ArraySlice<UInt8>, width: Int, height: Int) throws -> Crop? {
        var reader = HEIFFile.Reader(content)
        let numbers = try (0..<8).map { _ in Double(Int32(truncatingIfNeeded: try reader.number(4))) }
        guard stride(from: 1, to: 8, by: 2).allSatisfy({ numbers[$0] > 0 }) else {
            throw HEIFFile.malformed("impossible crop")
        }
        let size = (numbers[0] / numbers[1], numbers[2] / numbers[3])
        let left = (Double(width) - size.0) / 2 + numbers[4] / numbers[5]
        let top = (Double(height) - size.1) / 2 + numbers[6] / numbers[7]
        let crop = Crop(
            x: Int(left.rounded()), y: Int(top.rounded()), width: Int(size.0.rounded()), height: Int(size.1.rounded())
        )
        guard crop.x >= 0, crop.y >= 0, crop.width > 0, crop.height > 0,
              crop.x + crop.width <= width, crop.y + crop.height <= height else {
            throw HEIFFile.malformed("crop outside of the picture")
        }
        return crop
    }
}
