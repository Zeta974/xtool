import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Android)
import Android
#elseif canImport(Glibc)
import Glibc
#endif

/// Unpacks the wanted files of an Xcode `.xip`, straight from the archive.
///
/// Xcode is more than 10 GB unpacked, and an iPhone needs a small part of that. So nothing else is
/// ever written to disk, unlike with libunxip, which the command line tool uses.
///
/// A `.xip` is a `xar` archive with a file named `Content`, a `cpio` archive that is compressed in
/// independent blocks (`pbzx`).
public struct XcodeArchive {
    public struct InvalidError: Error, CustomStringConvertible {
        public var description: String
    }

    /// Decompresses data to a known size, or returns nil.
    public struct Decompressor: Sendable {
        /// Data in zlib's format
        public var zlib: @Sendable (_ data: Data, _ size: Int) -> Data?
        /// Data in xz's format
        public var xz: @Sendable (_ data: Data, _ size: Int) -> Data?

        public init(
            zlib: @escaping @Sendable (_ data: Data, _ size: Int) -> Data?,
            xz: @escaping @Sendable (_ data: Data, _ size: Int) -> Data?
        ) {
            self.zlib = zlib
            self.xz = xz
        }
    }

    private let file: FileHandle
    private let decompressor: Decompressor
    private let end: UInt64
    private let blockSize: UInt64

    public init(url: URL, decompressor: Decompressor) throws {
        file = try FileHandle(forReadingFrom: url)
        self.decompressor = decompressor

        let header = try Self.read(28, from: file)
        guard header.prefix(4) == Data("xar!".utf8) else {
            throw InvalidError(description: "\(url.lastPathComponent) isn't an Xcode .xip.")
        }
        let headerSize = UInt64(header.integer(at: 4, as: UInt16.self))
        let compressedSize = header.integer(at: 8, as: UInt64.self)
        let contentsSize = header.integer(at: 16, as: UInt64.self)
        guard compressedSize < 1 << 24, contentsSize < 1 << 24 else {
            throw InvalidError(description: "\(url.lastPathComponent) is damaged.")
        }
        try file.seek(toOffset: headerSize)
        guard let contents = decompressor.zlib(try Self.read(Int(compressedSize), from: file), Int(contentsSize)),
              let content = Self.content(in: String(decoding: contents, as: UTF8.self)) else {
            throw InvalidError(description: "\(url.lastPathComponent) has no Xcode in it.")
        }
        let start = headerSize + compressedSize + content.offset
        end = start + content.length
        guard try file.seekToEnd() >= end else {
            throw InvalidError(description: "\(url.lastPathComponent) is incomplete.")
        }
        try file.seek(toOffset: start)
        guard try Self.read(4, from: file) == Data("pbzx".utf8) else {
            throw InvalidError(description: "\(url.lastPathComponent) is compressed in an unknown way.")
        }
        blockSize = try Self.read(8, from: file).integer(at: 0, as: UInt64.self)
        guard blockSize > 0, blockSize <= 1 << 28 else {
            throw InvalidError(description: "\(url.lastPathComponent) is damaged.")
        }
    }

    /// Where `Content` is, from the archive's table of contents (XML).
    static func content(in contents: String) -> (offset: UInt64, length: UInt64)? {
        func number(_ tag: String, in text: Substring) -> UInt64? {
            guard let start = text.range(of: "<\(tag)>"),
                  let end = text.range(of: "</\(tag)>", range: start.upperBound..<text.endIndex) else { return nil }
            return UInt64(text[start.upperBound..<end.lowerBound])
        }
        var rest = contents[...]
        while let start = rest.range(of: "<file ") {
            let next = rest.range(of: "<file ", range: start.upperBound..<rest.endIndex)?.lowerBound ?? rest.endIndex
            let entry = rest[start.upperBound..<next]
            if entry.contains("<name>Content</name>"), let data = entry.range(of: "<data>"),
               let offset = number("offset", in: entry[data.upperBound...]),
               let length = number("length", in: entry[data.upperBound...]) {
                return (offset, length)
            }
            rest = rest[next...]
        }
        return nil
    }

