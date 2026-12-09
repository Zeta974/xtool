import Foundation

/// A property list value whose dictionaries keep their key order, so it can be written
/// byte for byte like Apple's CoreFoundation writes it (`bplist00`).
///
/// `PropertyListSerialization` can't do that: dictionary order there comes from hashing,
/// and differs between Darwin and Linux.
indirect enum OrderedPlist: Sendable, Hashable {
    case string(String)
    case integer(Int64)
    case real(Double)
    case bool(Bool)
    case data(Data)
    case date(Double)
    /// An NSKeyedArchiver object reference (`CF$UID`).
    case uid(UInt64)
    case array([OrderedPlist])
    case dictionary([(OrderedPlist, OrderedPlist)])

    static func == (lhs: OrderedPlist, rhs: OrderedPlist) -> Bool {
        switch (lhs, rhs) {
        case let (.string(a), .string(b)): a == b
        case let (.integer(a), .integer(b)): a == b
        case let (.real(a), .real(b)): a.bitPattern == b.bitPattern
        case let (.bool(a), .bool(b)): a == b
        case let (.data(a), .data(b)): a == b
        case let (.date(a), .date(b)): a.bitPattern == b.bitPattern
        case let (.uid(a), .uid(b)): a == b
        case let (.array(a), .array(b)): a == b
        case let (.dictionary(a), .dictionary(b)):
            a.count == b.count && zip(a, b).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default: false
        }
    }

    func hash(into hasher: inout Hasher) {
        switch self {
        case .string(let value): hasher.combine(0); hasher.combine(value)
        case .integer(let value): hasher.combine(1); hasher.combine(value)
        case .real(let value): hasher.combine(2); hasher.combine(value.bitPattern)
        case .bool(let value): hasher.combine(3); hasher.combine(value)
        case .data(let value): hasher.combine(4); hasher.combine(value)
        case .date(let value): hasher.combine(5); hasher.combine(value.bitPattern)
        case .uid(let value): hasher.combine(6); hasher.combine(value)
        case .array(let value): hasher.combine(7); hasher.combine(value)
        case .dictionary(let value):
            hasher.combine(8)
            for (key, item) in value { hasher.combine(key); hasher.combine(item) }
        }
    }

    /// Scalars are written once and shared, like CoreFoundation does; collections never are.
    fileprivate var isUniqued: Bool {
        switch self {
        case .array, .dictionary: false
        default: true
        }
    }
}

/// Writes `bplist00` files the way CoreFoundation's `__CFBinaryPlistWrite` does: objects
/// are numbered depth first (a dictionary's keys, then its values), scalars are shared, and
/// integer and reference sizes are the smallest that fit.
enum BinaryPlistWriter {
    static func data(_ root: OrderedPlist) -> Data {
        var objects: [OrderedPlist] = []
        var uniqued: [OrderedPlist: Int] = [:]
        var refs: [[Int]] = []

        @discardableResult
        func flatten(_ value: OrderedPlist) -> Int {
            if value.isUniqued, let existing = uniqued[value] { return existing }
            let index = objects.count
            objects.append(value)
            refs.append([])
            if value.isUniqued { uniqued[value] = index }
            switch value {
            case .array(let items):
                refs[index] = items.map { flatten($0) }
            case .dictionary(let pairs):
                let keys = pairs.map { flatten($0.0) }
                let values = pairs.map { flatten($0.1) }
                refs[index] = keys + values
            default:
                break
            }
            return index
        }
        flatten(root)

        let refSize = byteCount(UInt64(objects.count))
        var out = Data("bplist00".utf8)
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(out.count)
            write(object, refs: refs[index], refSize: refSize, to: &out)
        }
        let offsetTableOffset = out.count
        let offsetSize = byteCount(UInt64(offsetTableOffset))
        for offset in offsets {
            appendBigEndian(UInt64(offset), size: offsetSize, to: &out)
        }
        out.append(contentsOf: [0, 0, 0, 0, 0, 0, UInt8(offsetSize), UInt8(refSize)])
        appendBigEndian(UInt64(objects.count), size: 8, to: &out)
        appendBigEndian(0, size: 8, to: &out)
        appendBigEndian(UInt64(offsetTableOffset), size: 8, to: &out)
        return out
    }

    private static func write(_ object: OrderedPlist, refs: [Int], refSize: Int, to out: inout Data) {
        switch object {
        case .string(let string):
            if string.allSatisfy(\.isASCII) {
                let bytes = Array(string.utf8)
                writeMarker(0x50, count: bytes.count, to: &out)
                out.append(contentsOf: bytes)
            } else {
                let units = Array(string.utf16)
                writeMarker(0x60, count: units.count, to: &out)
                for unit in units { appendBigEndian(UInt64(unit), size: 2, to: &out) }
            }
        case .integer(let value):
            writeInteger(value, to: &out)
        case .real(let value):
            out.append(0x23)
            appendBigEndian(value.bitPattern, size: 8, to: &out)
        case .bool(let value):
            out.append(value ? 0x09 : 0x08)
        case .data(let data):
            writeMarker(0x40, count: data.count, to: &out)
            out.append(data)
        case .date(let value):
            out.append(0x33)
            appendBigEndian(value.bitPattern, size: 8, to: &out)
        case .uid(let value):
            let size = byteCount(value)
            out.append(0x80 | UInt8(size - 1))
            appendBigEndian(value, size: size, to: &out)
        case .array(let items):
            writeMarker(0xA0, count: items.count, to: &out)
            for ref in refs { appendBigEndian(UInt64(ref), size: refSize, to: &out) }
        case .dictionary(let pairs):
            writeMarker(0xD0, count: pairs.count, to: &out)
            for ref in refs { appendBigEndian(UInt64(ref), size: refSize, to: &out) }
        }
    }

    private static func writeMarker(_ type: UInt8, count: Int, to out: inout Data) {
        if count < 15 {
            out.append(type | UInt8(count))
        } else {
            out.append(type | 0x0F)
            writeInteger(Int64(count), to: &out)
        }
    }

    private static func writeInteger(_ value: Int64, to out: inout Data) {
        if value < 0 {
            out.append(0x13)
            appendBigEndian(UInt64(bitPattern: value), size: 8, to: &out)
            return
        }
        let size = byteCount(UInt64(value))
        out.append(0x10 | UInt8(size.trailingZeroBitCount))
        appendBigEndian(UInt64(value), size: size, to: &out)
    }

    /// 1, 2, 4 or 8: the smallest size that holds `value`.
    private static func byteCount(_ value: UInt64) -> Int {
        if value <= 0xFF { return 1 }
        if value <= 0xFFFF { return 2 }
        if value <= 0xFFFF_FFFF { return 4 }
        return 8
    }

    private static func appendBigEndian(_ value: UInt64, size: Int, to out: inout Data) {
        for shift in stride(from: (size - 1) * 8, through: 0, by: -8) {
            out.append(UInt8(truncatingIfNeeded: value >> UInt64(shift)))
        }
    }
}
