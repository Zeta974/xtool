import Foundation

/// BITMAPKEYS tree: per-asset descriptors that CoreUI consults during
/// UIImage(named:) resolution. actool (Xcode 26.6) writes one for every asset,
/// colors too.
///
/// Structure (verified against actool's reference Assets.car, Xcode 26 /
/// CoreUI 970):
/// - The tree is `isPathInternal = true` and uses a `blockSize` of 1024.
/// - Each leaf entry's "key" slot is an INLINE u32 NameIdentifier (not a
///   block pointer like other trees).
/// - Each value is a descriptor `(1, 0, byteCount, attributeCount)` followed
///   by one u32 per KEYFORMAT attribute. Appearance, identifier, element and
///   part are 0xFFFFFFFF, and every other attribute is a mask with bit
///   `1 << value` set for each value the asset's renditions use.
///
/// Without this tree present, `UIImage(named:)` returns nil on device even
/// though `assetutil --info` parses the file cleanly and FACETKEYS/RENDITIONS
/// resolve correctly. SpringBoard's appicon-render path does NOT depend on
/// BITMAPKEYS (the home icon still renders via the loose-PNG fallback).
enum BitmapKeys {
    static func descriptor(keys: [RenditionKey], attributes: [AttributeID]) -> Data {
        var w = ByteWriter()
        w.writeLE(UInt32(1))
        w.writeLE(UInt32(0))
        w.writeLE(UInt32(4 * (attributes.count + 1)))
        w.writeLE(UInt32(attributes.count))
        for attribute in attributes {
            switch attribute {
            case .appearance, .identifier, .element, .part:
                w.writeLE(UInt32.max)
            default:
                w.writeLE(keys.reduce(UInt32(0)) { $0 | 1 << bit(of: $1.value(for: attribute), in: attribute) })
            }
        }
        return w.data
    }

    /// The iPhone heights 568, 667 and 736 (with the numbers actool gives them), 1792, 2436 and 2688.
    private static let subtypeBits: [UInt16: UInt32] = [568: 1, 569: 2, 570: 3, 1792: 16, 2436: 11, 2688: 12]

    /// The bit that stands for a value: the value itself, unless it's too large for that.
    private static func bit(of value: UInt16, in attribute: AttributeID) -> UInt32 {
        switch attribute {
        case .localization: value == 0 ? 0 : 1
        case .subtype: subtypeBits[value] ?? (value == 0 ? 0 : 1)
        default: UInt32(value)
        }
    }

    /// The order in which actool writes the assets' descriptors, given the assets' identifiers
    /// in the order of their first renditions.
    ///
    /// actool goes through a dictionary with the identifiers as keys, so this does what
    /// Foundation's does: a hash table with linear probing that grows when it's full enough.
    static func order(of identifiers: [UInt16]) -> [UInt16] {
        var table: [UInt16?] = []
        var level = 0
        func insert(_ identifier: UInt16) {
            var index = Int(UInt64(identifier) * 2_654_435_761 % UInt64(table.count))
            while table[index] != nil { index = (index + 1) % table.count }
            table[index] = identifier
        }
        for (count, identifier) in identifiers.enumerated() {
            if table.isEmpty || count == tableSizes[level].capacity {
                if !table.isEmpty { level += 1 }
                let old = table.compactMap { $0 }
                table = Array(repeating: nil, count: tableSizes[level].buckets)
                old.forEach(insert)
            }
            insert(identifier)
        }
        return table.compactMap { $0 }
    }

    /// CFBasicHash's table sizes, and how many keys each one holds before it grows.
    private static let tableSizes: [(capacity: Int, buckets: Int)] = [
        (3, 3), (6, 7), (11, 13), (19, 23), (32, 41), (52, 71), (85, 127), (118, 191), (155, 251),
        (237, 383), (390, 631), (672, 1087), (1065, 1723), (1732, 2803), (2795, 4523), (4543, 7351),
        (7391, 11959), (12019, 19447), (19302, 31231), (31324, 50683), (50629, 81919), (81956, 132_607),
    ]
}
