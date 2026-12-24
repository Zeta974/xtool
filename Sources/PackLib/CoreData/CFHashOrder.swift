import Foundation

/// The order in which a CoreFoundation dictionary or set of strings enumerates its keys.
///
/// Apple's tools write property lists from `CFDictionary`s, whose key order comes from
/// `CFBasicHash`: each key goes into bucket `CFHash(key) % size` (the next free one when
/// taken), the table grows to the next prime size when it's full, and enumeration walks
/// the buckets in order. Replaying the insertions gives the same order.
enum CFHashOrder {
    static let sizes: [Int] = [
        0, 3, 7, 13, 23, 41, 71, 127, 191, 251, 383, 631, 1087, 1723, 2803, 4523, 7351, 11959,
        19447, 31231, 50683, 81919, 132607, 214519, 346607, 561109, 907759, 1468927,
    ]
    static let capacities: [Int] = [
        0, 3, 6, 11, 19, 32, 52, 85, 118, 155, 237, 390, 672, 1065, 1732, 2795, 4543, 7391,
        12019, 19302, 31324, 50629, 81956, 132580, 214215, 346784, 561026, 907847,
    ]

    /// The enumeration order of a dictionary whose keys were added in `insertionOrder`.
    static func order(_ insertionOrder: [String]) -> [String] {
        var sizeIndex = 0
        var table: [String?] = []
        var count = 0
        for key in insertionOrder {
            if count + 1 > capacities[sizeIndex] {
                while capacities[sizeIndex] < count + 1 { sizeIndex += 1 }
                let existing = table.compactMap { $0 }
                table = Array(repeating: nil, count: sizes[sizeIndex])
                for old in existing { place(old, in: &table) }
            }
            place(key, in: &table)
            count += 1
        }
        return table.compactMap { $0 }
    }

    /// The enumeration order of a dictionary made with all of its keys at once, such as a copy.
    static func copyOrder(_ keys: [String]) -> [String] {
        guard let size = zip(capacities, sizes).first(where: { $0.0 >= keys.count })?.1 else { return keys }
        var table = [String?](repeating: nil, count: size)
        for key in keys { place(key, in: &table) }
        return table.compactMap { $0 }
    }

    private static func place(_ key: String, in table: inout [String?]) {
        var bucket = Int(hash(key) % UInt64(table.count))
        while table[bucket] != nil { bucket = (bucket + 1) % table.count }
        table[bucket] = key
    }

    /// `CFHash` of a string (`__CFStrHashCharacters` in CFString.c).
    static func hash(_ string: String) -> UInt64 {
        let characters = Array(string.utf16)
        let length = characters.count
        guard length > 96 else { return hash(characters[...], length: length) }
        let middle = length >> 1
        let sample = characters[..<32] + characters[(middle - 16)..<(middle + 16)] + characters[(length - 32)...]
        return hash(sample, length: length)
    }

    /// The hash of the characters that count of a string with this length.
    static func hash(_ characters: ArraySlice<UInt16>, length: Int) -> UInt64 {
        var result = UInt64(length)
        var rest = characters
        while rest.count >= 4 {
            let four = rest.prefix(4).reduce(0) { $0 &* 257 &+ UInt64($1) }
            result = result &* 67_503_105 &+ four
            rest = rest.dropFirst(4)
        }
        for character in rest { result = result &* 257 &+ UInt64(character) }
        return result &+ (result << UInt64(length & 31))
    }
}

/// The keys of an `NSMutableDictionary` in the order it enumerates them. Copies keep the order.
///
/// Its buckets are those of `CFBasicHash`, but it adds a new key before it grows, if there is
/// still a free bucket.
struct MutableDictionaryKeys {
    private var sizeIndex = 0
    private var table: [String?] = []
    private var count = 0

    var ordered: [String] { table.compactMap { $0 } }

    init(_ keys: [String] = []) {
        for key in keys { insert(key) }
    }

    /// The enumeration order of a dictionary whose keys were added in `insertionOrder`.
    static func order(_ insertionOrder: [String]) -> [String] {
        MutableDictionaryKeys(insertionOrder).ordered
    }

