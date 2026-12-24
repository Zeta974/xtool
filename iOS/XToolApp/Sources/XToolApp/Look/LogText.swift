import SwiftUI

/// A line of a log.
struct LogEntry: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable { case plain, success, warning, error }

    /// Where a line of the debugger's log comes from
    enum Channel: Hashable, Sendable { case debugger, app, system, network }

    var id: Int
    /// When it was logged, e.g. "19:41:02"
    var time: String
    /// What logged it: a process, or what's being built
    var source = ""
    var text: String
    var kind: Kind = .plain
    var channel: Channel = .debugger
    /// The process and its library that logged it, if the device said so
    var pid: Int?
    var library = ""
    /// As the device sent it
    var original: String?

    /// For sharing and copying
    var line: String {
        original ?? [time, source, text].filter { !$0.isEmpty }.joined(separator: " ")
    }

    func contains(_ query: String) -> Bool {
        text.localizedCaseInsensitiveContains(query) || source.localizedCaseInsensitiveContains(query)
    }
}

extension LogEntry {
    /// - Parameter date: Shown in the time zone of the person
    static func time(of date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }

    /// Reads a line such as "Dec 23 19:41:02 Goats-iPhone MyApp(UIKitCore)[312] <Notice>: Hello".
    init(id: Int, syslog line: String) {
        self.init(id: id, time: "", text: line)
        let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
        guard parts.count == 5, parts[0].count == 3, parts[2].count >= 8, parts[2].dropFirst(2).first == ":",
              let level = parts[4].range(of: " <"), let end = parts[4].range(of: ">: ", range: level.upperBound..<parts[4].endIndex)
        else { return }
        time = String(parts[2].prefix(8))
        let sender = parts[4][..<level.lowerBound]
        source = String(sender.prefix { $0 != "[" && $0 != "(" })
        library = String(sender.dropFirst(source.count).drop { $0 == "(" }.prefix { $0 != ")" && $0 != "[" })
        pid = sender.lastIndex(of: "[").flatMap { Int(sender[sender.index(after: $0)...].prefix { $0 != "]" }) }
        text = String(parts[4][end.upperBound...])
        original = line
        kind = switch parts[4][level.upperBound..<end.lowerBound] {
        case "Error", "Fault", "Critical", "Alert", "Emergency": .error
        case "Warning": .warning
        default: .plain
        }
    }

    /// Finds the kind of a compiler's line, e.g. "App.swift:3:1: error: …"
    static func kind(of text: String) -> Kind {
        if text.contains("error:") { return .error }
        if text.contains("warning:") { return .warning }
        if text.hasSuffix("Build completed.") { return .success }
        return .plain
    }
}

/// Colors for logs, always on a dark background: see `logBackground()`.
enum LogText {
    /// The time in gray, the source in a color of its own, then the text.
    static func colored(_ entry: LogEntry, limit: Int = 4000) -> AttributedString {
        var result = AttributedString()
        if !entry.time.isEmpty { result += piece(entry.time + " ", Primer.muted) }
        if !entry.source.isEmpty { result += piece(entry.source + " ", color(of: entry.source)) }
        let text = entry.text.prefix(limit)
        switch entry.kind {
        case .error: result += piece(text, Primer.danger)
        case .warning: result += piece(text, Primer.attention)
        case .success: result += piece(text, Primer.success)
        case .plain: for (part, kind) in parts(of: text) { result += piece(part, color(of: kind)) }
        }
        return result
    }

    enum Part { case plain, string, number, path, option }

    /// Splits a line into words, and says which are numbers, paths, options, or in quotes.
    static func parts(of text: Substring) -> [(Substring, Part)] {
        var result: [(Substring, Part)] = []
        var plain = text.startIndex
        var index = text.startIndex
        func add(_ range: Range<Substring.Index>, _ part: Part) {
            if plain < range.lowerBound { result.append((text[plain..<range.lowerBound], .plain)) }
            result.append((text[range], part))
            plain = range.upperBound
        }
        while index < text.endIndex {
            let character = text[index]
            if character == "\"", let end = text[text.index(after: index)...].firstIndex(of: "\"") {
                let next = text.index(after: end)
                add(index..<next, .string)
                index = next
                continue
            }
            let end = text[index...].firstIndex { $0.isWhitespace || "\"',;()[]{}<>=".contains($0) } ?? text.endIndex
            guard end > index else {
                index = text.index(after: index)
                continue
            }
            if let part = part(of: text[index..<end]) { add(index..<end, part) }
            index = end
        }
        if plain < text.endIndex { result.append((text[plain...], .plain)) }
        return result
    }

    private static func part(of word: Substring) -> Part? {
        let isNumber = word.first?.isNumber == true && word.allSatisfy { $0.isHexDigit || ".:%x-".contains($0) }
        if isNumber { return .number }
        if word.count > 1, word.contains("/") { return .path }
        if word.count > 1, word.first == "-", word.dropFirst().first?.isNumber == false { return .option }
        return ["true", "false", "YES", "NO", "nil", "(null)"].contains(word) ? .number : nil
    }

    private static func piece(_ text: some StringProtocol, _ color: Color) -> AttributedString {
        var piece = AttributedString(String(text))
        piece.foregroundColor = color
        return piece
    }

    private static func color(of part: Part) -> Color {
        switch part {
        case .plain: .primary
        case .string: Primer.codeString
        case .number: Primer.codeConstant
        case .path: Primer.codeTag
        case .option: Primer.codeType
        }
    }

    /// The same color each time, so that lines of one process are easy to spot.
    private static func color(of source: String) -> Color {
        let colors = [Primer.codeFunction, Primer.codeConstant, Primer.codeTag, Primer.codeType]
        return colors[source.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF } % colors.count]
    }
}

/// A line of a log. Long ones, like a compiler's command, show their start; a tap shows the rest.
struct LogLine: View {
    var entry: LogEntry
    @State private var isOpen = false

    var body: some View {
        Text(LogText.colored(entry))
            .lineLimit(entry.kind == .error || isOpen ? nil : 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture { isOpen.toggle() }
            .contextMenu {
                Button("Copy", octicon: .copy) { UIPasteboard.general.string = entry.line }
            }
    }
}

extension View {
    /// The dark box that logs are in, whatever the app's appearance.
    func logBackground() -> some View {
        background(LogBox.background).environment(\.colorScheme, .dark)
    }
}

/// The end of the log, as a row of the Build page.
struct LogBox: View {
    static let background = Color(white: 0.11)
    var entries: [LogEntry]

    /// One text, so that it grows without its lines being laid out one by one.
    private var end: AttributedString {
        entries.suffix(80).reduce(into: AttributedString()) { text, entry in
            if !text.characters.isEmpty { text += AttributedString("\n") }
            // Lines can be long commands.
            text += LogText.colored(entry, limit: 300)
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
        .logBackground()
    }
}
