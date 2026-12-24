#if canImport(AppleArchive)
import AppleArchive
import CryptoKit
import Foundation
import System

/// Apple's download of the Metal toolchain: an encrypted Apple Archive with a disk image in it.
public enum MetalToolchainArchive {
    typealias InvalidError = XcodeArchive.InvalidError

    /// Writes the disk image in the archive to `image`.
    ///
    /// - Parameters:
    ///   - key: The key from Apple's catalog, or nil if the archive isn't encrypted
    public static func extractImage(
        from archive: URL, key: Data?, to image: URL, progress: (Double) -> Void = { _ in }
    ) throws {
        // Encryption compresses too, so what's in there usually isn't compressed again.
        let isCompressed = try withContents(of: archive, key: key) { stream in
            var start = Data(count: 4)
            let count = try start.withUnsafeMutableBytes { try stream.read(into: $0) }
            guard count == start.count else { throw unreadable }
            return start.prefix(3) == Data("pbz".utf8)
        }
        try withContents(of: archive, key: key) { stream in
            guard isCompressed else { return try extractImage(from: stream, to: image, progress: progress) }
            guard let plain = ArchiveByteStream.decompressionStream(readingFrom: stream) else { throw unreadable }
            defer { try? plain.close() }
            try extractImage(from: plain, to: image, progress: progress)
        }
    }

    private static func withContents<Result>(
        of archive: URL, key: Data?, _ body: (ArchiveByteStream) throws -> Result
    ) throws -> Result {
        guard let file = ArchiveByteStream.fileStream(
            path: FilePath(archive.path), mode: .readOnly, options: [], permissions: []
        ) else { throw unreadable }
        defer { try? file.close() }
        guard let key else { return try body(file) }

        guard let context = ArchiveEncryptionContext(from: file) else { throw unreadable }
        try context.setSymmetricKey(SymmetricKey(data: key))
        guard let decrypted = ArchiveByteStream.decryptionStream(readingFrom: file, encryptionContext: context) else {
            throw InvalidError(description: "Apple's key doesn't open the Metal toolchain.")
        }
        defer { try? decrypted.close() }
        return try body(decrypted)
    }

    private static var unreadable: InvalidError {
        InvalidError(description: "The Metal toolchain that was downloaded is damaged.")
    }

    private static func extractImage(
        from stream: ArchiveByteStream, to image: URL, progress: (Double) -> Void
    ) throws {
        guard let entries = ArchiveStream.decodeStream(readingFrom: stream) else { throw unreadable }
        defer { try? entries.close() }

        var paths: [String] = []
        while let header = try entries.readHeader() {
            try Task.checkCancellation()
            var path = ""
            if case .string(_, let value)? = header.field(forKey: .init("PAT")) { path = value }
            paths.append(path)
            guard case .blob(_, let count, _)? = header.field(forKey: .init("DAT")) else { continue }
            guard path.hasSuffix(".dmg") else {
                try read(count, from: entries) { _ in }
                continue
            }
            guard FileManager.default.createFile(atPath: image.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: image.path])
            }
            let output = try FileHandle(forWritingTo: image)
            defer { try? output.close() }
            var written: UInt64 = 0
            try read(count, from: entries) { part in
                try output.write(contentsOf: part)
                written += UInt64(part.count)
                progress(Double(written) / Double(max(count, 1)))
            }
            return
        }
        throw InvalidError(description: """
            The Metal toolchain that was downloaded has no disk image, only: \(paths.prefix(20).joined(separator: ", "))
            """)
    }

    private static func read(_ count: UInt64, from entries: ArchiveStream, _ body: (Data) throws -> Void) throws {
        var remaining = count
        var buffer = Data(count: 1 << 22)
        while remaining > 0 {
            try Task.checkCancellation()
            let size = Int(min(remaining, UInt64(buffer.count)))
            try buffer.withUnsafeMutableBytes {
                try entries.readBlob(key: .init("DAT"), into: UnsafeMutableRawBufferPointer(rebasing: $0[..<size]))
            }
            try body(buffer.prefix(size))
            remaining -= UInt64(size)
        }
    }
}
#endif
