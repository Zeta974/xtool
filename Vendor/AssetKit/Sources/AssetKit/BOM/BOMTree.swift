import Foundation

/// Writes a BOM B+ tree.
///
/// Layout (big-endian unless noted):
/// - Tree header block: `'tree' u32`, `version u32`, `childBlockID u32`,
///   `blockSize u32`, `pathCount u32`, `isPathInternal u8`.
/// - Each node block: header of `isLeaf u16`, `count u16`, `forwardLink u32`,
///   `backwardLink u32`, followed by `count` entries of `{ valueBlockID u32, keyBlockID u32 }`.
///
/// A node of `blockSize` bytes has room for `(blockSize - 12) / 8` entries. One more splits it
/// in two, like in actool's files (Xcode 26.6); the header then points to an internal node,
/// whose entries are `{ childBlockID u32, last key of that child u32 }`, followed by the ID of
/// the last child.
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

    private struct NodeEntry {
        var key: Data
        /// The ID of the key's block, or the key itself when keys are inline.
        var keySlot: UInt32
        /// The ID of the value's block, or of the child node.
        var value: UInt32
    }

    private struct Node {
        var isLeaf: Bool
        /// Sorted by key.
        var entries: [NodeEntry] = []
        /// The child with the keys after those of `entries`, in an internal node.
        var lastChild: UInt32 = 0
        var next: UInt32 = 0
        var previous: UInt32 = 0
    }

    /// The tree header and its first leaf, which come right after each other in the file, before
    /// the entries.
    let headerID: UInt32
    private let firstLeafID: UInt32

    init(in bom: inout BOMWriter) {
        headerID = bom.reserveBlock()
        firstLeafID = bom.reserveBlock()
    }

    /// Adds the tree's entries, in the order of `entries`, like in actool's files: each key
    /// comes before its value, and the blocks of new nodes come right after the entry that
    /// filled up a node.
    func fill(_ entries: [Entry], in bom: inout BOMWriter) {
        // BOM trees whose keys all have the same length store them inline:
        // the header gives that length and actool follows the entries of a node
        // with 4 bytes and a copy of every key, sizing the node
        // blockSize + the total key length. With keys of different lengths
        // (image names in FACETKEYS, appearance names), the header says
        // 0xFFFFFFFF and the nodes have no copy. App Store Connect reads keys
        // through this copy when the length is fixed: without it, or with a
        // fixed length on keys that differ, it reports the app icon as
        // missing (ITMS-90022, 90023, 91111).
        let keyLengths = Set(entries.map(\.key.count))
        let fixedKeyLength = keyLengths.count == 1 ? keyLengths.first : nil
        // App Store Connect never finishes processing a build whose catalog
        // leaves the key length at 0: the upload stays in PROCESSING with no
        // error.
        build(
            blockSize: 4096, count: entries.count,
            keysAreInline: false, keyLength: fixedKeyLength.map { UInt32($0) } ?? 0xFFFF_FFFF, in: &bom
        ) { index, bom in
            let entry = entries[index]
            let keyID = bom.addBlock(entry.key)
            return NodeEntry(key: entry.key, keySlot: keyID, value: bom.addBlock(entry.value))
        }
    }

    /// Adds entries that carry an inline u32 key (the `isPathInternal = true`
    /// form): the leaves have the key itself (typically a NameIdentifier) instead
    /// of the ID of a key block.
    func fill(_ entries: [InlineKeyEntry], blockSize: Int, in bom: inout BOMWriter) {
        build(blockSize: blockSize, count: entries.count, keysAreInline: true, keyLength: 0, in: &bom) { index, bom in
            let entry = entries[index]
            var key = ByteWriter()
            key.writeBE(entry.key)
            return NodeEntry(key: key.data, keySlot: entry.key, value: bom.addBlock(entry.value))
        }
    }

    private func build(
        blockSize: Int, count: Int, keysAreInline: Bool, keyLength: UInt32,
        in bom: inout BOMWriter, addEntry: (Int, inout BOMWriter) -> NodeEntry
    ) {
        let capacity = (blockSize - 12) / 8
        var nodes = [firstLeafID: Node(isLeaf: true)]
        var root = firstLeafID

        for index in 0..<count {
            let entry = addEntry(index, &bom)
            var path: [UInt32] = []
            var id = root
            while let node = nodes[id], !node.isLeaf {
                path.append(id)
                let position = Self.position(of: entry.key, in: node.entries)
                id = position < node.entries.count ? node.entries[position].value : node.lastChild
            }
            nodes[id]!.entries.insert(entry, at: Self.position(of: entry.key, in: nodes[id]!.entries))

            while nodes[id]!.entries.count > capacity {
                let right = bom.reserveBlock()
                let separator = Self.split(id, newID: right, in: &nodes)
                if let parent = path.popLast() {
                    Self.insertChild(right, after: id, separator: separator, into: &nodes[parent]!)
                    id = parent
                } else {
                    root = bom.reserveBlock()
                    var separator = separator
                    separator.value = id
                    nodes[root] = Node(isLeaf: false, entries: [separator], lastChild: right)
                    id = root
                }
            }
        }

        for (id, node) in nodes {
            bom.setBlock(id, to: Self.data(
                for: node, blockSize: blockSize, copiesKeys: !keysAreInline && keyLength != 0xFFFF_FFFF
            ))
        }
        bom.setBlock(headerID, to: Self.header(
            rootID: root, blockSize: blockSize, count: count, keysAreInline: keysAreInline, keyLength: keyLength
        ))
    }

    /// The index of the first entry whose key isn't before `key`.
    private static func position(of key: Data, in entries: [NodeEntry]) -> Int {
        var low = 0
        var high = entries.count
        while low < high {
            let middle = (low + high) / 2
            if byteCompare(entries[middle].key, key) < 0 { low = middle + 1 } else { high = middle }
        }
        return low
    }

    /// Moves the second half of a node to a new one, and returns the last key of the first half.
    ///
    /// The split of internal nodes, which takes over 8000 assets, wasn't checked against actool.
    private static func split(_ id: UInt32, newID: UInt32, in nodes: inout [UInt32: Node]) -> NodeEntry {
        var left = nodes[id]!
        var right = Node(isLeaf: left.isLeaf)
        let half = (left.entries.count + 1) / 2
        right.entries = Array(left.entries[half...])
        left.entries.removeSubrange(half...)
        let separator = left.entries[half - 1]
        if left.isLeaf {
            right.next = left.next
            right.previous = id
            if left.next != 0 { nodes[left.next]!.previous = newID }
            left.next = newID
        } else {
            right.lastChild = left.lastChild
            left.lastChild = left.entries.removeLast().value
        }
        nodes[id] = left
        nodes[newID] = right
        return separator
    }

    /// Adds the new right half of `child` to its parent.
    private static func insertChild(
        _ right: UInt32, after child: UInt32, separator: NodeEntry, into parent: inout Node
    ) {
        var separator = separator
        separator.value = child
        if let index = parent.entries.firstIndex(where: { $0.value == child }) {
            parent.entries[index].value = right
            parent.entries.insert(separator, at: index)
        } else {
            parent.entries.append(separator)
            parent.lastChild = right
        }
    }

    /// A node's block. macOS 26.4+'s assetutil reads the leaf as a `blockSize`-sized
    /// stream and faults with `BOMStreamGetDataPointer buffer overflow` if the underlying
    /// block is shorter; older assetutil silently tolerated a short leaf.
    private static func data(for node: Node, blockSize: Int, copiesKeys: Bool) -> Data {
        var block = ByteWriter()
        block.writeBE(UInt16(node.isLeaf ? 1 : 0))
        block.writeBE(UInt16(node.entries.count))
        block.writeBE(node.next)
        block.writeBE(node.previous)
        for entry in node.entries {
            block.writeBE(entry.value)
            block.writeBE(entry.keySlot)
        }
        block.writeBE(node.lastChild)
        var size = blockSize
        if copiesKeys {
            for entry in node.entries {
                block.write(entry.key)
                size += entry.key.count
            }
        }
        block.writeZeros(max(0, size - block.offset))
        return block.data
    }

    /// Tree header block, 29 bytes like actool's.
    private static func header(
        rootID: UInt32, blockSize: Int, count: Int, keysAreInline: Bool, keyLength: UInt32
    ) -> Data {
        var header = ByteWriter()
        header.writeBE(treeMagic)
        header.writeBE(UInt32(1))                   // version
        header.writeBE(rootID)                      // childBlockID
        header.writeBE(UInt32(blockSize))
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
