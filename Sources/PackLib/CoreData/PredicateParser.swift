import Foundation

/// Parses predicates and expressions the way `+[NSPredicate predicateWithFormat:]` does, into the
/// objects it archives.
struct PredicateParser {
    private let text: String
    private let builder: CoreDataModelCompiler.Builder
    private let tokens: [Token]
    private var position = 0

    init(text: String, builder: CoreDataModelCompiler.Builder) throws {
        self.text = text
        self.builder = builder
        tokens = try Self.tokens(of: text)
    }

    static func predicate(_ text: String, builder: CoreDataModelCompiler.Builder) throws -> ArchiveObject {
        var parser = try PredicateParser(text: text, builder: builder)
        let predicate = try parser.disjunction()
        try parser.end()
        return predicate
    }

    static func expression(_ text: String, builder: CoreDataModelCompiler.Builder) throws -> ArchiveValue {
        var parser = try PredicateParser(text: text, builder: builder)
        let expression = try parser.expression()
        try parser.end()
        return expression.value
    }

    // MARK: - Tokens

    private enum Token: Equatable {
        /// A name or keyword. `#name` is never a keyword.
        case word(String, isEscaped: Bool)
        case integer(Int64)
        case double(Double)
        case string(String)
        case symbol(String)
    }

    private static let symbols = [
        "&&", "||", "**", "<=", ">=", "==", "!=", "<>", "=<", "=>",
        "<", ">", "=", "!", "(", ")", "{", "}", "[", "]", ",", ".", ":", "+", "-", "*", "/", "$",
    ]

    private static func tokens(of text: String) throws -> [Token] {
        var tokens: [Token] = []
        var rest = Substring(text)
        while let first = rest.first {
            if first.isWhitespace {
                rest.removeFirst()
            } else if first == "\"" || first == "'" {
                tokens.append(.string(try string(from: &rest, in: text)))
            } else if first.isASCII && first.isNumber {
                tokens.append(try number(from: &rest, in: text))
            } else if first.isLetter || first == "_" || first == "@" || first == "#" {
                let isEscaped = first == "#"
                if isEscaped || first == "@" { rest.removeFirst() }
                let name = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
                guard !name.isEmpty else { throw error(text) }
                rest.removeFirst(name.count)
                tokens.append(.word((first == "@" ? "@" : "") + name, isEscaped: isEscaped))
            } else if let symbol = symbols.first(where: { rest.hasPrefix($0) }) {
                rest.removeFirst(symbol.count)
                tokens.append(.symbol(symbol))
            } else {
                throw error(text)
            }
        }
        return tokens
    }

    private static func string(from rest: inout Substring, in text: String) throws -> String {
        let quote = rest.removeFirst()
        var string = ""
        while let character = rest.popFirst() {
            if character == quote { return string }
            guard character == "\\" else {
                string.append(character)
                continue
            }
            switch rest.popFirst() {
            case let next? where next == "\\" || next == "\"" || next == "'": string.append(next)
            case "n": string.append("\n")
            case "t": string.append("\t")
            case "r": string.append("\r")
            default: throw error(text)
            }
        }
        throw error(text)
    }

    private static func number(from rest: inout Substring, in text: String) throws -> Token {
        if rest.lowercased().hasPrefix("0x") {
            let digits = rest.dropFirst(2).prefix(while: \.isHexDigit)
            guard let value = Int64(digits, radix: 16) else { throw error(text) }
            rest.removeFirst(2 + digits.count)
            return .integer(value)
        }
        func digits(_ string: Substring) -> Substring { string.prefix { $0.isASCII && $0.isNumber } }
        var length = digits(rest).count
        let afterInteger = rest.dropFirst(length)
        if afterInteger.first == ".", !digits(afterInteger.dropFirst()).isEmpty {
            length += 1 + digits(afterInteger.dropFirst()).count
        }
        let afterFraction = rest.dropFirst(length)
        if let exponent = afterFraction.first, exponent == "e" || exponent == "E" {
            let sign = afterFraction.dropFirst().first.map { $0 == "-" || $0 == "+" } == true ? 1 : 0
            let power = digits(afterFraction.dropFirst(1 + sign)).count
            if power > 0 { length += 1 + sign + power }
        }
        let literal = rest.prefix(length)
        rest.removeFirst(length)
        if let value = Int64(literal) { return .integer(value) }
        guard let value = Double(literal) else { throw error(text) }
        return .double(value)
    }

    private static func error(_ text: String) -> any Error {
        CoreDataModelCompiler.ModelError(description: "xtool can't compile the expression '\(text)' yet")
    }

