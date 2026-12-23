import SwiftUI

/// The log of the last build, with filters.
struct LogView: View {
    var query: String
    @Environment(BuildController.self) private var build
    @State private var filter: Filter = .all

    enum Filter: Hashable { case all, errors, warnings }

    private var lines: [LogEntry] {
        build.log.filter { entry in
            let isKept = switch filter {
            case .all: true
            case .errors: entry.kind == .error
            case .warnings: entry.kind == .warning
            }
            return isKept && (query.isEmpty || entry.contains(query))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Not a ChipBar: the header above takes the width of a scroll view that touches it.
            HStack(spacing: 8) {
                ChipMenu(title: "Show", selection: $filter, options: [
                    ChipOption(.all, String(localized: "All lines")),
                    ChipOption(.errors, String(localized: "Errors")),
                    ChipOption(.warnings, String(localized: "Warnings")),
                ], octicon: .filter, neutral: .all)
                Spacer()
                shareMenu
            }
            .padding(.horizontal)
            .padding(.vertical, 6)

            // Long lines wrap: a lazy stack that also scrolls sideways changes its width as lines
            // come into view.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(lines) { LogLine(entry: $0) }
                }
                .font(.system(size: 11.5, design: .monospaced))
                .padding(12)
            }
            .scrollEdgeEffectHidden(true, for: .top)
            .logBackground()
            .clipShape(.rect(cornerRadius: 16))
            .padding(.horizontal)
            .overlay {
                if build.log.isEmpty {
                    Text("The log of your next build shows here.")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .padding(40)
                }
            }
        }
    }

    private var shareMenu: some View {
        ShareLink(item: build.log.map(\.line).joined(separator: "\n")) {
            Image(octicon: .share)
        }
        .disabled(build.log.isEmpty)
        .accessibilityLabel("Share log")
    }
}
