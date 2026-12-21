import Foundation

/// The order in which a CoreFoundation dictionary or set of strings enumerates its keys.
///
/// Apple's tools write property lists from `CFDictionary`s, whose key order comes from
/// `CFBasicHash`: each key goes into bucket `CFHash(key) % size` (the next free one when
/// taken), the table grows to the next prime size when it's full, and enumeration walks
/// the buckets in order. Replaying the insertions gives the same order.
enum CFHashOrder {
    private static let sizes: [Int] = [
        0, 3, 7, 13, 23, 41, 71, 127, 191, 251, 383, 631, 1087, 1723, 2803, 4523, 7351, 11959,
        19447, 31231, 50683, 81919, 132607, 214519, 346607, 561109, 907759, 1468927,
    ]
    private static let capacities: [Int] = [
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

    private static func place(_ key: String, in table: inout [String?]) {
        var bucket = Int(hash(key) % UInt64(table.count))
        while table[bucket] != nil { bucket = (bucket + 1) % table.count }
        table[bucket] = key
    }

    /// `CFHash` of a string (`__CFStrHashCharacters` in CFString.c).
    static func hash(_ string: String) -> UInt64 {
        let characters = Array(string.utf16)
        let length = characters.count
        var result = UInt64(length)
        func four(_ index: Int) {
            let chunk = ((UInt64(characters[index]) &* 257 &+ UInt64(characters[index + 1])) &* 257
                &+ UInt64(characters[index + 2])) &* 257 &+ UInt64(characters[index + 3])
            result = result &* 67_503_105 &+ chunk
        }
        if length <= 96 {
            var index = 0
            while index + 4 <= length { four(index); index += 4 }
            while index < length { result = result &* 257 &+ UInt64(characters[index]); index += 1 }
        } else {
            for start in [0, (length >> 1) - 16, length - 32] {
                for index in stride(from: start, to: start + 32, by: 4) { four(index) }
            }
        }
        return result &+ (result << UInt64(length & 31))
    }
}