    private var unsupported: any Error { Self.error(text) }

    // MARK: - Reading

    private var next: Token? { position < tokens.count ? tokens[position] : nil }

    private mutating func skip(_ symbols: String...) -> Bool {
        guard case .symbol(let symbol)? = next, symbols.contains(symbol) else { return false }
        position += 1
        return true
    }

    private mutating func skip(keyword keywords: String...) -> Bool {
        guard case .word(let word, isEscaped: false)? = next, keywords.contains(word.uppercased()) else { return false }
        position += 1
        return true
    }

    private mutating func expect(_ symbol: String) throws {
        guard skip(symbol) else { throw unsupported }
    }

    private func end() throws {
        guard next == nil else { throw unsupported }
    }

    // MARK: - Predicates

    private enum CompoundType: Int64 { case not, and, or }

    private func compound(_ type: CompoundType, _ predicates: [ArchiveObject]) -> ArchiveObject {
        ArchiveObject("NSCompoundPredicate", [
            ("NSCompoundPredicateType", .inline(int32(type.rawValue))),
            ("NSSubpredicates", .object(ArchiveObject("NSArray", [
                ("NS.objects", .references(predicates.map { .object($0) })),
            ]))),
        ])
    }

    private mutating func disjunction() throws -> ArchiveObject {
        var predicates = [try conjunction()]
        while skip("||") || skip(keyword: "OR") { predicates.append(try conjunction()) }
        return predicates.count == 1 ? predicates[0] : compound(.or, predicates)
    }

    private mutating func conjunction() throws -> ArchiveObject {
        var predicates = [try negation()]
        while skip("&&") || skip(keyword: "AND") { predicates.append(try negation()) }
        return predicates.count == 1 ? predicates[0] : compound(.and, predicates)
    }

    private mutating func negation() throws -> ArchiveObject {
        if skip("!") || skip(keyword: "NOT") { return compound(.not, [try negation()]) }
        if next == .symbol("(") {
            // This is either a predicate or the start of an expression.
            let start = position
            position += 1
            if let predicate = try? disjunction(), skip(")") { return predicate }
            position = start
        }
        return try comparison()
    }

    private mutating func comparison() throws -> ArchiveObject {
        if skip(keyword: "TRUEPREDICATE") { return ArchiveObject("NSTruePredicate") }
        if skip(keyword: "FALSEPREDICATE") { return ArchiveObject("NSFalsePredicate") }
        if skip(keyword: "NONE") { return compound(.not, [try comparison(modifier: 2)]) }
        if skip(keyword: "ANY", "SOME") { return try comparison(modifier: 2) }
        if skip(keyword: "ALL") { return try comparison(modifier: 1) }
        return try comparison(modifier: 0)
    }

    /// `modifier` is an `NSComparisonPredicate.Modifier` raw value.
    private mutating func comparison(modifier: Int64) throws -> ArchiveObject {
        let left = try expression()
        let type = try comparisonOperator()
        let options = try comparisonOptions()
        let right = try expression()
        return ArchiveObject("NSComparisonPredicate", [
            ("NSLeftExpression", left.value),
            ("NSRightExpression", right.value),
            ("NSPredicateOperator", .object(operatorObject(type, modifier: modifier, options: options))),
        ])
    }

    /// An `NSComparisonPredicate.Operator` raw value.
    private mutating func comparisonOperator() throws -> Int64 {
        let symbols: [String: Int64] = [
            "<": 0, "<=": 1, "=<": 1, ">": 2, ">=": 3, "=>": 3, "=": 4, "==": 4, "!=": 5, "<>": 5,
        ]
        let keywords: [String: Int64] = [
            "MATCHES": 6, "LIKE": 7, "BEGINSWITH": 8, "ENDSWITH": 9, "IN": 10, "CONTAINS": 99, "BETWEEN": 100,
        ]
        let type: Int64? = switch next {
        case .symbol(let symbol): symbols[symbol]
        case .word(let word, isEscaped: false): keywords[word.uppercased()]
        default: nil
        }
        guard let type else { throw unsupported }
        position += 1
        return type
    }

    /// `[cd]`, as an `NSComparisonPredicate.Options` raw value.
    private mutating func comparisonOptions() throws -> Int64 {
        guard skip("[") else { return 0 }
        guard case .word(let word, isEscaped: false)? = next else { throw unsupported }
        position += 1
        var options: Int64 = 0
        for letter in word.lowercased() {
            switch letter {
            case "c": options |= 1
            case "d": options |= 2
            case "n": options |= 4
            default: throw unsupported
            }
        }
        try expect("]")
        return options
    }

