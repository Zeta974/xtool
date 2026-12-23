import Foundation

/// Reports how long the steps of a build or an install take, when `XTL_TIMINGS=1` is set.
/// Each line says when the step ran, since steps overlap.
package enum StepTimer {
    package static let isEnabled = ProcessInfo.processInfo.environment["XTL_TIMINGS"] == "1"

    private static let start = ContinuousClock.now

    /// Call at launch, so that times count from there.
    package static func setup() {
        _ = start
    }

    package nonisolated(nonsending) static func measure<T, E: Error>(
        _ step: String,
        _ work: nonisolated(nonsending) () async throws(E) -> T
    ) async throws(E) -> T {
        guard isEnabled else { return try await work() }
        let begin = ContinuousClock.now
        defer { report(step, from: begin) }
        return try await work()
    }

    /// Something that explains why a step took long.
    package static func note(_ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        stderrPrint("[timing] \(message())")
    }

    private static func report(_ step: String, from begin: ContinuousClock.Instant) {
        let end = ContinuousClock.now
        stderrPrint("[timing] \(step): \(format(end - begin)) (\(format(begin - start)) to \(format(end - start)))")
    }

    package static func format(_ duration: Duration) -> String {
        String(format: "%.1fs", duration / .seconds(1))
    }
}
