import Foundation
#if canImport(Compression)
import Compression
#endif

/// Packs and unpacks .ipa files in-process, for platforms with no `zip` and `unzip` to run (iOS).
///
/// Keeps what an app bundle needs: file modes and symbolic links. Archives of 4 GiB and more
/// (ZIP64) and encrypted ones aren't supported.
package enum ZIPArchive {
    package enum Error: LocalizedError, Equatable {
        case notAnArchive
        case unsupported(String)
        case unsafePath(String)
        case damaged(String)

        package var errorDescription: String? {
            switch self {
            case .notAnArchive: "This isn't an .ipa or zip file."
            case .unsupported(let what): "This archive uses \(what), which xtool can't read."
            case .unsafePath(let path): "The archive has a file outside its folder: \(path)"
            case .damaged(let path): "The archive is damaged (\(path))."
            }
        }
    }

    private static let chunkSize = 1 << 20

    // MARK: - Packing

    /// Writes `directory`, itself included, to a new uncompressed archive.
    package static func pack(
        directory: URL,
        to archive: URL,
        progress: (Double) -> Void = { _ in }
    ) throws {
        let entries = try StreamingInstaller.entries(under: directory)
        guard entries.count < Int(UInt16.max) else { throw Error.unsupported("more than 65,534 files") }
        let total = max(entries.reduce(0) { $0 + $1.size }, 1)
        guard total < Int(UInt32.max) else { throw Error.unsupported("more than 4 GB") }

        guard FileManager.default.createFile(atPath: archive.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: archive.path])
        }
        let output = try FileHandle(forWritingTo: archive)
        defer { try? output.close() }

        var centralDirectory = Data()
        var offset = 0
        var done = 0
        for entry in entries {
            try Task.checkCancellation()
            centralDirectory += entry.centralDirectoryRecord(localHeaderOffset: offset)
            let header = entry.localHeader(extra: Data())
            try output.write(contentsOf: header)
            offset += header.count + entry.size
            try entry.forEachChunk { chunk in
                try output.write(contentsOf: chunk)
                done += chunk.count
                progress(Double(done) / Double(total))
            }
        }
        guard offset + centralDirectory.count < Int(UInt32.max) else { throw Error.unsupported("more than 4 GB") }

        var end = Data()
        end.appendLE(UInt32(0x06054B50)) // end of central directory
        end.appendLE(UInt32(0)) // disks
        end.appendLE(UInt16(entries.count))
        end.appendLE(UInt16(entries.count))
        end.appendLE(UInt32(centralDirectory.count))
        end.appendLE(UInt32(offset))
        end.appendLE(UInt16(0)) // comment
        try output.write(contentsOf: centralDirectory + end)
    }

    // MARK: - Unpacking

    struct Record {
        var name: String
        var mode: UInt32
        var method: UInt16
        var crc: UInt32
        var compressedSize: Int
        var size: Int
        var headerOffset: Int
    }

    package static func unpack(
        _ archive: URL,
        into directory: URL,
        progress: (Double) -> Void = { _ in }
    ) throws {
        let input = try FileHandle(forReadingFrom: archive)
        defer { try? input.close() }
        let records = try self.records(in: input)
        let total = Double(max(records.reduce(0) { $0 + $1.compressedSize }, 1))
        var done = 0
        var links: [(URL, String)] = []

        for record in records {
            try Task.checkCancellation()
            let url = try destination(for: record.name, in: directory)
            let type = record.mode & 0o170000
            if record.name.hasSuffix("/") || type == 0o040000 {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                continue
            }
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            if type == 0o120000 {
                var target = Data()
                try extract(record, from: input) { target += $0 }
                links.append((url, String(decoding: target, as: UTF8.self)))
            } else {
                guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
                    throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
                }
                let output = try FileHandle(forWritingTo: url)
                defer { try? output.close() }
                try extract(record, from: input) { try output.write(contentsOf: $0) }
                if record.mode & 0o777 != 0 {
                    try FileManager.default.setAttributes(
                        [.posixPermissions: NSNumber(value: record.mode & 0o777)], ofItemAtPath: url.path
                    )
                }
            }
            done += record.compressedSize
            progress(Double(done) / total)
        }
        // Last, so that no file can be written through a link.
        for (url, target) in links {
            try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: target)
        }
    }

    private static func destination(for name: String, in directory: URL) throws -> URL {
        let components = name.split(separator: "/")
        guard !name.hasPrefix("/"), !components.isEmpty, !components.contains("..") else {
            throw Error.unsafePath(name)
        }
        return components.reduce(directory) { $0.appendingPathComponent(String($1)) }
    }

    /// Reads the central directory.
    static func records(in input: FileHandle) throws -> [Record] {
        let fileSize = Int(try input.seekToEnd())
        // The end record is 22 bytes plus a comment of up to 65,535.
        let tailSize = min(fileSize, 22 + Int(UInt16.max))
        try input.seek(toOffset: UInt64(fileSize - tailSize))
        let tail = [UInt8](try input.read(upToCount: tailSize) ?? Data())
        guard tail.count >= 22,
              let end = (0...(tail.count - 22)).last(where: { tail.le32($0) == 0x06054B50 })
        else { throw Error.notAnArchive }

        let count = Int(tail.le16(end + 10))
        let size = Int(tail.le32(end + 12))
        let offset = Int(tail.le32(end + 16))
        guard count != Int(UInt16.max), offset != Int(UInt32.max) else { throw Error.unsupported("ZIP64") }
        guard offset + size <= fileSize else { throw Error.damaged("central directory") }

        try input.seek(toOffset: UInt64(offset))
        let directory = [UInt8](try input.read(upToCount: size) ?? Data())
        var records: [Record] = []
        var position = 0
        for _ in 0..<count {
            guard position + 46 <= directory.count, directory.le32(position) == 0x02014B50 else {
                throw Error.damaged("central directory")
            }
            let nameLength = Int(directory.le16(position + 28))
            let nameEnd = position + 46 + nameLength
            guard nameEnd <= directory.count else { throw Error.damaged("central directory") }
            let name = String(decoding: directory[(position + 46)..<nameEnd], as: UTF8.self)
            guard directory.le16(position + 8) & 1 == 0 else { throw Error.unsupported("a password") }
            // The high half holds the mode when a Unix system made the archive.
            let isUnix = [3, 19].contains(directory[position + 5])
            records.append(Record(
                name: name,
                mode: isUnix ? directory.le32(position + 38) >> 16 : 0,
                method: directory.le16(position + 10),
                crc: directory.le32(position + 16),
                compressedSize: Int(directory.le32(position + 20)),
                size: Int(directory.le32(position + 24)),
                headerOffset: Int(directory.le32(position + 42))
            ))
            position = nameEnd + Int(directory.le16(position + 30)) + Int(directory.le16(position + 32))
        }
        return records
    }

    /// Reads one file.
    static func contents(of record: Record, in input: FileHandle) throws -> Data {
        var data = Data()
        try extract(record, from: input) { data += $0 }
        return data
    }

    private static func extract(_ record: Record, from input: FileHandle, _ write: (Data) throws -> Void) throws {
        try input.seek(toOffset: UInt64(record.headerOffset))
        let header = [UInt8](try input.read(upToCount: 30) ?? Data())
        guard header.count == 30, header.le32(0) == 0x04034B50 else { throw Error.damaged(record.name) }
        let dataOffset = record.headerOffset + 30 + Int(header.le16(26)) + Int(header.le16(28))
        try input.seek(toOffset: UInt64(dataOffset))

        var crc: UInt32 = 0
        var written = 0
        let output: (Data) throws -> Void = { data in
            crc = CRC32.update(crc, with: data)
            written += data.count
            try write(data)
        }
        switch record.method {
        case 0:
            try readChunks(record, from: input, output)
        case 8:
            try inflate(record, from: input, output)
        default:
            throw Error.unsupported("compression method \(record.method)")
        }
        guard written == record.size, crc == record.crc else { throw Error.damaged(record.name) }
    }

    private static func readChunks(
        _ record: Record, from input: FileHandle, _ body: (Data) throws -> Void
    ) throws {
        var remaining = record.compressedSize
        while remaining > 0 {
            guard let chunk = try input.read(upToCount: min(chunkSize, remaining)), !chunk.isEmpty else {
                throw Error.damaged(record.name)
            }
            remaining -= chunk.count
            try body(chunk)
        }
    }

    private static func inflate(
        _ record: Record, from input: FileHandle, _ output: (Data) throws -> Void
    ) throws {
        #if canImport(Compression)
        try withoutActuallyEscaping(output) { output in
            // Compression's "zlib" is raw DEFLATE, which is what zip files hold.
            let filter = try OutputFilter(.decompress, using: .zlib) { data in
                if let data { try output(data) }
            }
            try readChunks(record, from: input) { try filter.write($0) }
            try filter.finalize()
        }
        #else
        throw Error.unsupported("compression (this platform uses unzip instead)")
        #endif
    }
}

#if os(iOS)
import Dependencies

extension ZIPCompressor: DependencyKey {
    public static let liveValue = ZIPCompressor(
        compress: { directory, progress in
            let archive = directory.deletingLastPathComponent().appendingPathComponent("app.ipa")
            try ZIPArchive.pack(directory: directory, to: archive) { progress($0) }
            return archive
        },
        decompress: { archive, directory, progress in
            try ZIPArchive.unpack(archive, into: directory) { progress($0) }
        }
    )
}
#endif

extension [UInt8] {
    fileprivate func le16(_ offset: Int) -> UInt16 {
        UInt16(self[offset]) | UInt16(self[offset + 1]) << 8
    }

    fileprivate func le32(_ offset: Int) -> UInt32 {
        UInt32(le16(offset)) | UInt32(le16(offset + 2)) << 16
    }
}