    /// Writes the files that `wanted` picks into `directory`.
    ///
    /// - Parameters:
    ///   - wanted: Gets each path inside the app, e.g. `Contents/Info.plist`. It has to pick the
    ///     folders around the files it picks.
    ///   - progress: The part of the archive that is done, from 0 to 1.
    public func extract(
        to directory: URL,
        wanted: @escaping (Substring) -> Bool,
        progress: (Double) -> Void = { _ in }
    ) throws {
        let writer = try ArchiveWriter(directory: directory, wanted: wanted)
        defer { writer.close() }
        // Each block takes twice its size in memory (usually 16 MB) while it's decompressed.
        let width = min(max(ProcessInfo.processInfo.activeProcessorCount, 1), 6)
        let start = try file.offset()
        var isLast = false
        while !isLast, !writer.isDone {
            try Task.checkCancellation()
            var blocks: [(data: Data, size: Int)] = []
            while blocks.count < width, !isLast {
                let header = try Self.read(16, from: file)
                let size = header.integer(at: 0, as: UInt64.self)
                let compressedSize = header.integer(at: 8, as: UInt64.self)
                guard size <= blockSize, compressedSize <= 2 * blockSize, try file.offset() + compressedSize <= end else {
                    throw InvalidError(description: "The Xcode download is damaged.")
                }
                blocks.append((try Self.read(Int(compressedSize), from: file), Int(size)))
                isLast = size < blockSize
            }
            for block in Self.decompress(blocks, xz: decompressor.xz) {
                guard let block else { throw InvalidError(description: "The Xcode download is damaged.") }
                try writer.append(block)
            }
            progress(min(Double(try file.offset() - start) / Double(max(end - start, 1)), 1))
        }
        guard writer.isDone else { throw InvalidError(description: "The Xcode download is incomplete.") }
    }

    /// Decompresses independent blocks at the same time.
    static func decompress(
        _ blocks: [(data: Data, size: Int)], xz: @escaping @Sendable (_ data: Data, _ size: Int) -> Data?
    ) -> [Data?] {
        let results = Results(count: blocks.count)
        DispatchQueue.concurrentPerform(iterations: blocks.count) { index in
            let block = blocks[index]
            // Blocks that don't get smaller are stored as they are.
            results[index] = block.data.count == block.size ? block.data : xz(block.data, block.size)
        }
        return results.values
    }

    private final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var values: [Data?]

        init(count: Int) { values = Array(repeating: nil, count: count) }

        subscript(index: Int) -> Data? {
            get { lock.withLock { values[index] } }
            set { lock.withLock { values[index] = newValue } }
        }
    }

    private static func read(_ count: Int, from file: FileHandle) throws -> Data {
        guard count > 0 else { return Data() }
        guard let data = try file.read(upToCount: count), data.count == count else {
            throw InvalidError(description: "The Xcode download is incomplete.")
        }
        return data
    }
}

/// Reads a `cpio` archive piece by piece, and writes the files that are wanted.
private final class ArchiveWriter {
    private struct Entry {
        var path: String
        /// The same for all names of one file (hard links)
        var file: UInt64
        var hasOtherNames: Bool
        var mode: Int
        var remaining: Int
    }

    private enum Kind {
        static let mask = 0o170000
        static let directory = 0o040000
        static let regular = 0o100000
        static let link = 0o120000
    }

    private static let headerSize = 76

    private(set) var isDone = false
    private let root: String
    /// Files that aren't wanted themselves, but that a wanted file may turn out to be a link to
    private let spare: String
    private let wanted: (Substring) -> Bool

    private var header = Data()
    private var entry: Entry?
    private var output: Int32 = -1
    private var linkTarget: Data?
    /// The first path of each file with several names
    private var firstPaths: [UInt64: String] = [:]
    /// Everything goes into these, so a link in the archive can't lead out of the folder.
    private var directories: Set<String> = [""]

    init(directory: URL, wanted: @escaping (Substring) -> Bool) throws {
        root = directory.path
        spare = directory.appendingPathComponent(".spare").path
        self.wanted = wanted
        try FileManager.default.createDirectory(atPath: spare, withIntermediateDirectories: true)
    }

    func close() {
        if output >= 0 { closeFile(output) }
        output = -1
        try? FileManager.default.removeItem(atPath: spare)
    }

    func append(_ data: Data) throws {
        var rest = data[...]
        while !rest.isEmpty, !isDone {
            if entry == nil {
                try readHeader(&rest)
            } else {
                try readContents(&rest)
            }
        }
    }

    private func readHeader(_ data: inout Data) throws {
        func fill(to count: Int) -> Bool {
            let missing = data.prefix(max(count - header.count, 0))
            header.append(missing)
            data = data.dropFirst(missing.count)
            return header.count >= count
        }
        guard fill(to: Self.headerSize) else { return }
        guard header.prefix(6) == Data("070707".utf8) else { throw damaged }
        let nameSize = try octal(59, 6)
        guard nameSize > 1 else { throw damaged }
        guard fill(to: Self.headerSize + nameSize) else { return }

        let name = String(decoding: header[Self.headerSize..<(Self.headerSize + nameSize - 1)], as: UTF8.self)
        let entry = Entry(
            path: name,
            file: UInt64(try octal(6, 6)) << 18 | UInt64(try octal(12, 6)),
            hasOtherNames: try octal(36, 6) > 1,
            mode: try octal(18, 6),
            remaining: try octal(65, 11)
        )
        header.removeAll(keepingCapacity: true)
        if name == "TRAILER!!!" {
            isDone = true
            return
        }
        self.entry = entry
        try begin(entry)
        if entry.remaining == 0 { try finish() }
    }

