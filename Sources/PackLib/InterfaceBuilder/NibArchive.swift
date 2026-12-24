import Foundation

/// A compiled nib in the `NIBArchive` format, as UIKit's `UINibEncoder` writes it.
///
/// Xcode's `ibtool` writes iOS nibs with `UINibEncoder`: either its own subclass in Xcode
/// (the "local nib encoder", which adds `IBUINibLNEVersionKey` and an `LNE` trailer) or UIKit's
/// in a simulator. Both share the layout and ordering rules that `encode()` replays:
///
/// - The root object (an `NSObject`, id 0) holds the nib's top keys. Encoding an object
///   reference appends the reference, then encodes the object (depth first) if it is new, so
///   objects are numbered and values are appended in that order.
/// - The file groups values by object. The key table lists every key once, in the order an
///   `NSMutableSet` enumerates them after they were added in value order (`NibKeySetOrder`).
/// - Classes are listed in order of first use, then the fallback classes some of them name
///   (`UIColor` → `NSColor`, `UIFont` → `NSFont`), sorted by name.
struct NibArchive {
    /// An archived object. Objects are shared by identity, as in the encoder.
    final class Object {
        let className: String
        var values: [(key: String, value: Value)]

        init(_ className: String, _ values: [(key: String, value: Value)] = []) {
            self.className = className
            self.values = values
        }
    }

    enum Value {
        case integer(Int64)
        case bool(Bool)
        case float(Float)
        case double(Double)
        case data(Data)
        case `nil`
        case object(Object)
        /// An object that something else archives (`encodeConditionalObject(_:forKey:)`).
        case reference(Object)
    }

    /// The root object's values, in encoding order.
    var rootValues: [(key: String, value: Value)]
    /// Whether to write the local nib encoder's `LNE` trailer.
    var localNibEncoding = false

    /// Fallback classes the encoder records for these classes (`classFallbacksForKeyedArchiver`).
    static let classFallbacks: [String: [String]] = [
        "UIColor": ["NSColor"],
        "UIFont": ["NSFont"],
        "UITableViewCellContentView": ["UIView"],
        "_UILayoutGuide": ["UIView"],
        "_UILayoutSupportConstraint": ["NSLayoutConstraint"],
    ]

