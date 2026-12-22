import Foundation

/// Converts PNG pixels that carry color information (an embedded ICC profile or a
/// gAMA chunk) to sRGB, as actool does before it stores an image's 8-bit rendition.
///
/// Checked against Xcode 26.6 (ColorProbe reference): a Display P3 PNG's
/// (0, 200, 0) is stored as (0, 204, 0), Adobe RGB's as (0, 201, 0), a gray
/// gamma 2.2 profile's 64 / 192 as 62 / 193, and colors outside sRGB are clipped.
/// Untagged PNGs and PNGs with an sRGB chunk are taken as sRGB and left alone.
///
/// Profiles supported: RGB matrix/TRC profiles (rXYZ/gXYZ/bXYZ with curv or para
/// curves), which is what Display P3, Adobe RGB and most exported PNGs carry, and
/// gray profiles (kTRC). Anything else (LUT-based profiles, CMYK) is read as sRGB.
enum SourceColor: Sendable {
    /// Pixels are sRGB already.
    case sRGB
    /// An RGB matrix profile.
    case rgb(ExtendedSRGBConverter)
    /// A gray profile's tone curve: gray decodes to luminance Y.
    case gray(ToneCurve)
    /// A PNG gAMA chunk: stored value = linear ^ gamma.
    case gamma(Double)

    /// Reads the color information of a PNG: the ICC profile wins over gAMA, like
    /// in ColorSync, and an sRGB chunk means sRGB.
    init(iccProfile: [UInt8]?, gamma: Double?, hasSRGBChunk: Bool) {
        if let iccProfile, let parsed = Self.parse(icc: iccProfile) {
            self = parsed
        } else if !hasSRGBChunk, let gamma, gamma > 0, abs(gamma - 0.45455) > 0.0001 {
            self = .gamma(gamma)
        } else {
            self = .sRGB
        }
    }

    var isSRGB: Bool {
        if case .sRGB = self { return true }
        return false
    }

    /// Converts one pixel (16-bit components, unpremultiplied) to 8-bit sRGB, clipping
    /// colors sRGB can't show.
    func toSRGB(_ red: UInt16, _ green: UInt16, _ blue: UInt16) -> (UInt8, UInt8, UInt8) {
        func byte(_ linear: Double) -> UInt8 {
            UInt8((min(max(Self.encodeSRGB(linear), 0), 1) * 255).rounded())
        }
        func unit(_ value: UInt16) -> Double { Double(value) / 65535 }
        switch self {
        case .sRGB:
            return (UInt8(red >> 8), UInt8(green >> 8), UInt8(blue >> 8))
        case .gamma(let gamma):
            func decode(_ value: UInt16) -> Double { pow(unit(value), 1 / gamma) }
            return (byte(decode(red)), byte(decode(green)), byte(decode(blue)))
        case .gray(let curve):
            // Gray is luminance: same value in all three sRGB channels.
            return (
                byte(curve.decode(unit(red))), byte(curve.decode(unit(green))), byte(curve.decode(unit(blue)))
            )
        case .rgb(let converter):
            let color = converter.convert(red, green, blue)
            return (
                ExtendedSRGBConverter.byte(color.red), ExtendedSRGBConverter.byte(color.green),
                ExtendedSRGBConverter.byte(color.blue)
            )
        }
    }

    // MARK: - sRGB

    /// sRGB transfer function, mirrored for negative values (extended sRGB).
    static func encodeSRGB(_ v: Double) -> Double {
        let a = abs(v)
        let e = a <= 0.0031308 ? 12.92 * a : 1.055 * pow(a, 1 / 2.4) - 0.055
        return v < 0 ? -e : e
    }

    // MARK: - ICC

    private static func parse(icc data: [UInt8]) -> SourceColor? {
        guard data.count >= 132 else { return nil }
        func u32(_ o: Int) -> UInt32? {
            guard o >= 0, o + 4 <= data.count else { return nil }
            return data[o..<o + 4].reduce(0) { $0 << 8 | UInt32($1) }
        }
        let colorSpace = u32(16)
        guard let count = u32(128), count < 1000 else { return nil }
        var tags: [String: ArraySlice<UInt8>] = [:]
        for i in 0..<Int(count) {
            let base = 132 + 12 * i
            guard let sig = u32(base), let offset = u32(base + 4), let length = u32(base + 8),
                  Int(offset) + Int(length) <= data.count else { return nil }
            let name = String(decoding: withUnsafeBytes(of: sig.bigEndian) { Array($0) }, as: UTF8.self)
            tags[name] = data[Int(offset)..<Int(offset) + Int(length)]
        }
        // 'RGB ' and 'GRAY'
        if colorSpace == 0x5247_4220,
           let r = tags["rXYZ"].flatMap(xyz), let g = tags["gXYZ"].flatMap(xyz), let b = tags["bXYZ"].flatMap(xyz),
           let rc = tags["rTRC"].flatMap(ToneCurve.init), let gc = tags["gTRC"].flatMap(ToneCurve.init),
           let bc = tags["bTRC"].flatMap(ToneCurve.init) {
            let matrix = (0..<3).map { row in [r[row], g[row], b[row]] }
            return .rgb(ExtendedSRGBConverter(toXYZ: matrix, curves: [rc, gc, bc]))
        }
        if colorSpace == 0x4752_4159, let k = tags["kTRC"].flatMap(ToneCurve.init) {
            return .gray(k)
        }
        return nil
    }

