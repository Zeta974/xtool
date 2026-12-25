import Foundation

/// Packs the items of a HEIC file into a new one like Apple's ImageIO, which Xcode has write
/// the file it puts in the catalog. The compressed pictures stay as they are; the order of
/// everything, the list of formats and some metadata change. Gives Xcode 26.6's bytes for the
/// PhotoProbe fixture's files, unless they have metadata of a camera: ImageIO also derives XMP
/// from EXIF and EXIF from XMP then, while this keeps what is in the file.
struct HEIFWriter {
    private struct OutputItem {
        var id: Int
        var type: String
        var isHidden: Bool
        /// The type's name in a `mime` item.
        var contentType: ArraySlice<UInt8> = []
        var data: [UInt8]
        var isInline = false
        var properties: [HEIFFile.Property] = []
    }

    private let file: HEIFFile
    private var items: [OutputItem] = []
    private var references: [HEIFFile.Reference] = []
    private var properties: [HEIFFile.Box] = []
    /// IDs in `file` to those in the new one.
    private var newIDs: [Int: Int] = [:]

    /// The file as Xcode stores it, or nil if it has something this doesn't know.
    static func rewrite(_ file: HEIFFile) throws -> Data? {
        var writer = HEIFWriter(file: file)
        guard try writer.collect() else { return nil }
        return writer.encode()
    }

    private init(file: HEIFFile) { self.file = file }

    // MARK: - Items

    private func references(_ type: String, to id: Int) -> [HEIFFile.Item] {
        file.references.filter { $0.type == type && $0.to.contains(id) }.compactMap { file.item($0.from) }
    }

    private func tiles(of item: HEIFFile.Item) -> [HEIFFile.Item] {
        file.references.filter { $0.type == "dimg" && $0.from == item.id }.flatMap(\.to).compactMap(file.item)
    }

    /// False if something isn't known.
    private mutating func collect() throws -> Bool {
        let pictures = file.pictures
        guard file.references.allSatisfy({ ["dimg", "thmb", "auxl", "cdsc"].contains($0.type) }),
              pictures.contains(where: { $0.id == file.primaryID }) else { return false }

        // The pictures with what belongs to each: tiles, thumbnails, then alpha and gain maps.
        var thumbnails: [HEIFFile.Item] = [], main: [HEIFFile.Item] = []
        for picture in pictures {
            let group = references("thmb", to: picture.id), auxiliary = references("auxl", to: picture.id)
            for item in tiles(of: picture) + [picture] { add(item, isHidden: item.id != picture.id) }
            for item in group.flatMap({ tiles(of: $0) + [$0] }) { add(item, isHidden: item.type == "hvc1" && item.isHidden) }
            for item in auxiliary.flatMap({ tiles(of: $0) + [$0] }) { add(item, isHidden: true) }
            thumbnails += group.flatMap { tiles(of: $0) + [$0] }
            main += tiles(of: picture) + [picture] + auxiliary.flatMap { tiles(of: $0) + [$0] }
            try addMetadata(of: picture)
        }
        // Whatever wasn't reached: other kinds of items, or metadata of something else.
        guard newIDs.count == file.items.count else { return false }

        for reference in file.references where reference.type != "cdsc" {
            references.append(.init(
                type: reference.type, from: newIDs[reference.from]!, to: reference.to.compactMap { newIDs[$0] }
            ))
        }
        references.sort { $0.from < $1.from }
        guard file.items.allSatisfy({ item in
            item.properties.allSatisfy { Self.knownProperties.contains($0.box.type) }
        }) else { return false }
        try addProperties(main: main, thumbnails: thumbnails)
        dataOrder = thumbnails.map { newIDs[$0.id]! } + items.filter { ["Exif", "mime"].contains($0.type) }.map(\.id)
            + main.map { newIDs[$0.id]! }
        return true
    }

    /// The items in the order of their data.
    private var dataOrder: [Int] = []

    private mutating func add(_ item: HEIFFile.Item, isHidden: Bool) {
        let id = items.count + 1
        newIDs[item.id] = id
        items.append(OutputItem(id: id, type: item.type, isHidden: isHidden, data: item.data, isInline: item.isInline))
    }

