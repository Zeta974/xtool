import Foundation

/// The items of a HEIF file (ISO/IEC 23008-12): pictures, the tiles they are made of,
/// metadata, and what ties them together. Pictures stay compressed.
struct HEIFFile {
    /// A box of the file: its type and what is in it.
    struct Box: Equatable {
        var type: String
        var content: ArraySlice<UInt8>
    }

    struct Property: Equatable {
        /// A reader that doesn't know the property must not show the picture.
        var isEssential: Bool
        var box: Box
    }

    struct Item {
        var id: Int
        /// `hvc1` for a picture, `grid` for one made of others, `Exif`, `mime`...
        var type: String
        var isHidden: Bool
        /// What follows the type in the file's list of items: names and content types.
        var description: ArraySlice<UInt8>
        var data: [UInt8]
        /// Whether `data` is in the file's metadata (`idat`), as that of a `grid`.
        var isInline: Bool
        var properties: [Property] = []

        func property(_ type: String) -> ArraySlice<UInt8>? {
            properties.first { $0.box.type == type }?.box.content
        }
    }

    /// `thmb`, `cdsc`, `auxl`, `dimg`: from one item to others.
    struct Reference {
        var type: String
        var from: Int
        var to: [Int]
    }

    var primaryID = 0
    var items: [Item] = []
    var references: [Reference] = []

    var primary: Item? { item(primaryID) }

    /// The pictures that aren't a part of another one or there for it, like tiles and thumbnails.
    var pictures: [Item] {
        let secondary = Set(references.flatMap { $0.type == "dimg" ? $0.to : [$0.from] })
        return items.filter { ["hvc1", "grid"].contains($0.type) && !secondary.contains($0.id) }
    }

    func item(_ id: Int) -> Item? { items.first { $0.id == id } }

    init(_ data: Data) throws {
        let file = [UInt8](data)
        guard let meta = try Self.boxes(in: file[...]).first(where: { $0.type == "meta" }) else {
            throw Self.malformed("no meta box")
        }
        let boxes = try Self.boxes(in: meta.content.dropFirst(4))
        func box(_ type: String) -> ArraySlice<UInt8>? { boxes.first { $0.type == type }?.content }
        guard let list = box("iinf"), let locations = box("iloc"), let main = box("pitm") else {
            throw Self.malformed("no list of items")
        }

        var reader = Reader(main)
        primaryID = try reader.number(reader.version() == 0 ? 2 : 4)
        try readItems(list)
        try readLocations(locations, file: file, inline: box("idat") ?? [])
        if let references = box("iref") { try readReferences(references) }
        if let properties = box("iprp") { try readProperties(properties) }
        guard primary != nil else { throw Self.malformed("no primary item") }
    }

    private mutating func readItems(_ content: ArraySlice<UInt8>) throws {
        var reader = Reader(content)
        _ = try reader.number(try reader.version() == 0 ? 2 : 4)
        for entry in try Self.boxes(in: reader.rest) where entry.type == "infe" {
            var reader = Reader(entry.content)
            let isHidden = (entry.content.dropFirst(3).first ?? 0) & 1 == 1
            let version = try reader.version()
            guard version >= 2 else { throw Self.malformed("old list of items") }
            let id = try reader.number(version == 2 ? 2 : 4)
            guard try reader.number(2) == 0 else { throw Self.malformed("protected item") }
            let type = String(decoding: try reader.bytes(4), as: UTF8.self)
            items.append(Item(
                id: id, type: type, isHidden: isHidden, description: reader.rest, data: [], isInline: false
            ))
        }
    }

