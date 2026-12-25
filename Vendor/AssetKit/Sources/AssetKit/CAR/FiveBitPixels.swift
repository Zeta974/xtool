import Foundation

/// The bitmap of an opaque HEIC photo: 5 bits per color in two bytes ('RGB5'), with ordered
/// dithering to hide the steps. Matches Xcode 26.6 bit for bit (PhotoProbe fixture).
enum FiveBitPixels {
    /// Repeats every 16 pixels both ways, from the bitmap's top left corner. A color that is
    /// between two of the 32 steps by n/255 takes the upper one where the number is at most n.
    private static let thresholds: [UInt8] = [
        12, 68, 239, 106, 148, 57, 100, 13, 137, 80, 209, 102, 54, 248, 120, 40,
        98, 191, 124, 7, 39, 183, 228, 121, 252, 157, 19, 145, 217, 76, 151, 177,
        213, 50, 163, 204, 250, 72, 143, 27, 51, 202, 112, 36, 171, 2, 60, 227,
        141, 84, 30, 134, 92, 176, 194, 85, 224, 65, 181, 233, 88, 195, 108, 22,
        117, 242, 156, 59, 234, 114, 3, 130, 167, 97, 8, 128, 46, 135, 244, 165,
        186, 9, 219, 105, 18, 210, 47, 247, 25, 154, 238, 190, 79, 222, 32, 71,
        55, 95, 43, 198, 170, 77, 146, 69, 214, 107, 58, 162, 17, 149, 101, 208,
        236, 180, 138, 254, 122, 33, 188, 119, 178, 41, 206, 91, 251, 174, 5, 125,
        158, 81, 21, 67, 150, 230, 89, 15, 243, 136, 29, 142, 113, 63, 200, 38,
        226, 111, 193, 218, 53, 1, 203, 103, 223, 75, 196, 232, 49, 216, 129, 74,
        166, 16, 133, 96, 172, 127, 45, 160, 61, 123, 168, 11, 86, 184, 24, 240,
        52, 211, 35, 245, 73, 225, 182, 144, 23, 255, 99, 152, 246, 118, 147, 104,
        90, 153, 187, 140, 10, 109, 31, 83, 212, 192, 56, 34, 179, 66, 205, 4,
        253, 62, 116, 48, 197, 249, 155, 237, 115, 6, 132, 229, 94, 221, 42, 169,
        201, 26, 231, 173, 87, 128, 64, 37, 93, 175, 70, 161, 14, 139, 82, 110,
        131, 159, 78, 215, 20, 207, 164, 220, 189, 44, 241, 126, 199, 28, 185, 235,
    ]

    /// For `width` pixels per row, tightly packed.
    static func encode(bgra: [UInt8], width: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: bgra.count / 2)
        for index in 0..<bgra.count / 4 {
            let threshold = Int(thresholds[(index / width) % 16 * 16 + index % width % 16])
            func step(_ channel: Int) -> UInt16 {
                let (step, rest) = (Int(bgra[index * 4 + channel]) * 31).quotientAndRemainder(dividingBy: 255)
                return UInt16(rest >= threshold ? step + 1 : step)
            }
            let value = step(2) << 10 | step(1) << 5 | step(0)
            out[index * 2] = UInt8(truncatingIfNeeded: value)
            out[index * 2 + 1] = UInt8(value >> 8)
        }
        return out
    }
}