    func encode() -> Data {
        // Replay UINibEncoder: number objects and append values in encoding order.
        var objects: [Object] = []
        var objectIDs: [ObjectIdentifier: Int] = [:]
        var values: [(scope: Int, key: String, value: Value)] = []
        func encodeValues(_ list: [(key: String, value: Value)], scope: Int) {
            for (key, value) in list {
                values.append((scope, key, value))
                if case .object(let object) = value, objectIDs[ObjectIdentifier(object)] == nil {
                    let id = objects.count + 1
                    objectIDs[ObjectIdentifier(object)] = id
                    objects.append(object)
                    encodeValues(object.values, scope: id)
                }
            }
        }
        encodeValues(rootValues, scope: 0)

        let keys = NibKeySetOrder.order(values.map(\.key))
        let keyIndex = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, $0) })

        var classes: [String] = []
        var classIndex: [String: Int] = [:]
        func classID(_ name: String) -> Int {
            if let index = classIndex[name] { return index }
            classIndex[name] = classes.count
            classes.append(name)
            return classes.count - 1
        }
        let objectClasses = (["NSObject"] + objects.map(\.className)).map(classID)
        for fallback in classes.flatMap({ Self.classFallbacks[$0] ?? [] }).sorted() { _ = classID(fallback) }

        // Values grouped by object (a stable sort keeps the encoding order within an object).
        var byScope = Array(repeating: [(key: String, value: Value)](), count: objects.count + 1)
        for value in values { byScope[value.scope].append((value.key, value.value)) }

        var objectBytes = Data()
        var start = 0
        for (index, scoped) in byScope.enumerated() {
            Self.appendVarint(objectClasses[index], to: &objectBytes)
            Self.appendVarint(scoped.isEmpty ? 0 : start, to: &objectBytes)
            Self.appendVarint(scoped.count, to: &objectBytes)
            start += scoped.count
        }
        var keyBytes = Data()
        for key in keys {
            let utf8 = Data(key.utf8)
            Self.appendVarint(utf8.count, to: &keyBytes)
            keyBytes.append(utf8)
        }
        var valueBytes = Data()
        for scoped in byScope {
            for (key, value) in scoped {
                Self.appendVarint(keyIndex[key]!, to: &valueBytes)
                Self.append(value, objectIDs: objectIDs, to: &valueBytes)
            }
        }
        var classBytes = Data()
        for name in classes {
            let extras = (Self.classFallbacks[name] ?? []).compactMap { classIndex[$0] }
            let utf8 = Data(name.utf8) + [0]
            Self.appendVarint(utf8.count, to: &classBytes)
            Self.appendVarint(extras.count, to: &classBytes)
            for extra in extras { Self.appendLE(UInt32(bitPattern: Int32(extra)), to: &classBytes) }
            classBytes.append(utf8)
        }

        var data = Data("NIBArchive".utf8)
        let objectsOffset = 50
        let keysOffset = objectsOffset + objectBytes.count
        let valuesOffset = keysOffset + keyBytes.count
        let classesOffset = valuesOffset + valueBytes.count
        let header: [Int] = [
            1, 10, objects.count + 1, objectsOffset, keys.count, keysOffset,
            values.count, valuesOffset, classes.count, classesOffset,
        ]
        for field in header { Self.appendLE(UInt32(field), to: &data) }
        data.append(objectBytes)
        data.append(keyBytes)
        data.append(valueBytes)
        data.append(classBytes)
        if localNibEncoding { data.append(Data("LNE".utf8) + [0]) }
        return data
    }

    private static func append(_ value: Value, objectIDs: [ObjectIdentifier: Int], to data: inout Data) {
        switch value {
        case .integer(let int):
            // UINibEncoder only narrows non-negative values: -1 is written as a full Int64.
            if int < 0 {
                data.append(3)
                appendLE(UInt64(bitPattern: int), to: &data)
            } else if let small = Int8(exactly: int) {
                data.append(0)
                data.append(UInt8(bitPattern: small))
            } else if let small = Int16(exactly: int) {
                data.append(1)
                appendLE(UInt16(bitPattern: small), to: &data)
            } else if let small = Int32(exactly: int) {
                data.append(2)
                appendLE(UInt32(bitPattern: small), to: &data)
            } else {
                data.append(3)
                appendLE(UInt64(bitPattern: int), to: &data)
            }
        case .bool(let bool):
            data.append(bool ? 5 : 4)
        case .float(let float):
            data.append(6)
            appendLE(float.bitPattern, to: &data)
        case .double(let double):
            data.append(7)
            appendLE(double.bitPattern, to: &data)
        case .data(let bytes):
            data.append(8)
            appendVarint(bytes.count, to: &data)
            data.append(bytes)
        case .nil:
            data.append(9)
        case .object(let object), .reference(let object):
            data.append(10)
            appendLE(UInt32(objectIDs[ObjectIdentifier(object)]!), to: &data)
        }
    }

    /// NIBArchive's variable-length integers: 7 bits at a time, low first; the high bit marks
    /// the last byte.
    static func appendVarint(_ value: Int, to data: inout Data) {
        var rest = value
        while true {
            let low = UInt8(rest & 0x7F)
            rest >>= 7
            if rest == 0 {
                data.append(low | 0x80)
                return
            }
            data.append(low)
        }
    }

    private static func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
}

