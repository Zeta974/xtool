import CZ
import Crypto
import Foundation

/// The objects in a Git packfile: https://git-scm.com/docs/pack-format
struct GitObjects {
    enum Kind: UInt8 { case commit = 1, tree, blob, tag }

    struct ReadError: Error, CustomStringConvertible {
        var description: String
    }

    private(set) var objects: [String: (kind: Kind, data: Data)] = [:]

    init(pack: Data) throws {
        let pack = [UInt8](pack)
        guard pack.count > 32, pack[0..<4].elementsEqual("PACK".utf8) else { throw ReadError(description: "not a packfile") }
        let count = pack[8..<12].reduce(0) { $0 << 8 | Int($1) }
        guard Insecure.SHA1.hash(data: pack.dropLast(20)).elementsEqual(pack.suffix(20)) else {
            throw ReadError(description: "the packfile is damaged")
        }
        var position = 12
        // Differences to objects that come later in the file
        var waiting: [(base: String, delta: [UInt8])] = []
        for _ in 0..<count {
            var byte = pack[position]
            position += 1
            let type = byte >> 4 & 7
            var size = Int(byte & 15)
            var shift = 4
            while byte & 0x80 != 0 {
                byte = pack[position]
                position += 1
                size |= Int(byte & 0x7f) << shift
                shift += 7
            }
            var base: String?
            if type == 7 {
                base = Self.hex(pack[position..<position + 20])
                position += 20
            }
            let content = try Self.inflate(pack, at: &position, size: size)
            if let base {
                waiting.append((base, content))
            } else if let kind = Kind(rawValue: type) {
                add(kind, content)
            } else {
                throw ReadError(description: "unknown object type \(type)")
            }
        }
        while !waiting.isEmpty {
            let before = waiting.count
            waiting = try waiting.filter { base, delta in
                guard let object = objects[base] else { return true }
                add(object.kind, try Self.apply(delta, to: object.data))
                return false
            }
            guard waiting.count < before else { throw ReadError(description: "objects are missing") }
        }
    }

    private mutating func add(_ kind: Kind, _ content: [UInt8]) {
        var hash = Insecure.SHA1()
        hash.update(data: Data("\(kind) \(content.count)\0".utf8))
        hash.update(data: content)
        objects[Self.hex(hash.finalize())] = (kind, Data(content))
    }

    private static let digits = Array("0123456789abcdef".utf8)

