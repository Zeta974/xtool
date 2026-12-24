import Foundation
#if canImport(AppleArchive)
import AppleArchive
import CryptoKit
import System
#endif

/// Apple's download of the Metal toolchain, which has a disk image in it.
///
/// It's an encrypted Apple Archive with instructions for an installer. Some of those have data: a
/// compressed Apple Archive with files. The disk image is in the first one.
public enum MetalToolchainArchive {
    typealias InvalidError = XcodeArchive.InvalidError

    #if canImport(AppleArchive)
    /// Writes the disk image in the archive to `image`.
    ///
    /// - Parameter key: The key from Apple's catalog, or nil if the archive isn't encrypted
    public static func extractImage(
        from archive: URL, key: Data?, to image: URL, decompressor: XcodeArchive.Decompressor,
        progress: (Double) -> Void = { _ in }
    ) throws {
        guard let file = ArchiveByteStream.fileStream(
            path: FilePath(archive.path), mode: .readOnly, options: [], permissions: []
        ) else { throw damaged }
        defer { try? file.close() }
        guard let key else {
            return try extractImage(from: input(file), to: image, decompressor: decompressor, progress: progress)
        }

        guard let context = ArchiveEncryptionContext(from: file) else { throw damaged }
        try context.setSymmetricKey(SymmetricKey(data: key))
        guard let decrypted = ArchiveByteStream.decryptionStream(readingFrom: file, encryptionContext: context) else {
            throw InvalidError(description: "Apple's key doesn't open the Metal toolchain.")
        }
        defer { try? decrypted.close() }
        try extractImage(from: input(decrypted), to: image, decompressor: decompressor, progress: progress)
    }

    private static func input(_ stream: ArchiveByteStream) -> ArchiveInput {
        ArchiveInput { count in
            var data = Data(count: count)
            let read = try data.withUnsafeMutableBytes { try stream.read(into: $0) }
            return data.prefix(read)
        }
    }
    #endif

    static func extractImage(
        from input: ArchiveInput, to image: URL, decompressor: XcodeArchive.Decompressor,
        progress: (Double) -> Void = { _ in }
    ) throws {
        var paths: [String] = []
        while let entry = try ArchiveEntry(from: input) {
            for blob in entry.blobs {
                guard entry.operation == UInt8(ascii: "E"), blob.key == "DAT" else {
                    try input.skip(blob.size)
                    continue
                }
                let data = input.part(blob.size)
                let files = CompressedInput(data, xz: decompressor.xz).input
                while let file = try ArchiveEntry(from: files) {
                    paths.append(file.path)
                    guard file.path.hasSuffix(".dmg"), let first = file.blobs.first, first.key == "DAT" else {
                        for blob in file.blobs { try files.skip(blob.size) }
                        continue
                    }
                    return try write(files.part(first.size), size: first.size, to: image, progress: progress)
                }
            }
        }
        throw InvalidError(description: """
            The Metal toolchain that was downloaded has no disk image, only: \(paths.prefix(20).joined(separator: ", "))
            """)
    }

    private static func write(
        _ input: ArchiveInput, size: UInt64, to image: URL, progress: (Double) -> Void
    ) throws {
        guard FileManager.default.createFile(atPath: image.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: image.path])
        }
        let output = try FileHandle(forWritingTo: image)
        defer { try? output.close() }
        var written: UInt64 = 0
        while written < size {
            try Task.checkCancellation()
            let data = try input.read(Int(min(size - written, 1 << 22)))
            try output.write(contentsOf: data)
            written += UInt64(data.count)
            progress(Double(written) / Double(size))
        }
    }

    fileprivate static var damaged: InvalidError {
        InvalidError(description: "The Metal toolchain that was downloaded is damaged.")
    }
}

/// Data that comes in order
final class ArchiveInput {
    /// Gives up to as many bytes as it's asked for, and none at the end
    private let next: (Int) throws -> Data

    init(_ next: @escaping (Int) throws -> Data) { self.next = next }

    /// Gives fewer bytes only at the end.
    func readUpTo(_ count: Int) throws -> Data {
        var result = Data()
        while result.count < count {
            let data = try next(count - result.count)
            if data.isEmpty { break }
            result.append(data)
        }
        return result
    }

    func read(_ count: Int) throws -> Data {
        let data = try readUpTo(count)
        guard data.count == count else { throw MetalToolchainArchive.damaged }
        return data
    }

    func skip(_ count: UInt64) throws {
        var remaining = count
        while remaining > 0 {
            try Task.checkCancellation()
            remaining -= UInt64(try read(Int(min(remaining, 1 << 22))).count)
        }
    }

