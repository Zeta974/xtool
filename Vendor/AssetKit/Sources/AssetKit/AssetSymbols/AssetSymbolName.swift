/// Turns asset names into the names actool gives them in Swift and Objective-C,
/// e.g. "nav bar-background" into `navBarBackground`.
enum AssetSymbolName {
    /// The name of a color or image in Swift, or nil if nothing of the name can be used in one.
    static func value(_ name: String) -> String? {
        swift(name) { $0.lowercased() }
    }

    /// The name of a folder that provides a namespace in Swift.
    static func namespace(_ name: String) -> String? {
        swift(name, first: capitalized)
    }

    /// The name of a color or image in Objective-C, without its prefix (`ACImageName`).
    /// Takes the whole name, with its namespaces.
    static func objectiveC(_ name: String) -> String? {
        let words = words(in: name)
        if words.allSatisfy(isUppercase) {
            guard !words.isEmpty else { return nil }
            return (words.count > 1 ? "_" : "") + words.joined(separator: "_")
        }
        let result = words.map(capitalized).joined().filter(\.isASCII)
        return result.isEmpty ? nil : result
    }

    private static func swift(_ name: String, first: (String) -> String) -> String? {
        var words = words(in: name)
        // "LogoImage" is `logo`, as the type already says that it's an image.
        while words.count > 1, let last = words.last, ["image", "color"].contains(last.lowercased()) {
            words.removeLast()
        }
        guard let start = words.first else { return nil }
        // Names in capitals stay as they are.
        var result = words.allSatisfy(isUppercase)
            ? words.joined(separator: "_")
            : first(start) + words.dropFirst().map(capitalized).joined()
        if let digit = result.first, (digit.isASCII && digit.isNumber) || ["nan", "infinity"].contains(result) {
            result = "_" + result
        }
        return keywords.contains(result) ? "`\(result)`" : result
    }

    private static func capitalized(_ word: String) -> String {
        word.prefix(1).uppercased() + word.dropFirst()
    }

    /// Whether a word has only capitals and digits. Letters without case don't count as capitals.
    private static func isUppercase(_ word: String) -> Bool {
        word.allSatisfy { $0.isNumber ? $0.isASCII : $0.isUppercase }
    }

    /// Splits a name at separators, between letters and digits, and at capitals:
    /// "HTTPLogo2x" is HTTP, Logo, 2 and x.
    static func words(in name: String) -> [String] {
        var words: [String] = []
        var word: [Character] = []
        func finish() {
            if !word.isEmpty { words.append(String(word)) }
            word = []
        }
        for character in name {
            guard character.isLetter || character.isNumber else {
                finish()
                continue
            }
            if let previous = word.last {
                if previous.isNumber != character.isNumber || (character.isUppercase && previous.isLowercase) {
                    finish()
                } else if previous.isUppercase, character.isLowercase, word.count > 1 {
                    // The last capital starts the next word: "HTTPLogo".
                    word.removeLast()
                    finish()
                    word = [previous]
                }
            }
            word.append(character)
        }
        finish()
        return words
    }

    /// The keywords actool puts in backticks. It leaves others alone, even some that need them.
    private static let keywords: Set<String> = [
        "Any", "Protocol", "Self", "Type", "as", "associatedtype", "break", "case", "catch", "class", "continue",
        "default", "defer", "deinit", "do", "else", "enum", "extension", "fallthrough", "false", "fileprivate", "for",
        "func", "guard", "if", "import", "in", "init", "inout", "internal", "is", "let", "nil", "operator",
        "precedencegroup", "private", "protocol", "public", "repeat", "rethrows", "return", "self", "static",
        "struct", "subscript", "super", "switch", "throw", "throws", "true", "try", "typealias", "var", "where",
        "while",
    ]
}