    static func hex(_ bytes: some Sequence<UInt8>) -> String {
        String(decoding: bytes.flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }, as: UTF8.self)
    }

    private static func inflate(_ input: [UInt8], at position: inout Int, size: Int) throws -> [UInt8] {
        var stream = z_stream()
        guard inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw ReadError(description: "can't unpack")
        }
        defer { inflateEnd(&stream) }
        // One more byte, so that zlib gets to the end of empty objects too
        var output = [UInt8](repeating: 0, count: size + 1)
        let (status, used) = input.withUnsafeBufferPointer { input in
            output.withUnsafeMutableBufferPointer { output in
                stream.next_in = UnsafeMutablePointer(mutating: input.baseAddress! + position)
                stream.avail_in = UInt32(input.count - position)
                stream.next_out = output.baseAddress
                stream.avail_out = UInt32(output.count)
                return (CZ.inflate(&stream, Z_FINISH), Int(stream.total_in))
            }
        }
        guard status == Z_STREAM_END, Int(stream.total_out) == size else { throw ReadError(description: "can't unpack") }
        position += used
        output.removeLast()
        return output
    }

    private static func apply(_ delta: [UInt8], to base: Data) throws -> [UInt8] {
        let base = [UInt8](base)
        var position = 0
        func next() throws -> UInt8 {
            guard position < delta.count else { throw ReadError(description: "damaged object") }
            defer { position += 1 }
            return delta[position]
        }
        func size() throws -> Int {
            var (value, shift) = (0, 0)
            while true {
                let byte = try next()
                value |= Int(byte & 0x7f) << shift
                shift += 7
                if byte & 0x80 == 0 { return value }
            }
        }
        guard try size() == base.count else { throw ReadError(description: "damaged object") }
        let count = try size()
        var result: [UInt8] = []
        result.reserveCapacity(count)
        while position < delta.count {
            let command = try next()
            if command & 0x80 != 0 {
                var (offset, length) = (0, 0)
                for bit in 0..<4 where command & 1 << bit != 0 { offset |= Int(try next()) << (8 * bit) }
                for bit in 0..<3 where command & 0x10 << bit != 0 { length |= Int(try next()) << (8 * bit) }
                if length == 0 { length = 0x10000 }
                guard offset + length <= base.count else { throw ReadError(description: "damaged object") }
                result += base[offset..<offset + length]
            } else {
                guard command != 0, position + Int(command) <= delta.count else { throw ReadError(description: "damaged object") }
                result += delta[position..<position + Int(command)]
                position += Int(command)
            }
        }
        guard result.count == count else { throw ReadError(description: "damaged object") }
        return result
    }

    struct Entry {
        var mode: String
        var name: String
        var object: String
    }

    func entries(ofTree id: String) throws -> [Entry] {
        guard let tree = objects[id], tree.kind == .tree else { throw ReadError(description: "folder \(id) is missing") }
        var rest = [UInt8](tree.data)[...]
        var entries: [Entry] = []
        while let space = rest.firstIndex(of: 32), let end = rest[space...].firstIndex(of: 0), end + 20 < rest.endIndex {
            entries.append(Entry(
                mode: String(decoding: rest[rest.startIndex..<space], as: UTF8.self),
                name: String(decoding: rest[(space + 1)..<end], as: UTF8.self),
                object: Self.hex(rest[(end + 1)...(end + 20)])
            ))
            rest = rest[(end + 21)...]
        }
        guard rest.isEmpty else { throw ReadError(description: "folder \(id) is damaged") }
        return entries
    }

    /// Writes the files of a commit. Returns its submodules: path and commit.
    func checkOut(commit: String, to folder: URL) throws -> [String: String] {
        guard let data = objects[commit]?.data,
              let line = String(decoding: data, as: UTF8.self).split(separator: "\n").first, line.hasPrefix("tree ") else {
            throw ReadError(description: "commit \(commit) is missing")
        }
        var submodules: [String: String] = [:]
        try write(tree: String(line.dropFirst(5)), to: folder, path: "", submodules: &submodules)
        return submodules
    }

    private func write(tree: String, to folder: URL, path: String, submodules: inout [String: String]) throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        for entry in try entries(ofTree: tree) {
            guard ![".", "..", ".git", ""].contains(entry.name.lowercased()), !entry.name.contains("/") else {
                throw ReadError(description: "the file name '\(entry.name)' isn't allowed")
            }
            let file = folder.appendingPathComponent(entry.name)
            // A second entry of the same name could lead out of the folder through a link.
            guard (try? files.attributesOfItem(atPath: file.path)) == nil else {
                throw ReadError(description: "\(path)\(entry.name) is there twice")
            }
            switch entry.mode {
            case "40000":
                try write(tree: entry.object, to: file, path: path + entry.name + "/", submodules: &submodules)
            case "160000":
                try files.createDirectory(at: file, withIntermediateDirectories: true)
                submodules[path + entry.name] = entry.object
            default:
                guard let content = objects[entry.object]?.data else {
                    throw ReadError(description: "file \(path)\(entry.name) is missing")
                }
                if entry.mode == "120000" {
                    try files.createSymbolicLink(atPath: file.path, withDestinationPath: String(decoding: content, as: UTF8.self))
                } else {
                    try content.write(to: file)
                    if entry.mode == "100755" {
                        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
                    }
                }
            }
        }
    }
}
