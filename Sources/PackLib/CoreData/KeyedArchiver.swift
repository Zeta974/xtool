import Foundation

/// An object to archive the way Foundation's `NSKeyedArchiver` does on Apple platforms.
final class ArchiveObject {
    let className: String
    /// Fields in the order the object encodes them; the order decides where the objects
    /// they reference land in `$objects`.
    var fields: [(key: String, value: ArchiveValue)]

    init(_ className: String, _ fields: [(key: String, value: ArchiveValue)] = []) {
        self.className = className
        self.fields = fields
    }
}

indirect enum ArchiveValue {
    /// A value stored in the object's dictionary itself (`encodeInt:`, `encodeBool:`, ...).
    case inline(PlistNode)
    /// An object (`encodeObject:`). nil is `$null`.
    case object(ArchiveObject?)
    /// An object encoded with `encodeConditionalObject:`: it only gets a number here, and is
    /// written where it's first encoded unconditionally.
    case conditional(ArchiveObject?)
    case string(String?)
    /// A string that gets an object of its own even when an equal one was written before.
    case freshString(String)
    case number(ArchiveNumber)
    /// An array of references stored in the object's dictionary (`NS.keys`, `NS.objects`).
    case references([ArchiveValue])

    static var null: ArchiveValue { .object(nil) }
}

/// An NSNumber stored in `$objects`.
enum ArchiveNumber: Hashable {
    /// An `int`.
    case integer(Int64)
    /// A `long long`, as predicates parse numbers.
    case longLong(Int64)
    case double(Double)
    case float(Float)
    case bool(Bool)

    /// Whether equal numbers are one object: Foundation keeps integers, and reals without a
    /// fraction, in the pointer itself. Other reals are a new object each time.
    var isTagged: Bool {
        switch self {
        case .integer, .longLong, .bool: true
        case .double(let value): value.rounded() == value
        case .float(let value): value.rounded() == value
        }
    }
}

/// Identities of the strings and numbers the archiver writes (see `PlistNode.identity`).
enum ArchiveIdentity {
    /// Dictionary keys: constant strings in Foundation's and Core Data's code.
    static let key = 1
    static let coreDataKey = 2
    /// Integers encoded with `encodeInt:`/`encodeInt32:` and NSNumbers made from `int`.
    static let int32 = 32
    /// Integers encoded with `encodeInteger:`/`encodeInt64:`.
    static let int64 = 0
}

/// What the archiver needs to know about each class: the order its dictionary's keys were
/// inserted in (which decides the order they're written in), and its class chain.
struct ArchiveClass: Sendable {
    var keyInsertionOrder: [String]
    var chain: [String]
}

/// Writes `NSKeyedArchiver` archives that match Apple's byte for byte, given the classes'
/// `ArchiveClass` descriptions.
struct KeyedArchiver {
    var classes: [String: ArchiveClass]
    /// Class names written as one shared string object; other class names are a new string
    /// each time they're written.
    var sharedClassNames: Set<String>

    private var objects: [PlistNode?] = [.string("$null")]
    private var objectUIDs: [ObjectIdentifier: Int] = [:]
    private var pending: [Int: ArchiveObject] = [:]
    private var stringUIDs: [String: Int] = [:]
    private var numberUIDs: [ArchiveNumber: Int] = [:]
    private var classUIDs: [String: Int] = [:]
    private var nextFreshIdentity = 1000
    /// Keeps archived objects alive so their identifiers stay unique.
    private var retained: [ArchiveObject] = []

    init(classes: [String: ArchiveClass], sharedClassNames: Set<String>) {
        self.classes = classes
        self.sharedClassNames = sharedClassNames
    }

    struct UnknownClassError: Error, CustomStringConvertible {
        var className: String
        var key: String?
        var description: String {
            if let key { return "the archiver doesn't know where \(className) puts '\(key)'" }
            return "the archiver doesn't know the class \(className)"
        }
    }

    mutating func archive(_ root: ArchiveObject) throws -> Data {
        try archive(.object(root))
    }

    mutating func archive(_ root: ArchiveValue) throws -> Data {
        let rootUID = try uid(for: root)
        let top = PlistNode.dictionary([
            (.string("$version", identity: ArchiveIdentity.key), .integer(100_000)),
            (.string("$archiver", identity: ArchiveIdentity.key), .string("NSKeyedArchiver")),
            (.string("$top", identity: ArchiveIdentity.key), .dictionary([
                (.string("root", identity: ArchiveIdentity.key), .uid(UInt64(rootUID))),
            ])),
            (.string("$objects", identity: ArchiveIdentity.key), .array(objects.map { $0 ?? .string("$null") })),
        ])
        return BinaryPlistWriter.data(top)
    }