    /// The next bytes as an input of their own. Only one of both can be read at a time.
    func part(_ size: UInt64) -> ArchiveInput {
        var remaining = size
        return ArchiveInput { count in
            let data = try self.readUpTo(Int(min(UInt64(count), remaining)))
            remaining -= UInt64(data.count)
            return data
        }
    }
}

/// The header of one entry in an Apple Archive. The data of its blobs comes after it, in the same order.
private struct ArchiveEntry {
    var operation: UInt8?
    var path = ""
    var blobs: [(key: String, size: UInt64)] = []

    /// Returns nil at the end.
    init?(from input: ArchiveInput) throws {
        let start = try input.readUpTo(6)
        if start.isEmpty { return nil }
        guard start.count == 6, start.prefix(4) == Data("AA01".utf8) else { throw MetalToolchainArchive.damaged }
        let size = Int(start.little(at: 4, as: UInt16.self))
        guard size >= start.count else { throw MetalToolchainArchive.damaged }
        let fields = try input.read(size - start.count)
        var position = 0

        func take(_ count: Int) throws -> Data {
            guard position + count <= fields.count else { throw MetalToolchainArchive.damaged }
            defer { position += count }
            return Data(fields.dropFirst(position).prefix(count))
        }
        func number(_ size: Int) throws -> UInt64 { try take(size).reversed().reduce(0) { $0 << 8 | UInt64($1) } }

        let numbers: [Character: Int] = ["1": 1, "2": 2, "4": 4, "8": 8]
        let blobSizes: [Character: Int] = ["A": 2, "B": 4, "C": 8]
        // Flags, checksums and times
        let others: [Character: Int] = ["*": 0, "F": 4, "G": 20, "H": 32, "I": 48, "J": 64, "S": 8, "T": 12]
        while position < fields.count {
            let name = String(decoding: try take(4), as: UTF8.self)
            guard name.count == 4, let kind = name.last else { throw MetalToolchainArchive.damaged }
            let key = String(name.dropLast())
            if let size = numbers[kind] {
                let value = try number(size)
                if key == "YOP" { operation = UInt8(truncatingIfNeeded: value) }
            } else if let size = blobSizes[kind] {
                blobs.append((key, try number(size)))
            } else if kind == "P" {
                let text = String(decoding: try take(Int(number(2))), as: UTF8.self)
                if key == "PAT" { path = text }
            } else if let size = others[kind] {
                _ = try take(size)
            } else {
                throw MetalToolchainArchive.damaged
            }
        }
    }
}

/// Decompresses `pbzx`: blocks that are compressed on their own, several at a time.
private final class CompressedInput {
    private let source: ArchiveInput
    private let xz: @Sendable (Data, Int) -> Data?
    private var blockSize: UInt64?
    private var isDone = false
    /// Decompressed data that wasn't read yet
    private var ready: [Data] = []

    init(_ source: ArchiveInput, xz: @escaping @Sendable (Data, Int) -> Data?) {
        self.source = source
        self.xz = xz
    }

    var input: ArchiveInput { ArchiveInput(next) }

    private func next(_ count: Int) throws -> Data {
        if ready.isEmpty { try fill() }
        guard let first = ready.first else { return Data() }
        if first.count <= count {
            ready.removeFirst()
            return first
        }
        ready[0] = first.dropFirst(count)
        return first.prefix(count)
    }

    private func fill() throws {
        if blockSize == nil {
            let start = try source.read(12)
            guard start.prefix(4) == Data("pbzx".utf8) else { throw MetalToolchainArchive.damaged }
            blockSize = start.integer(at: 4, as: UInt64.self)
        }
        guard let blockSize, blockSize > 0, blockSize <= 1 << 26 else { throw MetalToolchainArchive.damaged }
        var blocks: [(data: Data, size: Int)] = []
        while blocks.count < min(max(ProcessInfo.processInfo.activeProcessorCount, 1), 4), !isDone {
            let header = try source.readUpTo(16)
            if header.isEmpty {
                isDone = true
                break
            }
            guard header.count == 16 else { throw MetalToolchainArchive.damaged }
            let (size, stored) = (header.integer(at: 0, as: UInt64.self), header.integer(at: 8, as: UInt64.self))
            guard size <= blockSize, stored <= 2 * blockSize else { throw MetalToolchainArchive.damaged }
            blocks.append((try source.read(Int(stored)), Int(size)))
            isDone = size < blockSize
        }
        ready = try XcodeArchive.decompress(blocks, xz: xz).map {
            guard let data = $0 else { throw MetalToolchainArchive.damaged }
            return data
        }.filter { !$0.isEmpty }
    }
}
