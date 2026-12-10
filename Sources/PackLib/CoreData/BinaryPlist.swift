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
    /// A 4-byte real (an NSNumber made from a `Float`).
    case float(Float)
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
        case let (.float(a), .float(b)): a.bitPattern == b.bitPattern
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
        case .float(let value): hasher.combine(9); hasher.combine(value.bitPattern)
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

}

/// A value in the tree given to `BinaryPlistWriter`, with the identity of the object it
/// stands for. CoreFoundation shares objects by pointer, not by value: two equal strings
/// that were different objects are written twice. Nodes with the same `identity` (and
/// equal values) stand for the same object.
struct PlistNode: Sendable {
    enum Value: Sendable {
        case scalar(OrderedPlist)
        case array([PlistNode])
        case dictionary([(PlistNode, PlistNode)])
    }

    var value: Value
    /// 0 for the default object of a value (constants, interned strings, tagged numbers).
    var identity: Int = 0

    static func string(_ value: String, identity: Int = 0) -> PlistNode {
        PlistNode(value: .scalar(.string(value)), identity: identity)
    }
    static func integer(_ value: Int64, identity: Int = 0) -> PlistNode {
        PlistNode(value: .scalar(.integer(value)), identity: identity)
    }
    static func real(_ value: Double, identity: Int = 0) -> PlistNode {
        PlistNode(value: .scalar(.real(value)), identity: identity)
    }
    static func bool(_ value: Bool) -> PlistNode { PlistNode(value: .scalar(.bool(value))) }
    static func data(_ value: Data, identity: Int = 0) -> PlistNode {
        PlistNode(value: .scalar(.data(value)), identity: identity)
    }
    static func uid(_ value: UInt64) -> PlistNode { PlistNode(value: .scalar(.uid(value))) }
    static func array(_ items: [PlistNode]) -> PlistNode { PlistNode(value: .array(items)) }
    static func dictionary(_ pairs: [(PlistNode, PlistNode)]) -> PlistNode {
        PlistNode(value: .dictionary(pairs))
    }

    init(value: Value, identity: Int = 0) {
        self.value = value
        self.identity = identity
    }

    /// A tree whose equal scalars are all one object.
    init(_ plist: OrderedPlist) {
        switch plist {
        case .array(let items): value = .array(items.map(PlistNode.init))
        case .dictionary(let pairs): value = .dictionary(pairs.map { (PlistNode($0.0), PlistNode($0.1)) })
        default: value = .scalar(plist)
        }
    }
}

/// Writes `bplist00` files the way CoreFoundation's `__CFBinaryPlistWrite` does: objects
/// are numbered depth first (a dictionary's keys, then its values), scalars are shared, and
/// integer and reference sizes are the smallest that fit.
/// Writes `bplist00` files the way CoreFoundation's `__CFBinaryPlistWrite` does: objects
/// are numbered depth first (a dictionary's keys, then its values). A string, number or data
/// object is written once and shared. Booleans and keyed-archiver UIDs are written again on
/// every visit, but references point to the first copy. Integer and reference sizes are the
/// smallest that fit.
enum BinaryPlistWriter {
    static func data(_ root: OrderedPlist) -> Data {
        data(PlistNode(root))
    }

    static func data(_ root: PlistNode) -> Data {
        struct Key: Hashable {
            var value: OrderedPlist
            var identity: Int
        }
        var objects: [OrderedPlist] = []
        var refs: [[Int]] = []
        var first: [Key: Int] = [:]

        @discardableResult
        func flatten(_ node: PlistNode) -> Int {
            switch node.value {
            case .scalar(let value):
                let key = Key(value: value, identity: node.identity)
                let repeated: Bool
                switch value {
                case .bool, .uid: repeated = true
                default: repeated = false
                }
                if !repeated, let existing = first[key] { return existing }
                let index = objects.count
                objects.append(value)
                refs.append([])
                if let existing = first[key] { return existing }
                first[key] = index
                return index
            case .array(let items):
                let index = objects.count
                objects.append(.array([]))
                refs.append([])
                refs[index] = items.map { flatten($0) }
                return index
            case .dictionary(let pairs):
                let index = objects.count
                objects.append(.dictionary([]))
                refs.append([])
                let keys = pairs.map { flatten($0.0) }
                let values = pairs.map { flatten($0.1) }
                refs[index] = keys + values
                return index
            }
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

    private static func write( // swiftlint:disable:this cyclomatic_complexity
        _ object: OrderedPlist, refs: [Int], refSize: Int, to out: inout Data
    ) {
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
        case .float(let value):
            out.append(0x22)
            appendBigEndian(UInt64(value.bitPattern), size: 4, to: &out)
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
        case .array:
            writeMarker(0xA0, count: refs.count, to: &out)
            for ref in refs { appendBigEndian(UInt64(ref), size: refSize, to: &out) }
        case .dictionary:
            writeMarker(0xD0, count: refs.count / 2, to: &out)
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