    private func operatorObject(_ type: Int64, modifier: Int64, options: Int64) -> ArchiveObject {
        var fields: [(key: String, value: ArchiveValue)] = [
            ("NSOperatorType", .inline(int32(type))),
            ("NSModifier", .inline(int32(modifier))),
        ]
        let className: String
        switch type {
        case 4, 5:
            className = "NSEqualityPredicateOperator"
            fields += [("NSNegate", .inline(.bool(type == 5))), ("NSOptions", .inline(int32(options)))]
        case 6, 7:
            className = type == 6 ? "NSMatchingPredicateOperator" : "NSLikePredicateOperator"
            fields.append(("NSFlags", .inline(int32(options))))
        case 8, 9:
            className = "NSSubstringPredicateOperator"
            fields += [("NSFlags", .inline(int32(options))), ("NSPosition", .inline(int32(type == 8 ? 0 : 1)))]
        case 10, 99:
            className = "NSInPredicateOperator"
            fields.append(("NSFlags", .inline(int32(options))))
        case 100:
            className = "NSBetweenPredicateOperator"
        default:
            className = "NSComparisonPredicateOperator"
            fields += [("NSVariant", .inline(int32(type))), ("NSOptions", .inline(int32(options)))]
        }
        return ArchiveObject(className, fields)
    }

    // MARK: - Expressions

    /// An expression, and what the parser needs to know to extend or negate it.
    private struct Expression {
        enum Kind {
            /// `self`.
            case object
            /// A key path that starts at `self`.
            case keyPath(String)
            case number(ArchiveNumber)
            case other
        }

        var value: ArchiveValue
        var kind = Kind.other
    }

    private mutating func expression() throws -> Expression {
        var left = try product()
        while true {
            if skip("+") {
                left = operation("add:to:", left, try product())
            } else if skip("-") {
                left = operation("from:subtract:", left, try product())
            } else {
                return left
            }
        }
    }

    private mutating func product() throws -> Expression {
        var left = try power()
        while true {
            if skip("*") {
                left = operation("multiply:by:", left, try power())
            } else if skip("/") {
                left = operation("divide:by:", left, try power())
            } else {
                return left
            }
        }
    }

    private mutating func power() throws -> Expression {
        var left = try unary()
        while skip("**") { left = operation("raise:toPower:", left, try unary()) }
        return left
    }

    private func operation(_ selector: String, _ left: Expression, _ right: Expression) -> Expression {
        Expression(value: builder.function(selector, [left.value, right.value], array: "NSArray"))
    }

    private mutating func unary() throws -> Expression {
        guard skip("-") else { return try postfix() }
        let operand = try unary()
        switch operand.kind {
        case .number(.longLong(let value)): return number(.longLong(-value))
        case .number(.double(let value)): return number(.double(-value))
        default: return operation("from:subtract:", number(.integer(0)), operand)
        }
    }

    private func number(_ number: ArchiveNumber) -> Expression {
        Expression(value: builder.constant(number), kind: .number(number))
    }

    /// A value with the key path after it.
    private mutating func postfix() throws -> Expression {
        let base = try primary()
        var path: [String] = []
        while skip(".") {
            guard case .word(let word, _)? = next else { throw unsupported }
            position += 1
            path.append(word)
        }
        if path.isEmpty { return base }
        switch base.kind {
        case .object:
            return keyPath(path.joined(separator: "."))
        case .keyPath(let start):
            return keyPath(([start] + path).joined(separator: "."))
        default:
            let value = builder.keyPath(value: name(path.joined(separator: ".")), operand: base.value, function: true)
            return Expression(value: value)
        }
    }

    private func keyPath(_ path: String) -> Expression {
        Expression(value: builder.keyPath(value: name(path)), kind: .keyPath(path))
    }

    private mutating func primary() throws -> Expression {
        guard let token = next else { throw unsupported }
        position += 1
        switch token {
        case .integer(let value):
            return number(.longLong(value))
        case .double(let value):
            return number(.double(value))
        case .string(let string):
            return Expression(value: builder.constant(value: name(string)))
        case .symbol("("):
            let inner = try expression()
            try expect(")")
            return inner
        case .symbol("{"):
            return Expression(value: try aggregate())
        case .symbol("$"):
            guard case .word(let variable, _)? = next else { throw unsupported }
            position += 1
            return Expression(value: builder.variable(value: name(variable)))
        case .word(let word, let isEscaped):
            return try name(word, isEscaped: isEscaped)
        case .symbol:
            throw unsupported
        }
    }

