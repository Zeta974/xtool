import Foundation

/// Converts an RGB profile's pixels to extended sRGB with the fixed-point arithmetic Xcode
/// uses: 12-bit linear values, a 14-bit matrix, a 12-bit result. Gives Xcode 26.6's exact
/// pixels, 8-bit and wide, for the AppIconProbe Display P3 icon (1024 colors).
struct ExtendedSRGBConverter: Sendable {
    /// Whether the profile holds colors sRGB can't show. actool then adds a 16-bit copy.
    let isWide: Bool

    /// 4096 is 1.0.
    private static let one = 4096
    /// Linear results outside -1...2 are clamped, far more than any profile needs.
    private static let linearRange = -one...2 * one
    /// sRGB-encoded value of each linear one in `linearRange`.
    private static let encoded: [Int32] = linearRange.map { linear in
        Int32((SourceColor.encodeSRGB(Double(linear) / Double(one)) * Double(one) + 0.5).rounded(.down))
    }

    /// sRGB's primaries as in Apple's sRGB profile (s15Fixed16 numbers).
    private static let sRGBToXYZ: [[Double]] = [
        [28578, 25241, 9376], [14581, 46981, 3972], [912, 6362, 46799],
    ].map { row in row.map { Double($0) / 65536 } }

    /// Linear value of each 16-bit source value, per channel.
    private let linear: [[Int32]]
    private let matrix: [Int32]

    init(toXYZ: [[Double]], curves: [ToneCurve]) {
        linear = curves.map { curve in
            (0...65535).map { Int32((curve.decode(Double($0) / 65535) * Double(Self.one) + 0.5).rounded(.down)) }
        }
        let toSRGB = SourceColor.invert(Self.whiteNormalized(Self.sRGBToXYZ))
        let source = Self.whiteNormalized(toXYZ)
        matrix = toSRGB.flatMap { row in
            (0..<3).map { column in
                let value = (0..<3).reduce(0) { $0 + row[$1] * source[$1][column] }
                return Int32((value * 16384).rounded())
            }
        }
        // A color sRGB can show has no negative part; leave room for rounding in sRGB-like profiles.
        isWide = matrix.contains { $0 < -64 }
    }

    /// Scales each row so that white (1, 1, 1) is exactly the D50 white point.
    private static func whiteNormalized(_ matrix: [[Double]]) -> [[Double]] {
        zip(matrix, [0.9642, 1, 0.8249]).map { row, white in
            let scale = white / row.reduce(0, +)
            return row.map { $0 * scale }
        }
    }

    /// The color in extended sRGB, 4096 being 1.0. Values outside 0...4096 aren't in sRGB.
    func convert(_ red: UInt16, _ green: UInt16, _ blue: UInt16) -> (red: Int32, green: Int32, blue: Int32) {
        let r = linear[0][Int(red)], g = linear[1][Int(green)], b = linear[2][Int(blue)]
        func channel(_ row: Int) -> Int32 {
            let sum = r * matrix[row] + g * matrix[row + 1] + b * matrix[row + 2]
            let value = min(max(Int((sum + 8192) >> 14), Self.linearRange.lowerBound), Self.linearRange.upperBound)
            return Self.encoded[value - Self.linearRange.lowerBound]
        }
        return (channel(0), channel(3), channel(6))
    }

    static func byte(_ value: Int32) -> UInt8 {
        UInt8((min(max(value, 0), Int32(one)) * 255 + Int32(one / 2)) >> 12)
    }

    /// A half-precision float's bits, rounded to nearest even. (`Float16` doesn't exist on Intel Macs.)
    static func halfBits(_ value: Float) -> UInt16 {
        let sign: UInt16 = value.sign == .minus ? 0x8000 : 0
        let magnitude = abs(value)
        // Below 2^-14 halves are subnormal: multiples of 2^-24.
        guard magnitude >= 0x1p-14 else {
            return sign | UInt16((magnitude * 0x1p24).rounded(.toNearestOrEven))
        }
        let exponent = Int(magnitude.exponent)
        let fraction = (magnitude.significand * 1024).rounded(.toNearestOrEven)
        // A fraction of 2048 carries into the exponent.
        return sign | UInt16((exponent + 14) << 10 + Int(fraction))
    }

    /// The value of a finite half-precision float.
    static func value(halfBits bits: UInt16) -> Float {
        let exponent = Int(bits >> 10 & 0x1F), fraction = Float(bits & 0x3FF)
        let magnitude = exponent == 0
            ? fraction * 0x1p-24
            : Float(sign: .plus, exponent: exponent - 15, significand: 1 + fraction / 1024)
        return bits & 0x8000 == 0 ? magnitude : -magnitude
    }
}
