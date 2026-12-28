import Foundation

/// Reads the volume in a compressed `.dmg`, piece by piece. iOS has no way to open those.
final class DiskImage {
    typealias InvalidError = XcodeArchive.InvalidError

    /// Some sectors that were compressed together
    private struct Chunk {
        enum Kind { case zeros, stored, zlib }
        var kind: Kind
        /// Where it is in the volume
        var offset: UInt64
        var size: Int
        /// Where it is in the file
        var fileOffset: UInt64
        var fileSize: Int
    }

    private let file: FileHandle
    private let zlib: @Sendable (_ data: Data, _ size: Int) -> Data?
    private let chunks: [Chunk]
    private let fileEnd: UInt64
    /// The chunks used last, since small files sit next to each other. The newest is at the end.
    private var recent: [(index: Int, data: Data)] = []

    /// Opens the image's APFS partition.
    init(url: URL, decompressor: XcodeArchive.Decompressor) throws {
        file = try FileHandle(forReadingFrom: url)
        zlib = decompressor.zlib
        fileEnd = try file.seekToEnd()
        guard fileEnd > 512 else { throw InvalidError(description: "The disk image is incomplete.") }
        try file.seek(toOffset: fileEnd - 512)
        let trailer = try file.read(upToCount: 512) ?? Data()
        guard trailer.count == 512, trailer.prefix(4) == Data("koly".utf8) else {
            throw InvalidError(description: "The disk image is incomplete.")
        }
        let start = trailer.integer(at: 24, as: UInt64.self)
        let contentsOffset = trailer.integer(at: 216, as: UInt64.self)
        let contentsSize = trailer.integer(at: 224, as: UInt64.self)
        guard contentsOffset < fileEnd, contentsSize < 1 << 26 else { throw Self.damaged }
        try file.seek(toOffset: contentsOffset)
        let contents = try PropertyListSerialization.propertyList(
            from: file.read(upToCount: Int(contentsSize)) ?? Data(), format: nil
        ) as? [String: Any]
        let partitions = (contents?["resource-fork"] as? [String: Any])?["blkx"] as? [[String: Any]] ?? []
        let partition = partitions.first { ($0["Name"] as? String)?.contains("Apple_APFS") == true }
        guard let table = partition?["Data"] as? Data else {
            throw InvalidError(description: "The disk image has no APFS volume.")
        }
        chunks = try Self.chunks(in: table, fileStart: start)
    }

    private static var damaged: InvalidError { InvalidError(description: "The disk image is damaged.") }

    private static func chunks(in table: Data, fileStart: UInt64) throws -> [Chunk] {
        let (headerSize, entrySize) = (204, 40)
        guard table.count >= headerSize, table.prefix(4) == Data("mish".utf8) else { throw damaged }
        let start = fileStart &+ table.integer(at: 24, as: UInt64.self)
        let count = Int(table.integer(at: 200, as: UInt32.self))
        guard table.count >= headerSize + count * entrySize else { throw damaged }
        return try (0..<count).compactMap { index -> Chunk? in
            let entry = headerSize + index * entrySize
            let type = table.integer(at: entry, as: UInt32.self)
            let kind: Chunk.Kind
            switch type {
            case 0, 2: kind = .zeros
            case 1: kind = .stored
            case 0x8000_0005: kind = .zlib
            case 0x7FFF_FFFE, 0xFFFF_FFFF: return nil // a comment, the end
            default:
                throw InvalidError(description: "The disk image is compressed in an unknown way (\(String(type, radix: 16))).")
            }
            let (sector, sectors) = (
                table.integer(at: entry + 8, as: UInt64.self), table.integer(at: entry + 16, as: UInt64.self)
            )
            let fileSize = table.integer(at: entry + 32, as: UInt64.self)
            // Only empty parts are larger than a few megabytes.
            guard sector < 1 << 40, sectors < 1 << 40, kind == .zeros || (sectors < 1 << 18 && fileSize < 1 << 28)
            else { throw damaged }
            return Chunk(
                kind: kind, offset: sector * 512, size: Int(sectors) * 512,
                fileOffset: start &+ table.integer(at: entry + 24, as: UInt64.self),
                fileSize: Int(truncatingIfNeeded: fileSize)
            )
        }
    }

    func read(at offset: UInt64, count: Int) throws -> Data {
        var result = Data()
        result.reserveCapacity(count)
        while result.count < count {
            let position = offset + UInt64(result.count)
            let index = try chunkIndex(at: position)
            let chunk = chunks[index]
            let start = Int(position - chunk.offset)
            let part = min(count - result.count, chunk.size - start)
            if chunk.kind == .zeros {
                result.append(Data(count: part))
            } else {
                result.append(try contents(of: index).dropFirst(start).prefix(part))
            }
        }
        return result
    }

    private func chunkIndex(at offset: UInt64) throws -> Int {
        var (low, high) = (0, chunks.count)
        while low < high {
            let middle = (low + high) / 2
            if chunks[middle].offset <= offset { low = middle + 1 } else { high = middle }
        }
        guard low > 0, offset - chunks[low - 1].offset < UInt64(chunks[low - 1].size) else { throw Self.damaged }
        return low - 1
    }

    private func contents(of index: Int) throws -> Data {
        if let position = recent.firstIndex(where: { $0.index == index }) {
            let found = recent.remove(at: position)
            recent.append(found)
            return found.data
        }
        let chunk = chunks[index]
        guard chunk.fileOffset < fileEnd, UInt64(chunk.fileSize) <= fileEnd - chunk.fileOffset else { throw Self.damaged }
        try file.seek(toOffset: chunk.fileOffset)
        guard let stored = try file.read(upToCount: chunk.fileSize), stored.count == chunk.fileSize,
              let data = chunk.kind == .stored ? stored : zlib(stored, chunk.size), data.count == chunk.size
        else { throw Self.damaged }
        if recent.count >= 16 { recent.removeFirst() }
        recent.append((index, data))
        return data
    }
}
