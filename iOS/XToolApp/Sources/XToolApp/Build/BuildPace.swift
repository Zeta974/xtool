import Foundation

/// How a build went, to tell how far the next one of the same project is.
///
/// SwiftBuild finds more to do while it builds, so its own numbers say too much at first. And a few
/// things, like linking, take much longer than the rest. The time that they took last time tells more.
struct BuildPace: Codable, Hashable, Sendable {
    struct Sample: Codable, Hashable, Sendable {
        /// How many things were done
        var count: Int
        /// Seconds after the start of the build
        var time: TimeInterval
    }

    private(set) var samples: [Sample] = []
    private(set) var duration: TimeInterval = 0

    mutating func add(count: Int, at time: TimeInterval) {
        guard count > samples.last?.count ?? 0 else { return }
        // Some builds have thousands.
        if let last = samples.last, time - last.time < 0.25 {
            samples[samples.count - 1].count = count
        } else {
            samples.append(Sample(count: count, time: time))
        }
    }

    mutating func finish(at time: TimeInterval) { duration = time }

    /// How many things were done in the end
    var total: Int { samples.last?.count ?? 0 }

    /// From when to when this many things were done
    func span(of count: Int) -> ClosedRange<TimeInterval> {
        let next = samples.firstIndex { $0.count > count } ?? samples.endIndex
        let start = next == samples.startIndex ? 0 : samples[next - 1].time
        return start...max(start, next == samples.endIndex ? duration : samples[next].time)
    }
}

/// Where a running build is.
struct BuildEstimate: Sendable {
    private let last: BuildPace?
    private(set) var pace = BuildPace()
    /// How many things SwiftBuild has started
    private(set) var started = 0
    private var total = 0
    private var reachedAt: TimeInterval = 0
    /// From 0 to 1. Never goes back.
    private(set) var fraction: Double = 0

    /// - Parameter last: How the last build like this one went
    init(last: BuildPace? = nil) { self.last = last.flatMap { $0.duration > 0 ? $0 : nil } }

    mutating func update(_ message: String, at time: TimeInterval) {
        guard let match = message.firstMatch(of: /(\d+) \/ (\d+)$/),
              let started = Int(match.1), let total = Int(match.2), started > self.started
        else { return }
        self.started = started
        self.total = max(total, self.total)
        reachedAt = time
        pace.add(count: started, at: time)
    }

    mutating func advance(to time: TimeInterval) {
        let new: Double
        if let last {
            // While one thing takes long, the time that it took last time goes by.
            let span = last.span(of: started)
            new = min(span.lowerBound + time - reachedAt, span.upperBound) / last.duration
        } else {
            // Usually about a third more turns up while it builds.
            new = total == 0 ? 0 : Double(started) / Double(total) / 1.3
        }
        // Only the end of the build is 100%.
        fraction = max(fraction, min(new, 0.99))
    }

    /// How many things there are to do. Nil for the first build: SwiftBuild only finds many of them,
    /// such as the SDK's modules that the code needs, while it builds.
    var expectedTotal: Int? {
        last.map { max($0.total, total) }
    }

    /// Nil for the first build
    var secondsLeft: TimeInterval? {
        guard let last else { return nil }
        // This build may be faster or slower than the last one, for example because the iPhone is hot.
        let before = last.span(of: started).lowerBound
        let speed = before < last.duration / 10 ? 1 : min(max(reachedAt / before, 0.5), 2)
        return last.duration * (1 - fraction) * speed
    }
}

extension BuildPace {
    /// A first build does much more than the next ones, which only build what changed.
    private static func key(_ request: BuildRequest, isFirst: Bool) -> String {
        let project = request.project
        return [
            "pace", project.id, project.projectFile ?? "", project.target ?? "",
            request.configuration.rawValue, request.sdk.id, isFirst ? "first" : "next"
        ].joined(separator: " ")
    }

    static func last(for request: BuildRequest, isFirst: Bool) -> BuildPace? {
        UserDefaults.standard.data(forKey: key(request, isFirst: isFirst))
            .flatMap { try? JSONDecoder().decode(BuildPace.self, from: $0) }
    }

    func save(for request: BuildRequest, isFirst: Bool) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.key(request, isFirst: isFirst))
    }
}
