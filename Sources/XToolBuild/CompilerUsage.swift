import Foundation

/// Counts how many compilers ran for how long, and what kept more from starting.
struct CompilerUsage {
    enum Hold: CaseIterable {
        case memory, folder, alone

        fileprivate var reason: String {
            switch self {
            case .memory: "for free memory"
            case .folder: "for tools in another folder"
            case .alone: "for a Metal compiler"
            }
        }
    }

    private var last: (time: ContinuousClock.Instant, running: Int, hold: Hold?)?
    private var busy = Duration.zero
    private var work = Duration.zero
    /// Between two compilers. The time after the last one only counts once another starts.
    private var pauses = Duration.zero
    private var pause = Duration.zero
    private var most = 0
    private var held: [Hold: Duration] = [:]

    /// Must be called whenever one of these changes.
    mutating func count(running: Int, hold: Hold?, at time: ContinuousClock.Instant = .now) {
        if let last {
            let duration = last.time.duration(to: time)
            if last.running > 0 { busy += duration } else if busy > .zero { pause += duration }
            work += duration * last.running
            if let hold = last.hold { held[hold, default: .zero] += duration }
        }
        if running > 0 { (pauses, pause) = (pauses + pause, .zero) }
        last = (time, running, hold)
        most = max(most, running)
    }

    /// nil if nothing ran
    var description: String? {
        guard busy > .zero else { return nil }
        let average = (work / busy * 10).rounded() / 10
        var text = "Compilers: \(Self.seconds(work)) of work in \(Self.seconds(busy)), "
            + "\(most) at the same time at most, \(average) on average."
        let waits = Hold.allCases.compactMap { hold in
            held[hold].flatMap { $0 < .milliseconds(500) ? nil : "\(Self.seconds($0)) \(hold.reason)" }
        }
        if !waits.isEmpty { text += " Others had to wait \(waits.joined(separator: ", "))." }
        if pauses >= .milliseconds(500) { text += " In between, none ran for \(Self.seconds(pauses))." }
        return text
    }

    private static func seconds(_ duration: Duration) -> String {
        "\(Int((duration / .seconds(1)).rounded())) s"
    }
}