    private mutating func addMetadata(of picture: HEIFFile.Item) throws {
        let found = references("cdsc", to: picture.id)
        for item in found where newIDs[item.id] == nil {
            // One that also describes a picture further on gets its ID from here.
            newIDs[item.id] = 0
        }
        var metadata: [OutputItem] = found.map { item in
            // The item's name comes first, then the type.
            let type = item.description.split(separator: 0, maxSplits: 2, omittingEmptySubsequences: false).dropFirst().first
            return OutputItem(id: 0, type: item.type, isHidden: true, contentType: type ?? [], data: item.data)
        }
        if metadata.allSatisfy({ $0.type == "Exif" && Self.hasOnlyOrientation($0.data) }) {
            metadata = [OutputItem(id: 0, type: "Exif", isHidden: true, data: try Self.exif(for: picture, tiles: tiles(of: picture)))]
        }
        for var item in metadata.sorted(by: { $0.type < $1.type }) {
            if let same = items.first(where: { $0.type == item.type && $0.data == item.data }),
               let index = references.firstIndex(where: { $0.from == same.id }) {
                references[index].to.append(newIDs[picture.id]!)
                continue
            }
            item.id = items.count + 1
            items.append(item)
            references.append(.init(type: "cdsc", from: item.id, to: [newIDs[picture.id]!]))
        }
    }

    // MARK: - EXIF

    /// Whether EXIF data says nothing but how to turn the picture, which the new file's own does.
    private static func hasOnlyOrientation(_ data: [UInt8]) -> Bool {
        guard data.count > 10 else { return true }
        let start = data.prefix(4).reduce(0) { $0 << 8 | Int($1) } + 4
        guard start <= data.count else { return true }
        let tags = ImageOrientation.tags(ofTIFF: data[start...])
        return tags.allSatisfy { $0 == ImageOrientation.tag }
    }

    /// The EXIF data that ImageIO writes for any picture: how it's turned and the size of its
    /// tiles, or its own.
    private static func exif(for item: HEIFFile.Item, tiles: [HEIFFile.Item]) throws -> [UInt8] {
        let picture = try HEIFPicture(item)
        let tile = try tiles.first.map(HEIFPicture.init) ?? picture
        var out = BigEndianWriter()
        out.write(UInt32(6))
        out.write("Exif\0\0")
        out.write("MM\0*")
        out.write(UInt32(8))
        out.write(UInt16(3))
        out.write(ImageOrientation.tag)
        out.write(UInt16(3)) // SHORT
        out.write(UInt32(1))
        out.write(UInt16(picture.orientation))
        out.write(UInt16(0))
        for (tag, value) in [(0x0142, tile.visibleSize.width), (0x0143, tile.visibleSize.height)] {
            out.write(UInt16(tag))
            out.write(UInt16(4)) // LONG
            out.write(UInt32(1))
            out.write(UInt32(value))
        }
        out.write(UInt32(0))
        return out.bytes
    }

    // MARK: - Properties

    /// How a picture is shown, in the order they are applied.
    private static let transforms = ["clap", "irot", "imir"]
    private static let knownProperties = ["colr", "ispe", "pixi", "auxC", "hvcC"] + transforms

    /// Lists the properties of all items: a property is stored once, where it first appears.
    private mutating func addProperties(main: [HEIFFile.Item], thumbnails: [HEIFFile.Item]) throws {
        var normalized: [Int: [HEIFFile.Property]] = [:]
        for item in main + thumbnails { normalized[item.id] = try Self.normalizedProperties(of: item) }
        for item in thumbnails where item.property("colr") == nil {
            // A thumbnail has its picture's colors.
            let picture = file.references.first { $0.type == "thmb" && $0.from == item.id }?.to.first
            normalized[item.id]! += normalized[picture ?? 0]?.filter { $0.box.type == "colr" } ?? []
        }
        func store(_ types: [String], of item: HEIFFile.Item) {
            for type in types {
                for property in normalized[item.id]! where property.box.type == type && !properties.contains(property.box) {
                    properties.append(property.box)
                }
            }
        }
        let shown = ["colr", "ispe"] + Self.transforms + ["pixi", "auxC"]
        for item in items {
            guard let old = (main + thumbnails).first(where: { newIDs[$0.id] == item.id }) else { continue }
            store(shown, of: old)
            if thumbnails.contains(where: { $0.id == old.id }) { store(["hvcC"], of: old) }
        }
        for item in main { store(["hvcC"], of: item) }
        let tileIDs = Set(file.references.filter { $0.type == "dimg" }.flatMap(\.to))
        for (old, list) in normalized {
            let order = tileIDs.contains(old)
                ? ["ispe", "colr", "pixi", "auxC", "hvcC"] + Self.transforms
                : ["colr", "ispe", "pixi", "auxC", "hvcC"] + Self.transforms
            items[newIDs[old]! - 1].properties = order.flatMap { type in
                list.filter { $0.box.type == type }.map { property in
                    let isEssential = type != "pixi" && (type != "ispe" || tileIDs.contains(old))
                    return HEIFFile.Property(isEssential: isEssential, box: property.box)
                }
            }
        }
    }