    private func readContents(_ data: inout Data) throws {
        let part = data.prefix(entry?.remaining ?? 0)
        if output >= 0 {
            try write(part)
        } else if linkTarget != nil {
            linkTarget?.append(part)
            guard linkTarget?.count ?? 0 <= 4096 else { throw damaged }
        }
        data = data.dropFirst(part.count)
        entry?.remaining -= part.count
        if entry?.remaining == 0 { try finish() }
    }

    /// The path inside the app: `./Xcode.app/Contents/Info.plist` gives `Contents/Info.plist`.
    private func pathInApp(_ path: String) -> Substring? {
        var parts = path.split(separator: "/")[...]
        if parts.first == "." { parts.removeFirst() }
        guard parts.first?.hasSuffix(".app") == true, !parts.contains("..") else { return nil }
        parts.removeFirst()
        return parts.joined(separator: "/")[...]
    }

    private func begin(_ entry: Entry) throws {
        guard let path = pathInApp(entry.path), !path.isEmpty else { return }
        let isWanted = wanted(path)
        let kind = entry.mode & Kind.mask
        let isShared = kind == Kind.regular && entry.hasOtherNames
        guard isWanted || isShared else { return }

        let destination = "\(root)/\(path)"
        if isWanted {
            let parent = path.lastIndex(of: "/").map { String(path[..<$0]) } ?? ""
            guard directories.contains(parent) else { throw damaged }
        }
        switch kind {
        case Kind.directory:
            try check(mkdir(destination, 0o755), path)
            directories.insert(String(path))
        case Kind.link:
            linkTarget = Data()
        case Kind.regular:
            if isShared, let first = firstPaths[entry.file] {
                if isWanted { try check(link(first, destination), path) }
                return
            }
            let target = isWanted ? destination : "\(spare)/\(entry.file)"
            let permissions: mode_t = entry.mode & 0o111 == 0 ? 0o644 : 0o755
            output = open(target, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, permissions)
            try check(output, path)
            if isShared { firstPaths[entry.file] = target }
        default:
            break
        }
    }

    private func finish() throws {
        if output >= 0 {
            closeFile(output)
            output = -1
        }
        if let linkTarget, let path = entry.flatMap({ pathInApp($0.path) }) {
            try check(symlink(String(decoding: linkTarget, as: UTF8.self), "\(root)/\(path)"), path)
        }
        linkTarget = nil
        entry = nil
    }

    private func write(_ data: Data) throws {
        try data.withUnsafeBytes { bytes in
            var written = 0
            while written < bytes.count {
                let count = writeFile(output, bytes.baseAddress! + written, bytes.count - written)
                if count < 0, errno == EINTR { continue }
                try check(count, entry?.path ?? "")
                written += count
            }
        }
    }

    private func check(_ result: Int, _ path: some StringProtocol) throws {
        guard result < 0 else { return }
        let error = errno
        guard error != ENOSPC else { throw XcodeArchive.InvalidError(description: "There isn't enough free space.") }
        throw XcodeArchive.InvalidError(description: "Couldn't write \(path): \(String(cString: strerror(error)))")
    }

    private func check(_ result: Int32, _ path: some StringProtocol) throws {
        try check(Int(result), path)
    }

    private func octal(_ start: Int, _ count: Int) throws -> Int {
        guard let value = Int(String(decoding: header[start..<(start + count)], as: UTF8.self), radix: 8) else {
            throw damaged
        }
        return value
    }

    private var damaged: XcodeArchive.InvalidError { .init(description: "The Xcode download is damaged.") }
}

// The class above has methods with these names.
private func closeFile(_ descriptor: Int32) { _ = close(descriptor) }
private func writeFile(_ descriptor: Int32, _ data: UnsafeRawPointer, _ count: Int) -> Int {
    write(descriptor, data, count)
}

extension Data {
    func integer<Integer: FixedWidthInteger>(at offset: Int, as type: Integer.Type) -> Integer {
        dropFirst(offset).prefix(MemoryLayout<Integer>.size).reduce(0) { $0 << 8 | Integer($1) }
    }
}
