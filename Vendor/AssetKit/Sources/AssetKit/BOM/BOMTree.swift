import Foundation

/// Writes a BOM B+ tree.
///
/// Layout (big-endian unless noted):
/// - Tree header block: `'tree' u32`, `version u32`, `childBlockID u32`,
///   `blockSize u32`, `pathCount u32`, `isPathInternal u8`.
/// - Each node block: header of `isLeaf u16`, `count u16`, `forwardLink u32`,
///   `backwardLink u32`, followed by `count` entries of `{ valueBlockID u32, keyBlockID u32 }`.
///
/// For v1 catalogs we expect to write small trees that fit in a single leaf,
/// so this writer emits exactly one leaf node.
struct BOMTree {
    struct Entry {
        var key: Data
        var value: Data
    }

    /// Entry whose key is stored INLINE in the leaf (as a u32) instead of
    /// pointing to a separate key block. Used by trees with
    /// `isPathInternal = true` -- notably `BITMAPKEYS`.
    struct InlineKeyEntry {
        var key: UInt32
        var value: Data
    }

    static let treeMagic: UInt32 = 0x74726565 // 'tree'

    /// The tree header and its leaf, which come right after each other in the file, before
    /// the entries.
    let headerID: UInt32
    private let leafID: UInt32

    init(in bom: inout BOMWriter) {
        headerID = bom.reserveBlock()
        leafID = bom.reserveBlock()
    }

    /// Adds the tree's entries, sorted by key. Each key comes before its value, in the order
    /// of `entries`, like in actool's files; the leaf is sorted by key, for binary search.
    func fill(_ entries: [Entry], in bom: inout BOMWriter) {
        let added = entries.map { entry in
            (key: entry.key, keyID: bom.addBlock(entry.key), valueID: bom.addBlock(entry.value))
        }
        let sorted = added.sorted { Self.byteCompare($0.key, $1.key) < 0 }

        // Leaf node block, padded to blockSize. macOS 26.4+'s assetutil reads
        // the leaf as a `blockSize`-sized stream and faults with
        // `BOMStreamGetDataPointer buffer overflow` if the underlying block is
        // shorter; older assetutil silently tolerated a short leaf.
        let blockSize: UInt32 = 4096
        var leaf = Self.leaf(entries: sorted.map { ($0.valueID, $0.keyID) })
        // BOM trees whose keys all have the same length store them inline:
        // the header gives that length and actool follows the leaf entries
        // with 4 zero bytes and a copy of every key, sizing the leaf
        // blockSize + the total key length. With keys of different lengths
        // (image names in FACETKEYS, appearance names), the header says
        // 0xFFFFFFFF and the leaf has no copy. App Store Connect reads keys
        // through this copy when the length is fixed: without it, or with a
        // fixed length on keys that differ, it reports the app icon as
        // missing (ITMS-90022, 90023, 91111).
        let keyLengths = Set(sorted.map(\.key.count))
        let fixedKeyLength: Int? = keyLengths.count == 1 ? keyLengths.first : nil
        var leafSize = Int(blockSize)
        if let fixedKeyLength {
            leaf.writeZeros(4)
            for entry in sorted { leaf.write(entry.key) }
            leafSize += sorted.count * fixedKeyLength
        }
        leaf.writeZeros(max(0, leafSize - leaf.offset))
        bom.setBlock(leafID, to: leaf.data)

        // App Store Connect never finishes processing a build whose catalog
        // leaves the key length at 0: the upload stays in PROCESSING with no
        // error.
        bom.setBlock(headerID, to: header(
            blockSize: blockSize, count: sorted.count,
            keysAreInline: false, keyLength: fixedKeyLength.map { UInt32($0) } ?? 0xFFFF_FFFF
        ))
    }

    /// Adds entries that carry an inline u32 key (the `isPathInternal = true`
    /// form): the leaf has the key itself (typically a NameIdentifier) instead
    /// of the ID of a key block.
    func fill(_ entries: [InlineKeyEntry], blockSize: UInt32, in bom: inout BOMWriter) {
        // Sort by key value; CoreUI binary-searches on the inline u32.
        let sorted = entries.sorted { $0.key < $1.key }
        var leaf = Self.leaf(entries: sorted.map { (bom.addBlock($0.value), $0.key) })
        leaf.writeZeros(max(0, Int(blockSize) - leaf.offset))
        bom.setBlock(leafID, to: leaf.data)
        bom.setBlock(headerID, to: header(
            blockSize: blockSize, count: sorted.count, keysAreInline: true, keyLength: 0
        ))
    }

    private static func leaf(entries: [(value: UInt32, key: UInt32)]) -> ByteWriter {
        var leaf = ByteWriter()
        leaf.writeBE(UInt16(1))                     // isLeaf
        leaf.writeBE(UInt16(entries.count))         // count
        leaf.writeBE(UInt32(0))                     // forwardLink
        leaf.writeBE(UInt32(0))                     // backwardLink
        for entry in entries {
            leaf.writeBE(entry.value)
            leaf.writeBE(entry.key)
        }
        return leaf
    }

    /// Tree header block, 29 bytes like actool's.
    private func header(blockSize: UInt32, count: Int, keysAreInline: Bool, keyLength: UInt32) -> Data {
        var header = ByteWriter()
        header.writeBE(Self.treeMagic)
        header.writeBE(UInt32(1))                   // version
        header.writeBE(leafID)                      // childBlockID
        header.writeBE(blockSize)
        header.writeBE(UInt32(count))               // pathCount
        header.write(byte: keysAreInline ? 1 : 0)   // isPathInternal
        header.writeBE(keyLength)
        header.writeZeros(4)                        // reserved
        return header.data
    }

    static func byteCompare(_ a: Data, _ b: Data) -> Int {
        let count = min(a.count, b.count)
        for i in 0..<count {
            let av = a[a.index(a.startIndex, offsetBy: i)]
            let bv = b[b.index(b.startIndex, offsetBy: i)]
            if av != bv { return av < bv ? -1 : 1 }
        }
        if a.count != b.count { return a.count < b.count ? -1 : 1 }
        return 0
    }
}
