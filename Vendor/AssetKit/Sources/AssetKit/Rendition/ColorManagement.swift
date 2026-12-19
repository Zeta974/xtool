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
    /// `toXYZ` maps linear RGB to PCS XYZ (D50); `curves` decode each channel.
    case rgb(toXYZ: [[Double]], curves: [ToneCurve])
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

    /// Converts one pixel (components 0...1, unpremultiplied) to sRGB, unclipped:
    /// values outside 0...1 are colors sRGB can't show.
    func toSRGB(red: Double, green: Double, blue: Double) -> (Double, Double, Double) {
        switch self {
        case .sRGB:
            return (red, green, blue)
        case .gamma(let gamma):
            let decode = { (v: Double) in Self.signedPow(v, 1 / gamma) }
            return (Self.encodeSRGB(decode(red)), Self.encodeSRGB(decode(green)), Self.encodeSRGB(decode(blue)))
        case .gray(let curve):
            // Gray is luminance: same value in all three sRGB channels.
            let r = Self.encodeSRGB(curve.decode(red))
            let g = Self.encodeSRGB(curve.decode(green))
            let b = Self.encodeSRGB(curve.decode(blue))
            return (r, g, b)
        case .rgb(let toXYZ, let curves):
            let lin = [curves[0].decode(red), curves[1].decode(green), curves[2].decode(blue)]
            let xyz = Self.multiply(toXYZ, lin)
            let srgb = Self.multiply(Self.xyzD50ToSRGB, xyz)
            return (Self.encodeSRGB(srgb[0]), Self.encodeSRGB(srgb[1]), Self.encodeSRGB(srgb[2]))
        }
    }

    // MARK: - sRGB

    /// sRGB primaries adapted to D50 (Bradford), as in ICC sRGB profiles, inverted:
    /// PCS XYZ to linear sRGB.
    static let xyzD50ToSRGB: [[Double]] = invert([
        [0.4360747, 0.3850649, 0.1430804],
        [0.2225045, 0.7168786, 0.0606169],
        [0.0139322, 0.0971045, 0.7141733],
    ])

    /// sRGB transfer function, mirrored for negative values (extended sRGB).
    static func encodeSRGB(_ v: Double) -> Double {
        let a = abs(v)
        let e = a <= 0.0031308 ? 12.92 * a : 1.055 * pow(a, 1 / 2.4) - 0.055
        return v < 0 ? -e : e
    }

    static func signedPow(_ v: Double, _ p: Double) -> Double {
        v < 0 ? -pow(-v, p) : pow(v, p)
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
            return .rgb(toXYZ: matrix, curves: [rc, gc, bc])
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

    static func multiply(_ m: [[Double]], _ v: [Double]) -> [Double] {
        m.map { row in row[0] * v[0] + row[1] * v[1] + row[2] * v[2] }
    }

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
