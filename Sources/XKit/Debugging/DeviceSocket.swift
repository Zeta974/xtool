#if canImport(Android)
import Android
#elseif canImport(Glibc)
import Glibc
#endif
import ConcurrencyExtras
import Foundation

/// A connected socket that's read from a thread of its own.
public final class DeviceSocket: Sendable {
    public struct Closed: LocalizedError {
        public var errorDescription: String? { "The connection to the device was lost." }
    }

    /// What arrives, until the other side or ``close()`` ends it. Only for one reader.
    public let chunks: AsyncStream<Data>

    /// Nil once closed: its number may belong to another file then.
    private let descriptor: LockIsolated<CInt?>

    /// - Parameter descriptor: A socket that this closes.
    public init(descriptor: CInt) {
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) & ~O_NONBLOCK)
        let current = LockIsolated<CInt?>(descriptor)
        self.descriptor = current
        let (chunks, continuation) = AsyncStream.makeStream(of: Data.self)
        self.chunks = chunks
        let thread = Thread {
            var buffer = [UInt8](repeating: 0, count: 64 << 10)
            while true {
                let count = read(descriptor, &buffer, buffer.count)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { break }
                continuation.yield(Data(buffer.prefix(count)))
            }
            current.setValue(nil)
            Self.end(descriptor)
            continuation.finish()
        }
        thread.name = "xtool device socket"
        thread.start()
    }

    deinit { close() }

    /// Blocks while the device doesn't read.
    public func write(_ data: Data) throws {
        guard let descriptor = descriptor.value else { throw Closed() }
        try data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = send(descriptor, bytes.baseAddress! + sent, bytes.count - sent, Self.sendFlags)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw Closed() }
                sent += count
            }
        }
    }

    /// Ends `chunks`. The thread that reads closes the socket.
    public func close() {
        descriptor.withValue { descriptor in
            if let descriptor { shutdown(descriptor, CInt(SHUT_RDWR)) }
        }
    }

    private static func end(_ descriptor: CInt) {
        #if canImport(Darwin)
        Darwin.close(descriptor)
        #elseif canImport(Android)
        Android.close(descriptor)
        #else
        Glibc.close(descriptor)
        #endif
    }

    #if canImport(Darwin)
    private static let sendFlags: CInt = 0
    #else
    private static let sendFlags = CInt(0x4000) // MSG_NOSIGNAL
    #endif
}
