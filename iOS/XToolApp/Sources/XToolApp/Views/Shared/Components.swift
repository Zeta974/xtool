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
        case .queued, .skipped, .cancelled: .secondary
        case .running: .blue
        case .success: .green
        case .failure: .red
        }
    }

    var symbol: String {
        switch self {
        case .queued: "circle.dotted"
        case .running: "circle.dashed"
        case .success: "checkmark.circle.fill"
        case .failure: "xmark.circle.fill"
        case .cancelled: "stop.circle"
        case .skipped: "minus.circle"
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
                Image(systemName: outcome.symbol)
                    .foregroundStyle(outcome.color)
            }
        }
        .frame(width: 22, height: 22)
    }
}

/// A rounded square with the project's initials, coloured from its name.
struct ProjectBadge: View {
    var name: String
    var size: CGFloat = 36

    private static let palette: [Color] = [.indigo, .orange, .teal, .pink, .blue, .purple, .green, .brown]

    var body: some View {
        let hash = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        let color = Self.palette[hash % Self.palette.count]
        let letters = name.split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " })
            .prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
        RoundedRectangle(cornerRadius: size / 4, style: .continuous)
            .fill(color.gradient)
            .frame(width: size, height: size)
            .overlay {
                Text(letters.isEmpty ? "?" : letters)
                    .font(.system(size: size * 0.4, weight: .bold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

/// Shows an error in a list, with a retry button.
struct ErrorRow: View {
    var message: String
    var retry: (() async -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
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
}

extension Int {
    var byteCount: String {
        Int64(self).formatted(.byteCount(style: .file))
    }
}
