import Foundation

/// Reads files from the APFS volume in a ``DiskImage``, as Apple's "File System Reference" describes it.
///
/// Knows what Apple's toolchain images need: one volume without encryption, also a sealed one.
final class APFSVolume {
    typealias InvalidError = XcodeArchive.InvalidError

    enum Kind { case folder, file, link }

    struct Item {
        var name: String
        var kind: Kind
        fileprivate var id: UInt64
    }

    /// The kinds of records in the volume's tree
    private enum Record: UInt64 {
        case inode = 3, attribute = 4, extent = 8, item = 9
    }

    private struct Tree {
        var root: UInt64
        /// Whether nodes are named by where they are. Otherwise the volume's object map knows.
        var isPhysical: Bool
    }

    private let image: DiskImage
    private var blockSize = 4096
    private var objects: Tree?
    private var files = Tree(root: 0, isPhysical: false)
    /// Sealed volumes list where files are in a tree of its own.
    private var extents: Tree?
    private var hasHashedNames = false
    private var nodes: [UInt64: Node] = [:]

    static let rootFolder = Item(name: "", kind: .folder, id: 2)

    init(image: DiskImage) throws {
        self.image = image
        let container = try newestContainer()
        let containerObjects = try objectMap(at: container.little(at: 160, as: UInt64.self))
        guard let place = try place(of: container.little(at: 184, as: UInt64.self), in: containerObjects) else {
            throw Self.damaged()
        }
        let volume = try block(place)
        guard volume[32..<36] == Data("APSB".utf8) else { throw Self.damaged() }
        let features = volume.little(at: 56, as: UInt64.self)
        hasHashedNames = features & 0x9 != 0 // ignores case, or how accents are written
        let physical: UInt32 = 0x4000_0000
        objects = try objectMap(at: volume.little(at: 128, as: UInt64.self))
        files = Tree(
            root: volume.little(at: 136, as: UInt64.self),
            isPhysical: volume.little(at: 116, as: UInt32.self) & physical != 0
        )
        if features & 0x20 != 0 {
            extents = Tree(
                root: volume.little(at: 1032, as: UInt64.self),
                isPhysical: volume.little(at: 1040, as: UInt32.self) & physical != 0
            )
        }
        // The next ones belong to the volume.
        nodes = [:]
    }

    /// - Parameter line: Tells which check failed, since nobody else can open these images on an iPhone.
    private static func damaged(_ line: Int = #line) -> InvalidError {
        InvalidError(description: "The volume in the disk image is damaged (\(line)).")
    }

    // MARK: - Files

    func items(in folder: Item) throws -> [Item] {
        try records(.item, of: folder.id).compactMap { key, value in
            // The name's length and hash, or only its length, and then the name, which ends with a zero
            let start = hasHashedNames ? 12 : 10
            let length = hasHashedNames
                ? Int(key.little(at: 8, as: UInt32.self) & 0x3FF) : Int(key.little(at: 8, as: UInt16.self))
            guard length > 0, key.count >= start + length, value.count >= 18 else { throw Self.damaged() }
            let kind: Kind
            switch value.little(at: 16, as: UInt16.self) & 0xF {
            case 4: kind = .folder
            case 8: kind = .file
            case 10: kind = .link
            default: return nil
            }
            let name = String(decoding: key.dropFirst(start).prefix(length - 1), as: UTF8.self)
            guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else { throw Self.damaged() }
            return Item(name: name, kind: kind, id: value.little(at: 0, as: UInt64.self))
        }
    }

    func item(_ name: String, in folder: Item) throws -> Item? {
        try items(in: folder).first { $0.name == name }
    }

    /// Where a symbolic link leads
    func target(of link: Item) throws -> String {
        for (key, value) in try records(.attribute, of: link.id) {
            guard key.count > 10, value.count >= 4 else { throw Self.damaged() }
            let name = key.dropFirst(10).prefix { $0 != 0 }
            guard name == Data("com.apple.fs.symlink".utf8) else { continue }
            let size = Int(value.little(at: 2, as: UInt16.self))
            return String(decoding: value.dropFirst(4).prefix(size).prefix { $0 != 0 }, as: UTF8.self)
        }
        throw Self.damaged()
    }

    /// A file that can be read in parts
    struct File {
        fileprivate struct Extent {
            var offset: UInt64
            var size: UInt64
            /// The first block on the disk, or 0 if this part was never written
            var block: UInt64
        }

        private(set) var size: UInt64
        fileprivate var extents: [Extent]
        fileprivate var volume: APFSVolume