    /// The properties with rotation and mirroring as ImageIO puts them for the same orientation,
    /// and whole numbers or 23 bits of fraction in the crop's offsets.
    private static func normalizedProperties(of item: HEIFFile.Item) throws -> [HEIFFile.Property] {
        var out = item.properties.filter { !["irot", "imir"].contains($0.box.type) }
        guard item.property("ispe") != nil else { return out }
        let picture = try HEIFPicture(item)
        func add(_ type: String, _ value: UInt8) {
            out.append(.init(isEssential: true, box: .init(type: type, content: [value])))
        }
        let rotations: [UInt32: UInt8] = [2: 0, 3: 2, 4: 0, 5: 1, 6: 3, 7: 1, 8: 1]
        if let rotation = rotations[picture.orientation] ?? (picture.hasRotation ? 0 : nil) { add("irot", rotation) }
        let mirrors: [UInt32: UInt8] = [2: 1, 4: 0, 5: 0, 7: 1]
        if let mirror = mirrors[picture.orientation] { add("imir", mirror) }
        for index in out.indices where out[index].box.type == "clap" {
            var reader = HEIFFile.Reader(out[index].box.content)
            var writer = BigEndianWriter()
            for _ in 0..<4 {
                let value = Int(Int32(truncatingIfNeeded: try reader.number(4)))
                let divisor = Int(Int32(truncatingIfNeeded: try reader.number(4)))
                guard divisor > 0 else { throw HEIFFile.malformed("impossible crop") }
                let isWhole = value % divisor == 0
                writer.write(UInt32(truncatingIfNeeded: isWhole
                    ? value / divisor : Int((Double(value) / Double(divisor) * 0x1p23).rounded())))
                writer.write(UInt32(isWhole ? 1 : 1 << 23))
            }
            out[index].box.content = writer.bytes[...]
        }
        return out
    }

    // MARK: - File

    private func encode() -> Data {
        let formats = formats
        let start = 8 + formats.count
        let mediaStart = start + meta(mediaStart: 0).count + 16
        var out = BigEndianWriter()
        out.box("ftyp", formats)
        out.write(meta(mediaStart: mediaStart))
        let media = dataOrder.map { items[$0 - 1] }.filter { !$0.isInline }.flatMap(\.data)
        out.write(UInt32(1)) // the size takes 8 bytes and comes after the type
        out.write("mdat")
        out.write(UInt32((media.count + 16) >> 32))
        out.write(UInt32(truncatingIfNeeded: media.count + 16))
        out.write(media)
        return Data(out.bytes)
    }

    /// Which readers can show the file: those of plain HEIC ones, or also those of MIAF
    /// ("Multi-Image Application Format") when a picture is turned.
    private var formats: [UInt8] {
        let coded = items.compactMap { item in item.properties.first { $0.box.type == "hvcC" }?.box.content }
        let main = file.primary.flatMap { newIDs[$0.id] }.map { items[$0 - 1] }
        let mainCoding = main?.properties.first { $0.box.type == "hvcC" }?.box.content ?? coded.first
        let isDeep = mainCoding.map { ($0.dropFirst(17).first ?? 0) & 7 > 0 } ?? false
        let isTurned = main?.properties.contains { ["irot", "imir"].contains($0.box.type) } ?? false
        // Profiles 1 to 3 are the ones every decoder has.
        let isAdvanced = coded.contains { ($0.dropFirst().first ?? 0) & 31 > 3 }
        let brand = isDeep ? "heix" : "heic"
        var out = BigEndianWriter()
        out.write(brand)
        out.write(UInt32(0))
        let compatible = isTurned
            ? ["mif1"] + (isAdvanced ? ["MiHE"] : []) + ["MiPr", "miaf", "MiHB", brand]
            : [brand, "mif1"]
        compatible.forEach { out.write($0) }
        return out.bytes
    }

