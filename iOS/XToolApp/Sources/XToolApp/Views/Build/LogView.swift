import SwiftUI

/// The log of the last build, with filters.
struct LogView: View {
    var query: String
    @Environment(BuildController.self) private var build
    @State private var filter: Filter = .all

    enum Filter: Hashable { case all, errors, warnings }

    private var lines: [(offset: Int, element: Substring)] {
        Array(build.log.split(separator: "\n", omittingEmptySubsequences: false).enumerated()).filter { _, line in
            let lower = line.lowercased()
            let kept = switch filter {
            case .all: true
            case .errors: lower.contains("error")
            case .warnings: lower.contains("warning")
            }
            return kept && (query.isEmpty || line.localizedCaseInsensitiveContains(query))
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
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(lines, id: \.offset) { _, line in
                        Text(Self.clean(line))
                            .foregroundStyle(Self.color(for: line))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .padding(12)
            }
            .scrollEdgeEffectHidden(true, for: .top)
            .background(Color(white: 0.11))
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
        ShareLink(item: build.log) {
            Image(octicon: .share)
        }
        .disabled(build.log.isEmpty)
        .accessibilityLabel("Share log")
    }

    /// Drops the timestamp GitHub puts on every line.
    static func clean(_ line: Substring) -> String {
        let text = String(line)
        if text.count > 29, text.dropFirst(10).hasPrefix("T"), text.dropFirst(28).hasPrefix(" ") {
            return String(text.dropFirst(29))
        }
        return text
    }

    static func color(for line: Substring) -> Color {
        let lower = line.lowercased()
        if lower.contains("error") { return Color(red: 1, green: 0.41, blue: 0.38) }
        if lower.contains("warning") { return Color(red: 1, green: 0.84, blue: 0.04) }
        if line.contains("##[group]") { return Color(red: 0.39, green: 0.82, blue: 1) }
        return Color(white: 0.9)
    }
}

/// The end of the log, as a row of the Build page.
struct LogBox: View {
    static let background = Color(white: 0.11)
    var log: String

    private static let lineCount = 80

    /// One text, so that it grows without its lines being laid out one by one.
    private var end: AttributedString {
        // Lines can be long commands: don't go through the whole log for a few of them.
        let lines = log.suffix(20_000).split(separator: "\n").suffix(Self.lineCount)
        return lines.reduce(into: AttributedString()) { text, line in
            if !text.characters.isEmpty { text += AttributedString("\n") }
            var part = AttributedString(String(LogView.clean(line).prefix(300)))
            part.foregroundColor = LogView.color(for: line)
            text += part
        }
    }

    var body: some View {
        ScrollView {
            Text(end)
                .font(.system(size: 11, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
        // Starts at the top, then follows the newest line.
        .defaultScrollAnchor(.top, for: .alignment)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .frame(height: 260)
        .background(Self.background)
    }
}