    private mutating func uid(for value: ArchiveValue) throws -> Int {
        switch value {
        case .object(let object): try object.map { try uid(for: $0, conditional: false) } ?? 0
        case .conditional(let object): try object.map { try uid(for: $0, conditional: true) } ?? 0
        case .string(let string): if let string { uid(for: string) } else { 0 }
        case .freshString(let string): freshUID(for: string)
        case .number(let number): uid(for: number)
        case .inline, .references: preconditionFailure("not an object")
        }
    }

    private mutating func uid(for string: String) -> Int {
        if let existing = stringUIDs[string] { return existing }
        objects.append(.string(string))
        stringUIDs[string] = objects.count - 1
        return objects.count - 1
    }

    private mutating func freshUID(for string: String) -> Int {
        nextFreshIdentity += 1
        objects.append(.string(string, identity: nextFreshIdentity))
        return objects.count - 1
    }

    private mutating func uid(for number: ArchiveNumber) -> Int {
        if number.isTagged, let existing = numberUIDs[number] { return existing }
        var node: PlistNode = switch number {
        case .integer(let value): .integer(value, identity: ArchiveIdentity.int32)
        case .longLong(let value): .integer(value, identity: ArchiveIdentity.int64)
        case .double(let value): .real(value)
        case .float(let value): PlistNode(value: .scalar(.float(value)))
        case .bool(let value): .bool(value)
        }
        if !number.isTagged {
            nextFreshIdentity += 1
            node.identity = nextFreshIdentity
        }
        objects.append(node)
        numberUIDs[number] = objects.count - 1
        return objects.count - 1
    }

    private mutating func uid(for object: ArchiveObject, conditional: Bool) throws -> Int {
        let id = ObjectIdentifier(object)
        if let existing = objectUIDs[id] {
            if !conditional, let waiting = pending[existing] {
                try encode(waiting, as: existing)
            }
            return existing
        }
        retained.append(object)
        objects.append(nil)
        let uid = objects.count - 1
        objectUIDs[id] = uid
        if conditional {
            pending[uid] = object
        } else {
            try encode(object, as: uid)
        }
        return uid
    }

    private mutating func encode(_ object: ArchiveObject, as uid: Int) throws {
        pending[uid] = nil
        guard let info = classes[object.className] else { throw UnknownClassError(className: object.className) }
        var values: [String: PlistNode] = [:]
        for (key, value) in object.fields {
            guard info.keyInsertionOrder.contains(key) else {
                throw UnknownClassError(className: object.className, key: key)
            }
            switch value {
            case .inline(var node):
                if case .scalar(.data) = node.value {
                    // Every encoded buffer is an object of its own.
                    nextFreshIdentity += 1
                    node.identity = nextFreshIdentity
                }
                values[key] = node
            case .references(let items):
                var refs: [PlistNode] = []
                for item in items { refs.append(.uid(UInt64(try self.uid(for: item)))) }
                values[key] = .array(refs)
            default:
                values[key] = .uid(UInt64(try self.uid(for: value)))
            }
        }
        values["$class"] = .uid(UInt64(try classUID(object.className, info)))
        let keys = CFHashOrder.order(info.keyInsertionOrder.filter { values[$0] != nil })
        objects[uid] = .dictionary(keys.map { key in
            // Core Data has its own copy of a key that Foundation uses for expressions.
            let ownKey = object.className == "NSExpressionDescription" && key == "NSExpressionType"
            return (.string(key, identity: ownKey ? ArchiveIdentity.coreDataKey : ArchiveIdentity.key), values[key]!)
        })
    }

    private mutating func classUID(_ name: String, _ info: ArchiveClass) throws -> Int {
        if let existing = classUIDs[name] { return existing }
        func nameNode(_ name: String) -> PlistNode {
            if sharedClassNames.contains(name) { return .string(name) }
            nextFreshIdentity += 1
            return .string(name, identity: nextFreshIdentity)
        }
        objects.append(.dictionary([
            (.string("$classname", identity: ArchiveIdentity.key), nameNode(name)),
            (.string("$classes", identity: ArchiveIdentity.key), .array(info.chain.map(nameNode))),
        ]))
        classUIDs[name] = objects.count - 1
        return objects.count - 1
    }
}
