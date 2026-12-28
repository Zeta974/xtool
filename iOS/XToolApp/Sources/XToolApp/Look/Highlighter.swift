import Foundation

/// One line of a file, in parts that each have one color.
struct CodeLine: Identifiable, Hashable, Sendable {
    enum Kind: Sendable { case plain, comment, keyword, string, constant, type, function, tag }

    struct Part: Hashable, Sendable {
        var text: String
        var kind: Kind
    }

    var id: Int
    /// Nil for the rest of a line that was cut because it's very long
    var number: Int?
    /// The columns of white space in front, which the parts don't have
    var indent: Int
    var parts: [Part]

    var text: String { String(repeating: " ", count: indent) + parts.map(\.text).joined() }
}

/// Finds the comments, strings and so on in source code. It only knows what most languages have in
/// common, which is enough for colors.
struct Highlighter {
    private struct Language {
        var lineComments: [String] = []
        var blockComment: (start: String, end: String)?
        var quotes: Set<Character> = []
        /// `"""` starts a text of several lines.
        var hasLongStrings = false
        var keywords: Set<String> = []
        /// Names that start with a capital letter are types.
        var hasTypes = false
        var hasFunctions = false
        /// What's in front of a colon is a key.
        var hasKeys = false
        var isMarkup = false
    }

    private enum State { case code, comment, longString, tag }

    private let language: Language
    private var state = State.code

    /// Longer lines, e.g. of minified files, are cut: one text of that size takes too long to lay out.
    private static let longestLine = 1000

    static func lines(of text: String, fileName: String) -> [CodeLine] {
        var highlighter = Highlighter(language: language(for: fileName))
        var result: [CodeLine] = []
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        if lines.count > 1, lines.last?.isEmpty == true { lines.removeLast() }
        for (index, line) in lines.enumerated() {
            let content = line.drop { $0 == " " || $0 == "\t" }
            let indent = line[..<content.startIndex].reduce(0) { $1 == "\t" ? ($0 / 4 + 1) * 4 : $0 + 1 }
            for (piece, parts) in cut(highlighter.parts(of: Array(content))).enumerated() {
                result.append(CodeLine(
                    id: result.count, number: piece == 0 ? index + 1 : nil, indent: indent, parts: parts
                ))
            }
        }
        return result
    }

    /// Pieces of at most `longestLine` characters, at least one.
    private static func cut(_ parts: [CodeLine.Part]) -> [[CodeLine.Part]] {
        var pieces: [[CodeLine.Part]] = [[]]
        var room = longestLine
        for part in parts {
            var rest = part.text[...]
            while !rest.isEmpty {
                if room == 0 {
                    pieces.append([])
                    room = longestLine
                }
                let text = rest.prefix(room)
                rest = rest.dropFirst(room)
                room -= text.count
                pieces[pieces.count - 1].append(.init(text: String(text), kind: part.kind))
            }
        }
        return pieces
    }

    private mutating func parts(of line: [Character]) -> [CodeLine.Part] {
        var parts: [CodeLine.Part] = []
        var index = 0
        func add(_ end: Int, _ kind: CodeLine.Kind) {
            guard end > index else { return }
            let text = String(line[index..<end])
            if parts.last?.kind == kind { parts[parts.count - 1].text += text } else { parts.append(.init(text: text, kind: kind)) }
            index = end
        }
        while index < line.count {
            switch state {
            case .comment:
                let mark = Array(language.blockComment?.end ?? "")
                let end = Self.end(of: mark, in: line, from: index)
                add(end ?? line.count, .comment)
                if end != nil { state = .code }
            case .longString:
                let end = Self.end(of: ["\"", "\"", "\""], in: line, from: index)
                add(end ?? line.count, .string)
                if end != nil { state = .code }
            case .tag:
                let (end, kind) = nextInTag(line, from: index)
                add(end, kind)
            case .code:
                let (end, kind) = next(line, from: index)
                add(end, kind)
            }
        }
        return parts
    }

    /// Where the next part of the code ends, and what it is.
    private mutating func next(_ line: [Character], from start: Int) -> (Int, CodeLine.Kind) {
        if let block = language.blockComment, Self.has(Array(block.start), in: line, at: start) {
            state = .comment
            return (start + block.start.count, .comment)
        }
        // "#" is only a comment after a space: not in "$#" or a link.
        if language.lineComments.contains(where: { Self.has(Array($0), in: line, at: start) }),
           start == 0 || line[start] != "#" || line[start - 1].isWhitespace {
            return (line.count, .comment)
        }
        let character = line[start]
        if language.isMarkup {
            guard character == "<" else {
                return (line[start...].firstIndex(of: "<") ?? line.count, .plain)
            }
            state = .tag
            return (line[(start + 1)...].firstIndex { !$0.isLetter && !"/?!".contains($0) } ?? line.count, .tag)
        }
        if language.hasLongStrings, Self.has(["\"", "\"", "\""], in: line, at: start) {
            state = .longString
            return (start + 3, .string)
        }
        if language.quotes.contains(character) {
            let end = Self.endOfString(line, from: start)
            return (end, language.hasKeys && Self.isKey(line, end: end) ? .tag : .string)
        }
        if character.isNumber {
            return (line[start...].firstIndex { !$0.isLetter && !$0.isNumber && $0 != "." && $0 != "_" } ?? line.count, .constant)
        }
        guard character.isLetter || "_@#".contains(character) else { return (start + 1, .plain) }
        let end = line[(start + 1)...].firstIndex {
            !$0.isLetter && !$0.isNumber && $0 != "_" && !(language.hasKeys && $0 == "-")
        } ?? line.count
        return (end, kind(of: String(line[start..<end]), in: line, end: end))
    }

