import Foundation

/// Turns a decoded picture's brightness and color values into RGB bytes with the integer
/// arithmetic of Apple's vImage. Gives Xcode 26.6's exact pixels for every color of the
/// PhotoProbe fixture: BT.601, BT.709 and BT.2020, full and limited range, cropped or not.
struct YCbCrConverter {
    /// Factors of Y, then of Cr for red, Cr and Cb for green, Cb for blue.
    private let factors: [Int]
    private let blackLevel: Int
    private let middle: Int
    /// Pictures of the usual kind (8 bits, one color value for four pixels) are converted
    /// with 5 bits of fraction in between; the others are rounded once.
    private let isCoarse: Bool

    init(matrixCoefficients: Int, isFullRange: Bool, bitDepth: Int, isCoarse: Bool) {
        let (red, blue) = switch matrixCoefficients {
        case 1: (0.2126, 0.0722)
        case 9: (0.2627, 0.0593)
        default: (0.299, 0.114)
        }
        let green = 1 - red - blue
        let steps = Double(1 << (bitDepth - 8))
        let maximum = Double(1 << bitDepth - 1)
        let brightness = isFullRange ? 255 / maximum : 255 / (219 * steps)
        let color = isFullRange ? (isCoarse ? 255.0 / 254 : 255 / maximum) : 255 / (224 * steps)
        self.isCoarse = isCoarse
        let one = isCoarse ? 0x1p13 : 0x1p30
        factors = [
            brightness, color * 2 * (1 - red), -color * 2 * (1 - red) * red / green,
            -color * 2 * (1 - blue) * blue / green, color * 2 * (1 - blue),
        ].map { Int(($0 * one + 0.5).rounded(.down)) }
        blackLevel = isFullRange ? 0 : 16 << (bitDepth - 8)
        middle = 128 << (bitDepth - 8)
    }

    /// Red, green and blue.
    @inline(__always)
    func convert(_ y: Int, _ cb: Int, _ cr: Int) -> (UInt8, UInt8, UInt8) {
        func term(_ value: Int, _ factor: Int) -> Int {
            let product = value * factors[factor]
            return isCoarse ? (product + 128) >> 8 : product
        }
        func byte(_ sum: Int) -> UInt8 {
            let value = isCoarse ? (sum + 16) >> 5 : (sum + 1 << 29) >> 30
            return UInt8(min(max(value, 0), 255))
        }
        let y = term(y - blackLevel, 0), cb = cb - middle, cr = cr - middle
        return (byte(y + term(cr, 1)), byte(y + term(cr, 2) + term(cb, 3)), byte(y + term(cb, 4)))
    }

    func gray(_ y: Int) -> UInt8 {
        // Without rounding in between, which could only matter for limited range.
        convert(y, middle, middle).0
    }
}