extension NibArchive {
    /// Reads a nib back into an object graph (to compare compiled nibs and in tests).
    init(reading data: Data) throws { // swiftlint:disable:this cyclomatic_complexity
        let bytes = [UInt8](data)
        guard bytes.count >= 50, bytes.starts(with: Array("NIBArchive".utf8)) else { throw NibArchiveError.notANib }
        func u32(_ offset: Int) -> Int {
            Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
        }
        var position = 0
        func varint() throws -> Int {
            var result = 0
            var shift = 0
            while true {
                guard position < bytes.count else { throw NibArchiveError.truncated }
                let byte = bytes[position]
                position += 1
                result |= Int(byte & 0x7F) << shift
                shift += 7
                if byte & 0x80 != 0 { return result }
            }
        }
        func take(_ count: Int) throws -> [UInt8] {
            guard position + count <= bytes.count else { throw NibArchiveError.truncated }
            defer { position += count }
            return Array(bytes[position ..< position + count])
        }
        func little<T: FixedWidthInteger>(_: T.Type) throws -> T {
            try take(MemoryLayout<T>.size).reversed().reduce(T.zero) { $0 << 8 | T($1) }
        }
        let header = (0 ..< 10).map { u32(10 + 4 * $0) }
        position = header[5]
        var keys: [String] = []
        for _ in 0 ..< header[4] { keys.append(String(decoding: try take(try varint()), as: UTF8.self)) }
        position = header[9]
        var classNames: [String] = []
        for _ in 0 ..< header[8] {
            let length = try varint()
            let extras = try varint()
            _ = try take(4 * extras)
            classNames.append(String(decoding: try take(length).prefix { $0 != 0 }, as: UTF8.self))
        }
        position = header[3]
        var objectEntries: [(className: String, start: Int, count: Int)] = []
        for _ in 0 ..< header[2] {
            objectEntries.append((classNames[try varint()], try varint(), try varint()))
        }
        let objects = objectEntries.map { Object($0.className) }
        position = header[7]
        var values: [(key: String, value: Value)] = []
        for _ in 0 ..< header[6] {
            let key = keys[try varint()]
            let type = try take(1)[0]
            let value: Value
            switch type {
            case 0: value = .integer(Int64(Int8(bitPattern: try take(1)[0])))
            case 1: value = .integer(Int64(Int16(bitPattern: try little(UInt16.self))))
            case 2: value = .integer(Int64(Int32(bitPattern: try little(UInt32.self))))
            case 3: value = .integer(Int64(bitPattern: try little(UInt64.self)))
            case 4: value = .bool(false)
            case 5: value = .bool(true)
            case 6: value = .float(Float(bitPattern: try little(UInt32.self)))
            case 7: value = .double(Double(bitPattern: try little(UInt64.self)))
            case 8: value = .data(Data(try take(try varint())))
            case 9: value = .nil
            case 10: value = .object(objects[Int(try little(UInt32.self))])
            default: throw NibArchiveError.unknownValueType(type)
            }
            values.append((key, value))
        }
        for (object, entry) in zip(objects, objectEntries) {
            object.values = Array(values[entry.start ..< entry.start + entry.count])
        }
        rootValues = objects.first?.values ?? []
        localNibEncoding = bytes.count >= 4 && bytes.suffix(4) == Array("LNE".utf8) + [0]
    }
}

enum NibArchiveError: Error, CustomStringConvertible {
    case notANib
    case truncated
    case unknownValueType(UInt8)

    var description: String {
        switch self {
        case .notANib: "not a NIBArchive file"
        case .truncated: "the nib is truncated"
        case .unknownValueType(let type): "unknown nib value type \(type)"
        }
    }
}

/// The order in which `NSMutableSet` (`__NSSetM`) enumerates strings added in a given order:
/// how `UIWriteArchiveToData` orders a nib's key table.
///
/// Same CFString hash and prime sizes as `CFHashOrder`, with linear probing, but the set
/// grows differently: when full it grows before adding, otherwise it adds the key and then
/// grows once the count passes the capacity (re-adding keys in bucket order). Checked against
/// macOS's NSMutableSet for every step of 700 insertions.
enum NibKeySetOrder {
    private static let sizes: [Int] = [
        3, 7, 13, 23, 41, 71, 127, 191, 251, 383, 631, 1087, 1723, 2803, 4523, 7351, 11959,
        19447, 31231, 50683, 81919, 132607, 214519, 346607, 561109, 907759, 1468927,
    ]
    private static let capacities: [Int] = [
        3, 7, 12, 20, 33, 53, 86, 119, 156, 238, 391, 673, 1066, 1733, 2796, 4544, 7392,
        12020, 19303, 31325, 50630, 81957, 132581, 214216, 346785, 561027, 907848,
    ]

    static func order(_ insertionOrder: [String]) -> [String] {
        var sizeIndex = 0
        var table = [String?](repeating: nil, count: sizes[0])
        var members = Set<String>()
        func grow() {
            let existing = table.compactMap { $0 }
            sizeIndex += 1
            table = Array(repeating: nil, count: sizes[sizeIndex])
            for key in existing { place(key, in: &table) }
        }
        for key in insertionOrder where members.insert(key).inserted {
            if members.count - 1 == table.count { grow() }
            place(key, in: &table)
            if members.count > capacities[sizeIndex] { grow() }
        }
        return table.compactMap { $0 }
    }

    private static func place(_ key: String, in table: inout [String?]) {
        var bucket = Int(CFHashOrder.hash(key) % UInt64(table.count))
        while table[bucket] != nil { bucket = (bucket + 1) % table.count }
        table[bucket] = key
    }
}
