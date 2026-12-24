import Foundation
import XUtils
#if canImport(Android)
import Android
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// A one-line progress display on stderr, in the style of xtool's other steps:
/// `[Compiling Shaders.metal] 12s`, `[Downloading emulators] 45%`. When stderr isn't a
/// terminal only the final line is written, so logs stay readable.
public struct ProgressLine: Sendable {
    public var label: String

    public init(label: String) {
        self.label = label
    }

    public static var isInteractive: Bool { isatty(STDERR_FILENO) != 0 }

    public func update(_ status: String) {
        guard Self.isInteractive else { return }
        stderrPrint("\r\u{1B}[K[\(label)] \(status)", terminator: "")
    }

    public func finish(_ status: String) {
        stderrPrint("\(Self.isInteractive ? "\r\u{1B}[K" : "")[\(label)] \(status)")
    }

    /// Runs `work` while showing how long it has been running (updated every second).
    public func timed<T: Sendable>(_ work: @Sendable () async throws -> T) async throws -> T {
        let start = ContinuousClock.now
        let ticker = Task {
            while !Task.isCancelled {
                update(Self.format(ContinuousClock.now - start))
                try? await Task.sleep(for: .seconds(1))
            }
        }
        do {
            let result = try await work()
            ticker.cancel()
            _ = await ticker.result
            finish("done in \(Self.format(ContinuousClock.now - start))")
            return result
        } catch {
            ticker.cancel()
            _ = await ticker.result
            finish("failed after \(Self.format(ContinuousClock.now - start))")
            throw error
        }
    }

    public static func format(_ duration: Duration) -> String {
        let seconds = Int(duration.components.seconds)
        return seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
    }

    public static func percent(_ done: Int, of total: Int) -> String {
        guard total > 0 else { return "0%" }
        let mb = { (bytes: Int) in String(format: "%.1f", Double(bytes) / 1_000_000) }
        return "\(done * 100 / total)% (\(mb(done))/\(mb(total)) MB)"
    }
}
