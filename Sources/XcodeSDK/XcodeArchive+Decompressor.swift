#if canImport(Compression)
import Compression
import Foundation

extension XcodeArchive.Decompressor {
    /// What iOS and macOS come with
    public static let system = Self(
        // Apple's decoder doesn't want zlib's two-byte header.
        zlib: { decompress($0.dropFirst(2), size: $1, algorithm: COMPRESSION_ZLIB) },
        xz: { decompress($0, size: $1, algorithm: COMPRESSION_LZMA) }
    )

    private static func decompress(_ data: Data, size: Int, algorithm: compression_algorithm) -> Data? {
        guard size > 0, !data.isEmpty else { return size == 0 ? Data() : nil }
        var result = Data(count: size)
        let count = result.withUnsafeMutableBytes { output in
            data.withUnsafeBytes { input in
                compression_decode_buffer(
                    output.baseAddress!.assumingMemoryBound(to: UInt8.self), size,
                    input.baseAddress!.assumingMemoryBound(to: UInt8.self), input.count,
                    nil, algorithm
                )
            }
        }
        return count == size ? result : nil
    }
}
#endif