        func read(at offset: UInt64, count: Int) throws -> Data {
            guard offset <= size, UInt64(count) <= size - offset else { throw APFSVolume.damaged() }
            var result = Data()
            result.reserveCapacity(count)
            while result.count < count {
                let position = offset + UInt64(result.count)
                guard let extent = extents.last(where: { $0.offset <= position }),
                      position - extent.offset < extent.size else { throw APFSVolume.damaged() }
                let start = position - extent.offset
                let part = Int(min(UInt64(count - result.count), extent.size - start))
                result.append(extent.block == 0 ? Data(count: part) : try volume.image.read(
                    at: extent.block * UInt64(volume.blockSize) + start, count: part
                ))
            }
            return result
        }
    }

    func open(_ file: Item) throws -> File {
        guard let inode = try records(.inode, of: file.id).first?.value, inode.count >= 92 else { throw Self.damaged() }
        guard inode.little(at: 68, as: UInt32.self) & 0x20 == 0 else {
            throw InvalidError(description: "\(file.name) is compressed in an unknown way.")
        }
        let id = inode.little(at: 8, as: UInt64.self)
        var places = try records(.extent, of: id, in: extents).map { key, value in
            guard key.count >= 16, value.count >= 16 else { throw Self.damaged() }
            return File.Extent(
                offset: key.little(at: 8, as: UInt64.self),
                size: value.little(at: 0, as: UInt64.self) & 0xFF_FFFF_FFFF_FFFF,
                block: value.little(at: 8, as: UInt64.self)
            )
        }
        places.sort { $0.offset < $1.offset }
        return File(size: try size(in: inode), extents: places, volume: self)
    }

    /// The size is one of the fields that not every inode has.
    private func size(in inode: Data) throws -> UInt64 {
        guard inode.count >= 96 else { return 0 }
        let count = Int(inode.little(at: 92, as: UInt16.self))
        var position = 96 + count * 4
        for index in 0..<count {
            guard inode.count >= 100 + index * 4 else { throw Self.damaged() }
            let type = inode[inode.startIndex + 96 + index * 4]
            let length = Int(inode.little(at: 98 + index * 4, as: UInt16.self))
            guard inode.count >= position + length else { throw Self.damaged() }
            if type == 8, length >= 8 { return inode.little(at: position, as: UInt64.self) }
            position += (length + 7) & ~7
        }
        return 0
    }

    // MARK: - Structures

    private func block(_ number: UInt64) throws -> Data {
        guard number < 1 << 40 else { throw Self.damaged() }
        return try image.read(at: number * UInt64(blockSize), count: blockSize)
    }

    /// APFS never overwrites its first block's information in place: it has a ring of newer copies.
    private func newestContainer() throws -> Data {
        var newest = try block(0)
        guard newest[32..<36] == Data("NXSB".utf8) else {
            throw InvalidError(description: "The disk image has no APFS volume.")
        }
        let size = Int(newest.little(at: 36, as: UInt32.self))
        guard size >= 4096, size <= 65536, size.nonzeroBitCount == 1 else { throw Self.damaged() }
        if size != blockSize {
            blockSize = size
            newest = try block(0)
        }
        let count = newest.little(at: 104, as: UInt32.self)
        let start = newest.little(at: 112, as: UInt64.self)
        // The highest bit says that the ring isn't in one piece, which only happens to disks in use.
        guard count < 1 << 16, start < 1 << 40 else { return newest }
        for index in 0..<UInt64(count) {
            let copy = try block(start + index)
            guard copy[32..<36] == Data("NXSB".utf8),
                  copy.little(at: 16, as: UInt64.self) > newest.little(at: 16, as: UInt64.self) else { continue }
            newest = copy
        }
        return newest
    }

    private func objectMap(at number: UInt64) throws -> Tree {
        Tree(root: try block(number).little(at: 48, as: UInt64.self), isPhysical: true)
    }

    /// The block with the newest version of an object
    private func place(of object: UInt64, in map: Tree) throws -> UInt64? {
        var found: (version: UInt64, place: UInt64)?
        try visit(map, isBefore: { $0.little(at: 0, as: UInt64.self) < object }, isAfter: {
            $0.little(at: 0, as: UInt64.self) > object
        }, { key, value in
            guard key.count >= 16, value.count >= 16 else { throw Self.damaged() }
            let version = key.little(at: 8, as: UInt64.self)
            if version >= found?.version ?? 0 { found = (version, value.little(at: 8, as: UInt64.self)) }
        })
        return found?.place
    }