    private func meta(mediaStart: Int) -> [UInt8] {
        var out = BigEndianWriter()
        out.fullBox("hdlr", [0, 0, 0, 0] + Array("pict".utf8) + [UInt8](repeating: 0, count: 13))
        var location = BigEndianWriter()
        location.write(UInt32(1))
        location.fullBox("url ", flags: 1, [])
        var data = BigEndianWriter()
        data.fullBox("dref", location.bytes)
        out.box("dinf", data.bytes)
        out.fullBox("pitm", number(newIDs[file.primaryID]!))
        out.fullBox("iinf", list(items) { item, out in
            var entry = BigEndianWriter()
            entry.write(UInt16(item.id))
            entry.write(UInt16(0))
            entry.write(item.type)
            entry.write([0])
            if item.type == "mime" { entry.write(item.contentType + [0]) }
            out.fullBox("infe", version: 2, flags: item.isHidden ? 1 : 0, entry.bytes)
        })
        var links = BigEndianWriter()
        for reference in references {
            links.box(reference.type, number(reference.from) + number(reference.to.count) + reference.to.flatMap(number))
        }
        out.fullBox("iref", links.bytes)

        var container = BigEndianWriter()
        for property in properties { container.box(property.type, Array(property.content)) }
        var associations = BigEndianWriter()
        let described = items.filter { !$0.properties.isEmpty }
        let isWide = properties.count > 127
        associations.write(UInt32(described.count))
        for item in described {
            associations.write(UInt16(item.id))
            associations.write([UInt8(item.properties.count)])
            for property in item.properties {
                let index = properties.firstIndex(of: property.box)! + 1
                if isWide {
                    associations.write(UInt16(index | (property.isEssential ? 0x8000 : 0)))
                } else {
                    associations.write([UInt8(index | (property.isEssential ? 0x80 : 0))])
                }
            }
        }
        var all = BigEndianWriter()
        all.box("ipco", container.bytes)
        all.fullBox("ipma", flags: isWide ? 1 : 0, associations.bytes)
        out.box("iprp", all.bytes)

        let inline = dataOrder.map { items[$0 - 1] }.filter(\.isInline)
        if !inline.isEmpty { out.box("idat", inline.flatMap(\.data)) }
        out.fullBox("iloc", version: inline.isEmpty ? 0 : 1, locations(mediaStart: mediaStart, hasInline: !inline.isEmpty))
        var meta = BigEndianWriter()
        meta.fullBox("meta", out.bytes)
        return meta.bytes
    }

    private func locations(mediaStart: Int, hasInline: Bool) -> [UInt8] {
        var offsets: [Int: Int] = [:]
        var next = mediaStart, nextInline = 0
        for item in dataOrder.map({ items[$0 - 1] }) {
            offsets[item.id] = item.isInline ? nextInline : next
            if item.isInline { nextInline += item.data.count } else { next += item.data.count }
        }
        return [0x44, 0] + list(items) { item, out in
            out.write(UInt16(item.id))
            if hasInline { out.write(UInt16(item.isInline ? 1 : 0)) }
            out.write(UInt16(0))
            out.write(UInt16(1))
            out.write(UInt32(truncatingIfNeeded: offsets[item.id] ?? 0))
            out.write(UInt32(truncatingIfNeeded: item.data.count))
        }
    }

    private func number(_ value: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)] }

    private func list(_ items: [OutputItem], write: (OutputItem, inout BigEndianWriter) -> Void) -> [UInt8] {
        var out = BigEndianWriter()
        out.write(UInt16(items.count))
        for item in items { write(item, &out) }
        return out.bytes
    }
}

/// Writes boxes and big-endian numbers.
struct BigEndianWriter {
    private(set) var bytes: [UInt8] = []

    mutating func write(_ value: some FixedWidthInteger) {
        withUnsafeBytes(of: value.bigEndian) { bytes.append(contentsOf: $0) }
    }

    mutating func write(_ text: String) { bytes.append(contentsOf: text.utf8) }

    mutating func write(_ more: some Collection<UInt8>) { bytes.append(contentsOf: more) }

    mutating func box(_ type: String, _ content: [UInt8]) {
        write(UInt32(content.count + 8))
        write(type)
        write(content)
    }

    /// A box that starts with a version and flags.
    mutating func fullBox(_ type: String, version: UInt32 = 0, flags: UInt32 = 0, _ content: [UInt8]) {
        write(UInt32(content.count + 12))
        write(type)
        write(version << 24 | flags)
        write(content)
    }
}