    mutating func insert(_ key: String) {
        guard !table.contains(key) else { return }
        count += 1
        guard count > CFHashOrder.capacities[sizeIndex] else { return place(key) }
        let isFull = !table.contains(nil)
        if !isFull { place(key) }
        let existing = ordered
        sizeIndex += 1
        table = Array(repeating: nil, count: CFHashOrder.sizes[sizeIndex])
        for old in existing { place(old) }
        if isFull { place(key) }
    }

    private mutating func place(_ key: String) {
        var bucket = Int(CFHashOrder.hash(key) % UInt64(table.count))
        while table[bucket] != nil { bucket = (bucket + 1) % table.count }
        table[bucket] = key
    }
}

/// The keys of the dictionary that Core Data copied from Mac OS X 10.5's CoreFoundation
/// (`_PF_Leopard_CFDictionary`), in the order it enumerates them.
struct LeopardDictionaryKeys {
    private var table: [String?] = []
    private var count = 0
    private var capacity = 0

    var ordered: [String] { table.compactMap { $0 } }

    init(_ keys: [String] = []) {
        for key in keys { insert(key) }
    }

    mutating func insert(_ key: String) {
        guard !table.contains(key) else { return }
        if count == capacity {
            capacity = 3 << Self.bitWidth(capacity / 3)
            let existing = ordered
            table = Array(repeating: nil, count: 4 << Self.bitWidth((capacity - 1) / 3))
            for old in existing { place(old) }
        }
        place(key)
        count += 1
    }

    private static func bitWidth(_ value: Int) -> Int { Int.bitWidth - value.leadingZeroBitCount }

    private mutating func place(_ key: String) {
        var bucket = Int(Self.mix(UInt32(truncatingIfNeeded: CFHashOrder.hash(key)))) & (table.count - 1)
        while table[bucket] != nil { bucket = (bucket + 1) % table.count }
        table[bucket] = key
    }

    /// Its sizes are powers of two, so it spreads the hash with Bob Jenkins' function first.
    private static func mix(_ hash: UInt32) -> UInt32 {
        var first = hash &- 1
        var second = (0x4b61_6e65 &- hash) ^ (first << 8)
        var third = 2 &- hash &- second
        third ^= second >> 13
        first = (first &- second &- third) ^ (third >> 12)
        second = (second &- third &- first) ^ (first << 16)
        third = (third &- first &- second) ^ (second >> 5)
        first = (first &- second &- third) ^ (third >> 3)
        second = (second &- third &- first) ^ (first << 10)
        first = third &- first &- second
        return first ^ (second >> 15)
    }
}

/// The dictionary that Core Data copied from Mac OS X 10.4's CoreFoundation (`PF_Tiger_CFDictionary`).
enum TigerDictionaryOrder {
    private static let sizes: [(capacity: Int, buckets: Int)] = [
        (4, 5), (8, 11), (17, 23), (29, 41), (47, 67), (76, 113), (123, 199), (199, 317),
        (322, 521), (521, 839), (843, 1361), (1364, 2207), (2207, 3571), (3571, 5779),
    ]

    /// The enumeration order of a dictionary made for this many keys.
    static func order(_ keys: [String]) -> [String] {
        let buckets = sizes.first { keys.count <= $0.capacity }?.buckets ?? sizes.last!.buckets
        var table = [String?](repeating: nil, count: max(buckets, keys.count))
        for key in keys {
            var bucket = Int(hash(key)) % table.count
            while table[bucket] != nil { bucket = (bucket + 1) % table.count }
            table[bucket] = key
        }
        return table.compactMap { $0 }
    }

    private static func hash(_ key: String) -> UInt32 {
        let characters = Array(key.utf16)
        let sample = characters.count < 24 ? characters[...] : characters[..<8] + characters[(characters.count - 16)...]
        return UInt32(truncatingIfNeeded: CFHashOrder.hash(sample, length: characters.count))
    }
}