    private func kind(of word: String, in line: [Character], end: Int) -> CodeLine.Kind {
        if language.hasKeys, Self.isKey(line, end: end) { return .tag }
        if ["true", "false", "nil", "null", "NULL", "YES", "NO", "None", "True", "False"].contains(word) { return .constant }
        if language.keywords.contains(word) || (word.count > 1 && "@#".contains(word.prefix(1))) { return .keyword }
        if language.hasTypes, word.first?.isUppercase == true { return .type }
        if language.hasFunctions, end < line.count, line[end] == "(" { return .function }
        return .plain
    }

    private mutating func nextInTag(_ line: [Character], from start: Int) -> (Int, CodeLine.Kind) {
        switch line[start] {
        case ">":
            state = .code
            return (start + 1, .tag)
        case "/", "?": return (start + 1, .tag)
        case "\"", "'": return (Self.endOfString(line, from: start), .string)
        case let character where character.isLetter:
            return (line[start...].firstIndex { "=>/? ".contains($0) } ?? line.count, .constant)
        default: return (start + 1, .plain)
        }
    }

    private static func has(_ mark: [Character], in line: [Character], at index: Int) -> Bool {
        line[index...].starts(with: mark)
    }

    private static func end(of mark: [Character], in line: [Character], from start: Int) -> Int? {
        guard !mark.isEmpty else { return nil }
        return (start..<line.count).first { has(mark, in: line, at: $0) }.map { $0 + mark.count }
    }

    private static func endOfString(_ line: [Character], from start: Int) -> Int {
        var index = start + 1
        while index < line.count, line[index] != line[start] { index += line[index] == "\\" ? 2 : 1 }
        return min(index + 1, line.count)
    }

    private static func isKey(_ line: [Character], end: Int) -> Bool {
        guard let colon = line[end...].firstIndex(where: { !$0.isWhitespace }), line[colon] == ":" else { return false }
        return colon + 1 == line.count || line[colon + 1].isWhitespace || line[end - 1] == "\""
    }
}

// MARK: - Languages

extension Highlighter {
    private init(language: Language) { self.language = language }

    private static func language(for fileName: String) -> Language {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "swift":
            Language(
                lineComments: ["//"], blockComment: ("/*", "*/"), quotes: ["\""], hasLongStrings: true,
                keywords: swift, hasTypes: true, hasFunctions: true
            )
        case "c", "h", "m", "mm", "cc", "cpp", "hpp", "metal", "js", "ts", "jsx", "tsx", "java", "kt", "go", "rs", "cs":
            Language(
                lineComments: ["//"], blockComment: ("/*", "*/"), quotes: ["\"", "'", "`"],
                keywords: cFamily, hasTypes: true, hasFunctions: true
            )
        case "css", "scss": Language(blockComment: ("/*", "*/"), quotes: ["\"", "'"], hasKeys: true)
        case "py": Language(
            lineComments: ["#"], quotes: ["\"", "'"], hasLongStrings: true, keywords: scripts,
            hasTypes: true, hasFunctions: true
        )
        case "sh", "bash", "zsh", "rb", "podfile", "gemfile":
            Language(lineComments: ["#"], quotes: ["\"", "'"], keywords: scripts)
        case "json", "resolved", "xcstrings": Language(quotes: ["\""], hasKeys: true)
        case "yml", "yaml", "toml": Language(lineComments: ["#"], quotes: ["\"", "'"], hasKeys: true)
        case "xcconfig", "strings", "pbxproj", "modulemap":
            Language(lineComments: ["//"], blockComment: ("/*", "*/"), quotes: ["\""])
        case "plist", "xml", "html", "svg", "storyboard", "xib", "entitlements", "xcscheme", "xcworkspacedata":
            Language(blockComment: ("<!--", "-->"), isMarkup: true)
        default: Language()
        }
    }

    private static func words(_ list: String) -> Set<String> { Set(list.split(separator: " ").map(String.init)) }

    private static let swift = words("""
    actor any as associatedtype async await borrowing break case catch class consuming continue convenience default \
    defer deinit do else enum extension fallthrough fileprivate final for func get guard if import in indirect init \
    inout internal is isolated lazy let macro mutating nonisolated nonmutating open operator optional override \
    package private protocol public repeat required rethrows return self Self sending set some static struct \
    subscript super switch throw throws try typealias unowned var weak where while willSet didSet
    """)

    private static let cFamily = words("""
    abstract as async auto await bool break case catch char class const constexpr continue default defer delete do \
    double else enum export extends extern final finally float fn for from func function goto if impl implements \
    import in inline instanceof int interface let long match mod mut namespace new nonatomic nullable operator \
    package private protected pub public readonly register return self short signed sizeof static strong struct \
    super switch template this throw try type typedef typename typeof uint union unsigned use using val var virtual \
    void volatile weak when while yield device constant thread threadgroup kernel vertex fragment
    """)

    private static let scripts = words("""
    and as assert async await begin break case class continue def del do done elif else end ensure esac except \
    export fi finally for from function global if import in is lambda local module not or pass raise require rescue \
    return self set source then try unless until when while with yield
    """)
}
