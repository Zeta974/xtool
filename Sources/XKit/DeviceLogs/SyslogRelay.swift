import Foundation
import SwiftyMobileDevice
import libimobiledevice

/// `com.apple.syslog_relay`: the device's log stream as text, as `idevicesyslog` reads it.
public final class SyslogRelay: Sendable {
    public enum Error: LocalizedError {
        case couldNotStart(code: Int)
        case closed(code: Int)

        public var errorDescription: String? {
            switch self {
            case .couldNotStart(let code): "Couldn't start the device's log service (error \(code))."
            case .closed(let code): "The device closed the log stream (error \(code))."
            }
        }
    }

    // only used by one `lines()` task at a time
    private nonisolated(unsafe) let client: syslog_relay_client_t
    /// Keeps the connection's heartbeat going: over Wi-Fi iOS closes services without one.
    private let connection: Connection

    public init(connection: Connection) async throws {
        self.connection = connection
        let device = connection.device
        let service = try LockdownClient.ServiceDescriptor(
            client: connection.client, serviceIdentifier: SYSLOG_RELAY_SERVICE_NAME
        )
        var client: syslog_relay_client_t?
        let result = syslog_relay_client_new(device.raw, service.raw, &client)
        guard result == SYSLOG_RELAY_E_SUCCESS, let client else {
            throw Error.couldNotStart(code: Int(result.rawValue))
        }
        self.client = client
    }

    deinit { syslog_relay_client_free(client) }

    /// The log, line by line, until the device goes away or the consuming task is cancelled.
    /// Call it once per relay.
    public func lines() -> AsyncThrowingStream<String, any Swift.Error> {
        let (stream, continuation) = AsyncThrowingStream<String, any Swift.Error>.makeStream(
            // A phone logs a lot; drop the oldest lines rather than grow without bound.
            bufferingPolicy: .bufferingNewest(10_000)
        )
        // The reads block for up to half a second each, so they get their own thread.
        let thread = Thread { [self] in
            var splitter = LineSplitter()
            while !Thread.current.isCancelled {
                do {
                    guard let chunk = try receive() else { continue }
                    for line in splitter.append(chunk) { continuation.yield(line) }
                } catch {
                    continuation.finish(throwing: error)
                    return
                }
            }
        }
        thread.name = "xtool syslog"
        nonisolated(unsafe) let reader = thread
        continuation.onTermination = { _ in reader.cancel() }
        thread.start()
        return stream
    }

    /// Splits the relay's bytes into lines. Lines end in "\n"; the relay separates messages
    /// with NUL bytes too.
    struct LineSplitter {
        private var pending: [UInt8] = []

        mutating func append(_ chunk: [UInt8]) -> [String] {
            pending += chunk
            var lines: [String] = []
            var start = 0
            for index in pending.indices where pending[index] == 0x0A || pending[index] == 0 {
                if index > start {
                    lines.append(String(decoding: pending[start..<index], as: UTF8.self))
                }
                start = index + 1
            }
            pending.removeSubrange(..<start)
            return lines
        }
    }

    /// The next bytes, or nil if none arrived within half a second.
    private func receive() throws -> [UInt8]? {
        var buffer = [CChar](repeating: 0, count: 4096)
        var received: UInt32 = 0
        let result = syslog_relay_receive_with_timeout(client, &buffer, UInt32(buffer.count), &received, 500)
        switch result {
        case SYSLOG_RELAY_E_SUCCESS where received > 0:
            return buffer.prefix(Int(received)).map { UInt8(bitPattern: $0) }
        case SYSLOG_RELAY_E_SUCCESS, SYSLOG_RELAY_E_TIMEOUT:
            return nil
        default:
            throw Error.closed(code: Int(result.rawValue))
        }
    }
}
