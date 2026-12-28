import SwiftUI

/// A small coloured capsule, e.g. "Building", "1:1", "Failed".
struct StatusChip: View {
    var text: LocalizedStringKey
    var color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: .capsule)
    }
}

extension Outcome {
    var title: LocalizedStringKey {
        switch self {
        case .queued: "Queued"
        case .running: "Building"
        case .success: "Passed"
        case .failure: "Failed"
        case .cancelled: "Stopped"
        case .skipped: "Skipped"
        }
    }

    var color: Color {
        switch self {
        case .queued, .skipped, .cancelled: Primer.muted
        case .running: Primer.attention
        case .success: Primer.success
        case .failure: Primer.danger
        }
    }

    var octicon: Octicon {
        switch self {
        case .queued: .clock
        case .running: .dotFill
        case .success: .checkCircleFill
        case .failure: .xCircleFill
        case .cancelled: .stop
        case .skipped: .skip
        }
    }
}

/// The step icon in the Build list: a spinner while running.
struct OutcomeIcon: View {
    var outcome: Outcome

    var body: some View {
        Group {
            if outcome == .running {
                ProgressView().controlSize(.small)
            } else {
                Image(octicon: outcome.octicon, size: 17)
                    .foregroundStyle(outcome.color)
            }
        }
        .frame(width: 22, height: 22)
    }
}

/// Shows an error in a list, with a retry button.
struct ErrorRow: View {
    var message: String
    var retry: (() async -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(verbatim: message, octicon: .alert)
                .foregroundStyle(Primer.attention)
            if let retry {
                Button("Try again") { Task { await retry() } }
                    .buttonStyle(.bordered)
            }
        }
    }
}

extension Date {
    var relative: String {
        formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
    }

    /// Never in weeks: "in 7 days". The last day in hours.
    var relativeInDays: String {
        let days = Int((timeIntervalSinceNow / (24 * 60 * 60)).rounded(.up))
        return days > 1 ? String(localized: "in \(days) days") : relative
    }
}

extension Int {
    var byteCount: String {
        Int64(self).formatted(.byteCount(style: .file))
    }
}
