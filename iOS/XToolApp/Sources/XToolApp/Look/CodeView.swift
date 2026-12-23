import SwiftUI

/// Text such as code, with line numbers and colors. Long lines wrap, below where they start, so it only
/// scrolls up and down.
struct CodeView: View {
    var text: String
    /// Says which language it is
    var fileName: String
    var hasNumbers = true

    @State private var lines: [CodeLine] = []
    @AppStorage(CodeSize.key) private var size = CodeSize.standard

    /// A monospaced character is 0.6 of its height wide.
    private var column: CGFloat { size * 0.6 }
    private var numberWidth: CGFloat { CGFloat(String(lines.last { $0.number != nil }?.number ?? 1).count) * column }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 3) {
                ForEach(lines) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        if hasNumbers {
                            Text(verbatim: line.number.map { String($0) } ?? "")
                                .foregroundStyle(Primer.muted.opacity(0.7))
                                .frame(width: numberWidth, alignment: .trailing)
                                .accessibilityHidden(true)
                        }
                        Text(Self.colored(line))
                            // Deep code would have no room left on a phone.
                            .padding(.leading, CGFloat(min(line.indent, 16)) * column)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
            }
            .font(.system(size: size, design: .monospaced))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .overlay { if lines.isEmpty { ProgressView() } }
        .task(id: text) { lines = await Self.lines(of: text, fileName: fileName) }
    }

    @concurrent
    private nonisolated static func lines(of text: String, fileName: String) async -> [CodeLine] {
        Highlighter.lines(of: text, fileName: fileName)
    }

    private static func colored(_ line: CodeLine) -> AttributedString {
        guard !line.parts.isEmpty else { return AttributedString(" ") }
        return line.parts.reduce(into: AttributedString()) { text, part in
            var piece = AttributedString(part.text)
            piece.foregroundColor = part.kind.color
            text += piece
        }
    }
}

extension CodeLine.Kind {
    fileprivate var color: Color {
        switch self {
        case .plain: .primary
        case .comment: Primer.codeComment
        case .keyword: Primer.codeKeyword
        case .string: Primer.codeString
        case .constant: Primer.codeConstant
        case .type: Primer.codeType
        case .function: Primer.codeFunction
        case .tag: Primer.codeTag
        }
    }
}

enum CodeSize {
    static let key = "code.size"
    static let standard = 12.0
    static let range = 8.0...20.0
}

/// Copies or shares the text, and sets its size.
struct CodeMenu: View {
    var text: String
    var name: String
    @AppStorage(CodeSize.key) private var size = CodeSize.standard

    var body: some View {
        Menu {
            ControlGroup {
                Button("Smaller", systemImage: "textformat.size.smaller") { size = max(size - 1, CodeSize.range.lowerBound) }
                Button("Larger", systemImage: "textformat.size.larger") { size = min(size + 1, CodeSize.range.upperBound) }
            }
            .menuActionDismissBehavior(.disabled)
            Button("Copy all", octicon: .copy) { UIPasteboard.general.string = text }
            ShareLink(item: text, preview: SharePreview(name)) {
                Label("Share", octicon: .share)
            }
        } label: {
            Label("More", octicon: .kebabHorizontal)
        }
    }
}

/// A line of a log. Long ones, like a compiler's command, show their start; a tap shows the rest.
struct LogLine: View {
    var text: String
    var color: Color
    /// Shows all of it from the start, e.g. for an error
    var isWhole = false
    @State private var isOpen = false

    var body: some View {
        Text(text)
            .lineLimit(isWhole || isOpen ? nil : 3)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture { isOpen.toggle() }
            .contextMenu {
                Button("Copy", octicon: .copy) { UIPasteboard.general.string = text }
            }
    }
}