    private mutating func readLocations(
        _ content: ArraySlice<UInt8>, file: [UInt8], inline: ArraySlice<UInt8>
    ) throws {
        var reader = Reader(content)
        let version = try reader.version()
        let sizes = try reader.number(2)
        let (offsetSize, lengthSize) = (sizes >> 12, sizes >> 8 & 15)
        let (baseSize, indexSize) = (sizes >> 4 & 15, version == 0 ? 0 : sizes & 15)
        for _ in 0..<(try reader.number(version == 2 ? 4 : 2)) {
            let id = try reader.number(version == 2 ? 4 : 2)
            let method = version == 0 ? 0 : try reader.number(2) & 15
            guard method < 2, try reader.number(2) == 0 else { throw Self.malformed("item in another file") }
            let base = try reader.number(baseSize)
            var data: [UInt8] = []
            for _ in 0..<(try reader.number(2)) {
                _ = try reader.number(indexSize)
                let offset = base &+ (try reader.number(offsetSize)), length = try reader.number(lengthSize)
                let source = method == 1 ? inline : file[...]
                guard offset >= 0, length >= 0, offset <= source.count, length <= source.count - offset else {
                    throw Self.malformed("item past the end")
                }
                let rest = source.dropFirst(offset)
                data += length == 0 ? rest : rest.prefix(length)
            }
            if let index = items.firstIndex(where: { $0.id == id }) {
                items[index].data = data
                items[index].isInline = method == 1
            }
        }
    }

    private mutating func readReferences(_ content: ArraySlice<UInt8>) throws {
        var reader = Reader(content)
        let size = try reader.version() == 0 ? 2 : 4
        for box in try Self.boxes(in: reader.rest) {
            var reader = Reader(box.content)
            let from = try reader.number(size)
            let to = try (0..<reader.number(2)).map { _ in try reader.number(size) }
            references.append(Reference(type: box.type, from: from, to: to))
        }
    }

    private mutating func readProperties(_ content: ArraySlice<UInt8>) throws {
        let boxes = try Self.boxes(in: content)
        guard let container = boxes.first(where: { $0.type == "ipco" }) else { return }
        let all = try Self.boxes(in: container.content)
        for association in boxes where association.type == "ipma" {
            let hasWideIndices = (association.content.dropFirst(3).first ?? 0) & 1 == 1
            var reader = Reader(association.content)
            let version = try reader.version()
            for _ in 0..<(try reader.number(4)) {
                let id = try reader.number(version == 0 ? 2 : 4)
                var properties: [Property] = []
                for _ in 0..<(try reader.number(1)) {
                    let value = try reader.number(hasWideIndices ? 2 : 1)
                    let essential = hasWideIndices ? 0x8000 : 0x80
                    let index = value & (essential - 1)
                    guard index <= all.count else { throw Self.malformed("unknown property") }
                    guard index > 0 else { continue }
                    properties.append(Property(isEssential: value & essential != 0, box: all[index - 1]))
                }
                if let index = items.firstIndex(where: { $0.id == id }) { items[index].properties = properties }
            }
        }
    }

    static func malformed(_ reason: String) -> XCAssetCompilerError { .malformedHEIF(reason: reason) }

    private static func boxes(in content: ArraySlice<UInt8>) throws -> [Box] {
        var boxes: [Box] = []
        var reader = Reader(content)
        while !reader.rest.isEmpty {
            let available = reader.rest.count
            var size = try reader.number(4), header = 8
            let type = String(decoding: try reader.bytes(4), as: UTF8.self)
            if size == 1 {
                size = try reader.number(8)
                header = 16
            } else if size == 0 {
                size = available
            }
            guard size >= header else { throw malformed("box too small") }
            boxes.append(Box(type: type, content: try reader.bytes(size - header)))
        }
        return boxes
    }

    /// Takes big-endian numbers off the front of a box.
    struct Reader {
        private(set) var rest: ArraySlice<UInt8>

        init(_ content: ArraySlice<UInt8>) { rest = content }

        mutating func bytes(_ count: Int) throws -> ArraySlice<UInt8> {
            guard count >= 0, count <= rest.count else { throw HEIFFile.malformed("box cut off") }
            defer { rest = rest.dropFirst(count) }
            return rest.prefix(count)
        }

        mutating func number(_ size: Int) throws -> Int {
            // `Int(bitPattern:)`: a wrong 8 byte number is negative and fails the checks.
            Int(bitPattern: try bytes(size).reduce(UInt(0)) { $0 << 8 | UInt($1) })
        }

        /// The version of a "full" box, whose flags come next.
        mutating func version() throws -> Int { try number(4) >> 24 }
    }
}