    /// All records of one kind that belong to an object, in order.
    ///
    /// - Parameter extents: The tree of a sealed volume, whose records have no kind
    private func records(
        _ record: Record, of object: UInt64, in extents: Tree? = nil
    ) throws -> [(key: Data, value: Data)] {
        func order(_ key: Data) -> (UInt64, UInt64) {
            let first = key.little(at: 0, as: UInt64.self)
            return extents == nil ? (first & 0xFFF_FFFF_FFFF_FFFF, first >> 60) : (first, record.rawValue)
        }
        let wanted = (object, record.rawValue)
        var result: [(key: Data, value: Data)] = []
        try visit(
            extents ?? files, isBefore: { order($0) < wanted }, isAfter: { order($0) > wanted },
            { result.append(($0, $1)) }
        )
        return result
    }

    // MARK: - Trees

    private struct Node {
        var isLeaf: Bool
        /// Whether the numbers of the nodes below count from the root's number, as in sealed volumes
        var isRelative: Bool
        var entries: [(key: Data, value: Data)]
    }

    /// Goes through the entries that are neither before nor after the wanted ones.
    private func visit(
        _ tree: Tree, isBefore: (Data) -> Bool, isAfter: (Data) -> Bool, _ body: (Data, Data) throws -> Void
    ) throws {
        func visit(_ number: UInt64, depth: Int) throws {
            guard depth < 16 else { throw Self.damaged() }
            let node = try node(number, in: tree)
            for (index, entry) in node.entries.enumerated() {
                if isAfter(entry.key) { break }
                if node.isLeaf {
                    if !isBefore(entry.key) { try body(entry.key, entry.value) }
                } else if index + 1 == node.entries.count || !isBefore(node.entries[index + 1].key) {
                    guard entry.value.count >= 8 else { throw Self.damaged() }
                    let next = entry.value.little(at: 0, as: UInt64.self)
                    try visit(node.isRelative ? tree.root &+ next : next, depth: depth + 1)
                }
            }
        }
        try visit(tree.root, depth: 0)
    }

    private func node(_ number: UInt64, in tree: Tree) throws -> Node {
        var place = number
        if !tree.isPhysical {
            guard let objects, let found = try self.place(of: number, in: objects) else { throw Self.damaged() }
            place = found
        }
        if let known = nodes[place] { return known }
        let node = try Self.node(in: block(place))
        nodes[place] = node
        return node
    }

    private static func node(in block: Data) throws -> Node {
        let flags = block.little(at: 32, as: UInt16.self)
        let (isRoot, isLeaf, hasFixedSizes) = (flags & 1 != 0, flags & 2 != 0, flags & 4 != 0)
        let count = Int(block.little(at: 36, as: UInt32.self))
        let table = 56 + Int(block.little(at: 40, as: UInt16.self))
        let keys = table + Int(block.little(at: 42, as: UInt16.self))
        // The root ends with facts about the whole tree, among them the sizes of all keys and values.
        let end = isRoot ? block.count - 40 : block.count
        let entrySize = hasFixedSizes ? 4 : 8
        guard count <= block.count / entrySize, table + count * entrySize <= keys, keys <= end else { throw damaged() }

        func part(_ start: Int, _ size: Int) throws -> Data {
            guard start >= keys, size >= 0, start <= end else { throw damaged() }
            return Data(block[start..<min(start + size, end)])
        }
        return Node(isLeaf: isLeaf, isRelative: flags & 8 != 0, entries: try (0..<count).map { index in
            let entry = table + index * entrySize
            func field(_ number: Int) -> Int { Int(block.little(at: entry + number * 2, as: UInt16.self)) }
            if hasFixedSizes {
                // Only maps have fixed sizes: 16 bytes for both, or 8 for the number of the next node.
                return (try part(keys + field(0), 16), try part(end - field(1), isLeaf ? 16 : 8))
            }
            let key = try part(keys + field(0), field(1))
            guard key.count >= 8 else { throw damaged() }
            return (key, try part(end - field(2), field(3)))
        })
    }
}

extension Data {
    /// A number as Apple's processors store it. The caller makes sure that it's there.
    func little<Number: FixedWidthInteger>(at offset: Int, as type: Number.Type) -> Number {
        let start = startIndex + offset
        return self[start..<(start + MemoryLayout<Number>.size)].reversed().reduce(0) { $0 << 8 | Number($1) }
    }
}