    /// What starts with a word: a keyword, a function call or a key.
    private mutating func name(_ word: String, isEscaped: Bool) throws -> Expression {
        if !isEscaped, let expression = try keyword(word) { return expression }
        if next == .symbol("("), tokens.dropFirst(position + 1).first == .symbol(")"), word == "now" {
            position += 2
            return Expression(value: builder.function("now", []))
        }
        if skip(":") {
            try expect("(")
            let argument = try expression()
            // Functions with several arguments have other names than `name:`.
            try expect(")")
            return Expression(value: builder.function(word + ":", [argument.value]))
        }
        guard next != .symbol("(") else { throw unsupported }
        return keyPath(word)
    }

    private mutating func keyword(_ word: String) throws -> Expression? {
        switch word.uppercased() {
        case "SELF": return Expression(value: .object(builder.selfExpression), kind: .object)
        case "NIL", "NULL": return Expression(value: builder.nilConstant)
        case "YES", "TRUE": return Expression(value: builder.constant(.bool(true)))
        case "NO", "FALSE": return Expression(value: builder.constant(.bool(false)))
        case "SUBQUERY": return Expression(value: try subquery())
        case "CAST": return Expression(value: try cast())
        case "AND", "OR", "NOT", "IN", "BETWEEN", "CONTAINS", "BEGINSWITH", "ENDSWITH", "LIKE", "MATCHES", "ANY",
             "SOME", "ALL", "NONE", "FUNCTION", "TERNARY", "UNION", "INTERSECT", "MINUS", "TRUEPREDICATE",
             "FALSEPREDICATE", "FIRST", "LAST", "SIZE", "ANYKEY", "ASSIGN":
            throw unsupported
        default: return nil
        }
    }

    /// The elements of `{1, 2}`.
    private mutating func aggregate() throws -> ArchiveValue {
        var elements: [ArchiveValue] = []
        if !skip("}") {
            repeat { elements.append(try expression().value) } while skip(",")
            try expect("}")
        }
        return .object(ArchiveObject("NSAggregateExpression", [
            ("NSCollection", .object(ArchiveObject("NSMutableArray", [("NS.objects", .references(elements))]))),
            ("NSExpressionType", .inline(int32(14))),
        ]))
    }

    /// `SUBQUERY(collection, $variable, predicate)`.
    private mutating func subquery() throws -> ArchiveValue {
        try expect("(")
        let collection = try expression().value
        try expect(",")
        try expect("$")
        guard case .word(let variable, _)? = next else { throw unsupported }
        position += 1
        try expect(",")
        let predicate = try disjunction()
        try expect(")")
        return .object(ArchiveObject("NSSubqueryExpression", [
            ("NSExpression", collection),
            ("NSVariable", name(variable)),
            ("NSSubpredicate", .object(predicate)),
            ("NSExpressionType", .inline(int32(13))),
        ]))
    }

    /// `CAST(seconds, "NSDate")`, which becomes a date right away.
    private mutating func cast() throws -> ArchiveValue {
        try expect("(")
        let operand = try expression()
        try expect(",")
        guard next == .string("NSDate") else { throw unsupported }
        position += 1
        try expect(")")
        let seconds: Double
        switch operand.kind {
        case .number(.longLong(let value)): seconds = Double(value)
        case .number(.double(let value)): seconds = value
        default: throw unsupported
        }
        return builder.constant(value: .object(ArchiveObject("NSDate", [("NS.time", .inline(.real(seconds)))])))
    }

    /// A string the parser made. It's a new object each time, unless it fits in a tagged pointer.
    private func name(_ string: String) -> ArchiveValue {
        Self.isTagged(string) ? .string(string) : .freshString(string)
    }

    /// Whether Foundation stores a string in the pointer itself: strings of up to 7 ASCII characters,
    /// up to 9 of its 64 most common characters, or up to 11 of the most common 32.
    private static func isTagged(_ string: String) -> Bool {
        let common = "eilotrm.apdnsIc ufkMShjTRxgC4013bDNvwyUL2O856P-B79AFKEWV_zGJ/HYX"
        guard string.utf8.allSatisfy({ $0 < 128 }) else { return false }
        switch string.utf8.count {
        case 1...7: return true
        case 8...9: return string.allSatisfy { common.contains($0) }
        case 10...11: return string.allSatisfy { common.prefix(32).contains($0) }
        default: return false
        }
    }
}
