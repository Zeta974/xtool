import CZ
import Foundation

/// Unpacks .zip files as the `unzip` program does, with links and permissions.
enum Unzip {
    struct ReadError: Error, CustomStringConvertible {
        var description: String
    }

    /// Runs `unzip -t <file>` or `unzip <file> -d <folder>`.
    static func run(_ arguments: [String]) throws {
        if arguments.first == "-t", arguments.count == 2 {
            // Unpacking finds damaged files: only see here that it's a .zip file.
            _ = try entries(in: Data(contentsOf: URL(fileURLWithPath: arguments[1]), options: .mappedIfSafe))
        } else if arguments.count == 3, arguments[1] == "-d" {
            try unpack(URL(fileURLWithPath: arguments[0]), to: URL(fileURLWithPath: arguments[2], isDirectory: true))
        } else {
            throw ReadError(description: "unzip \(arguments.joined(separator: " ")) isn't supported")
        }
    }

    private struct Entry {
        var name: String
        var method: Int
        var checksum: Int
        var packedSize: Int
        var size: Int
        var mode: Int
        var offset: Int
    }

    private static func number(_ data: Data, _ offset: Int, _ count: Int) throws -> Int {
        guard offset >= 0, offset + count <= data.count else { throw ReadError(description: "the .zip file is damaged") }
        return data[(data.startIndex + offset)..<(data.startIndex + offset + count)].reversed().reduce(0) { $0 << 8 | Int($1) }
    }

    private static func entries(in data: Data) throws -> [Entry] {
        // The directory's end is followed by a comment of up to 64 KB.
        let earliest = max(0, data.count - 22 - 0xffff)
        guard data.count >= 22, let end = try stride(from: data.count - 22, through: earliest, by: -1).first(where: {
            try number(data, $0, 4) == 0x06054b50
        }) else { throw ReadError(description: "not a .zip file") }
        var (count, position) = (try number(data, end + 10, 2), try number(data, end + 16, 4))
        if count == 0xffff || position == 0xffff_ffff {
            let end64 = try number(data, end - 20 + 8, 8)
            guard try number(data, end - 20, 4) == 0x07064b50, try number(data, end64, 4) == 0x06064b50 else {
                throw ReadError(description: "the .zip file is damaged")
            }
            (count, position) = (try number(data, end64 + 32, 8), try number(data, end64 + 48, 8))
        }
        return try (0..<count).map { _ in
            guard try number(data, position, 4) == 0x02014b50 else { throw ReadError(description: "the .zip file is damaged") }
            let lengths = try [28, 30, 32].map { try number(data, position + $0, 2) }
            let name = position + 46
            _ = try number(data, name + lengths[0], 0)
            var entry = Entry(
                name: String(decoding: data[(data.startIndex + name)..<(data.startIndex + name + lengths[0])], as: UTF8.self),
                method: try number(data, position + 10, 2), checksum: try number(data, position + 16, 4),
                packedSize: try number(data, position + 20, 4), size: try number(data, position + 24, 4),
                mode: try number(data, position + 40, 2), offset: try number(data, position + 42, 4)
            )
            // Zip64: an extra field has the numbers that are too big for the entry, in this order.
            var extra = name + lengths[0]
            let last = extra + lengths[1]
            while extra + 4 <= last {
                let (id, length) = (try number(data, extra, 2), try number(data, extra + 2, 2))
                if id == 1 {
                    var field = extra + 4
                    for key in [\Entry.size, \.packedSize, \.offset] where entry[keyPath: key] == 0xffff_ffff {
                        entry[keyPath: key] = try number(data, field, 8)
                        field += 8
                    }
                }
                extra += 4 + length
            }
            position = name + lengths.reduce(0, +)
            return entry
        }
    }

    static func unpack(_ file: URL, to folder: URL) throws {
        let files = FileManager.default
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        var links: [(URL, String)] = []
        for entry in try entries(in: data) {
            let parts = entry.name.split(separator: "/")
            guard !entry.name.hasPrefix("/"), !parts.contains(".."), !parts.isEmpty else {
                throw ReadError(description: "the file name '\(entry.name)' isn't allowed")
            }
            let target = folder.appendingPathComponent(parts.joined(separator: "/"))
            if entry.name.hasSuffix("/") {
                try files.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            let content = try content(of: entry, in: data)
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if entry.mode & 0o170000 == 0o120000 {
                links.append((target, String(decoding: content, as: UTF8.self)))
            } else {
                try content.write(to: target)
                if entry.mode & 0o777 != 0 {
                    try files.setAttributes([.posixPermissions: entry.mode & 0o777], ofItemAtPath: target.path)
                }
            }
        }
        // Last, so that no file is written through a link.
        for (link, destination) in links {
            try files.createSymbolicLink(atPath: link.path, withDestinationPath: destination)
        }
    }

    private static func content(of entry: Entry, in data: Data) throws -> Data {
        guard try number(data, entry.offset, 4) == 0x04034b50 else { throw ReadError(description: "the .zip file is damaged") }
        let start = try entry.offset + 30 + number(data, entry.offset + 26, 2) + number(data, entry.offset + 28, 2)
        _ = try number(data, start + entry.packedSize, 0)
        let packed = data[(data.startIndex + start)..<(data.startIndex + start + entry.packedSize)]
        let content: Data
        switch entry.method {
        case 0: content = Data(packed)
        case 8: content = try inflate(packed, size: entry.size)
        default: throw ReadError(description: "\(entry.name) is packed in an unknown way")
        }
        let checksum = content.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, UInt32($0.count)) }
        guard content.count == entry.size, Int(checksum) == entry.checksum || content.isEmpty else {
            throw ReadError(description: "\(entry.name) is damaged")
        }
        return content
    }

    private static func inflate(_ packed: Data, size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        guard size < Int(UInt32.max) else { throw ReadError(description: "a packed file is too big") }
        var stream = z_stream()
        // Negative: without zlib's own header
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw ReadError(description: "can't unpack")
        }
        defer { inflateEnd(&stream) }
        var output = Data(count: size)
        let status = packed.withUnsafeBytes { input in
            output.withUnsafeMutableBytes { output in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
                stream.avail_in = UInt32(input.count)
                stream.next_out = output.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = UInt32(output.count)
                return CZ.inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END else { throw ReadError(description: "can't unpack") }
        return output
    }
}
