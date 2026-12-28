import SwiftUI

/// How long something has taken. It can pause and go on.
struct StepTime: Hashable, Sendable {
    private var total: TimeInterval = 0
    private var since: Date?

    var isRunning: Bool { since != nil }

    mutating func start(at date: Date = .now) {
        if since == nil { since = date }
    }

    mutating func stop(at date: Date = .now) {
        total = seconds(at: date)
        since = nil
    }

    func seconds(at date: Date) -> TimeInterval {
        total + (since.map { max(date.timeIntervalSince($0), 0) } ?? 0)
    }

    /// "0.4 s", "38 s" or "1 min 48 s"
    static func text(_ seconds: TimeInterval) -> String {
        if seconds < 9.95 {
            return String(localized: "\(seconds.formatted(.number.precision(.fractionLength(1)))) s")
        }
        let whole = Int(seconds.rounded())
        return whole < 60
            ? String(localized: "\(whole) s")
            : String(localized: "\(whole / 60) min \(whole % 60) s")
    }
}

/// A time that counts while it runs.
struct StepTimeText: View {
    var time: StepTime

    var body: some View {
        Group {
            if time.isRunning {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    // No tenths: they'd stand still between two ticks.
                    let seconds = time.seconds(at: context.date)
                    Text(seconds < 9.95 ? String(localized: "\(Int(seconds)) s") : StepTime.text(seconds))
                }
            } else {
                Text(StepTime.text(time.seconds(at: .now)))
            }
        }
        .monospacedDigit()
        .lineLimit(1)
    }
}