    private static func xyz(_ tag: ArraySlice<UInt8>) -> [Double]? {
        let t = Array(tag)
        guard t.count >= 20, t[0..<4].elementsEqual("XYZ ".utf8) else { return nil }
        return (0..<3).map { s15Fixed16(t, 8 + 4 * $0) }
    }

    static func s15Fixed16(_ t: [UInt8], _ o: Int) -> Double {
        let raw = t[o..<o + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return Double(Int32(bitPattern: raw)) / 65536
    }

    // MARK: - Matrices

    static func invert(_ m: [[Double]]) -> [[Double]] {
        let a = m[0][0], b = m[0][1], c = m[0][2]
        let d = m[1][0], e = m[1][1], f = m[1][2]
        let g = m[2][0], h = m[2][1], i = m[2][2]
        let det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
        return [
            [(e * i - f * h) / det, (c * h - b * i) / det, (b * f - c * e) / det],
            [(f * g - d * i) / det, (a * i - c * g) / det, (c * d - a * f) / det],
            [(d * h - e * g) / det, (b * g - a * h) / det, (a * e - b * d) / det],
        ]
    }
}

/// An ICC tone curve (`curv` or `para`): decodes a stored value to linear light.
struct ToneCurve: Sendable {
    private enum Kind: Sendable {
        case identity
        case gamma(Double)
        case table([Double])
        /// ICC parametric curve, function types 0...4: g, a, b, c, d, e, f.
        case parametric(type: Int, [Double])
    }

    private let kind: Kind

    init?(_ tag: ArraySlice<UInt8>) {
        let t = Array(tag)
        guard t.count >= 12 else { return nil }
        let type = String(decoding: t[0..<4], as: UTF8.self)
        func u16(_ o: Int) -> Int { Int(t[o]) << 8 | Int(t[o + 1]) }
        switch type {
        case "curv":
            let n = t[8..<12].reduce(0) { $0 << 8 | Int($1) }
            guard t.count >= 12 + 2 * n else { return nil }
            switch n {
            case 0: kind = .identity
            case 1: kind = .gamma(Double(u16(12)) / 256)
            default: kind = .table((0..<n).map { Double(u16(12 + 2 * $0)) / 65535 })
            }
        case "para":
            let function = u16(8)
            let counts = [1, 3, 4, 5, 7]
            guard function < counts.count, t.count >= 12 + 4 * counts[function] else { return nil }
            let p = (0..<counts[function]).map { SourceColor.s15Fixed16(t, 12 + 4 * $0) }
            kind = .parametric(type: function, p)
        default:
            return nil
        }
    }

    /// Decodes a value, mirrored for negatives.
    func decode(_ value: Double) -> Double {
        let x = abs(value)
        let y: Double
        switch kind {
        case .identity:
            y = x
        case .gamma(let g):
            y = pow(x, g)
        case .table(let table):
            let pos = min(max(x, 0), 1) * Double(table.count - 1)
            let i = min(Int(pos), table.count - 2)
            let f = pos - Double(i)
            y = table[i] * (1 - f) + table[i + 1] * f
        case .parametric(let type, let p):
            let g = p[0]
            switch type {
            case 0:
                y = pow(x, g)
            case 1:
                y = x >= -p[2] / p[1] ? pow(p[1] * x + p[2], g) : 0
            case 2:
                y = x >= -p[2] / p[1] ? pow(p[1] * x + p[2], g) + p[3] : p[3]
            case 3:
                y = x >= p[4] ? pow(p[1] * x + p[2], g) : p[3] * x
            default:
                y = x >= p[4] ? pow(p[1] * x + p[2], g) + p[5] : p[3] * x + p[6]
            }
        }
        return value < 0 ? -y : y
    }
}
