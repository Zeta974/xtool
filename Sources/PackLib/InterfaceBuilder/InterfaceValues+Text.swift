import Foundation

/// Text fields, text views and search bars.
extension InterfaceValues {
    // MARK: UITextField

    // One branch per archived key, in UITextField's order.
    // swiftlint:disable:next cyclomatic_complexity
    func textField(_ reader: ElementReader) throws -> Values {
        // Fields for styled text start without any style.
        let isStyled = try reader.bool("allowsEditingTextAttributes", default: false)
        var font = try reader.child("fontDescription", key: "fontDescription").map { try FontValue($0) } ?? .system(size: 17)
        if isStyled { font = .system(size: 17) }
        var values: Values = []
        if try reader.bool("adjustsFontForContentSizeCategory", default: false) {
            values.append(("UIAdjustsFontForContentSizeCategory", .bool(true)))
        }
        values.append(("UIFont", factory.font(font)))
        if let placeholder = textFieldText(reader, "placeholder") { values.append(("UIPlaceholder", placeholder)) }
        var alignment = try reader.value("textAlignment", in: Self.textAlignments, default: 0)
        if isStyled { alignment = 4 }
        values.append(("UITextAlignment", .integer(Int64(alignment))))
        if let text = textFieldText(reader, "text", isMutable: true), !isStyled { values.append(("UIText", text)) }
        // ibtool drops a text field's styled text.
        _ = reader.child("attributedString", key: "attributedText")
        let color = try color(reader, "textColor", as: "UITextColor")
        reader.all("nil")
        values += color.isEmpty || isStyled ? [("UITextColor", factory.color(.label))] : color
        if let image = try image(reader, "background", catalog: "backgroundCatalog") {
            values.append(("UITextFieldBackground", image))
        }
        if let image = try image(reader, "disabledBackground", catalog: "disabledBackgroundCatalog") {
            values.append(("UITextFieldDisabledBackground", image))
        }
        let border = try reader.value("borderStyle", in: ["none": 0, "line": 1, "bezel": 2, "roundedRect": 3], default: 0)
        if border != 0 { values.append(("UIBorderStyle", .integer(Int64(border)))) }
        if try reader.bool("clearsOnBeginEditing", default: false) { values.append(("UIClearsOnBeginEditing", .bool(true))) }
        if try reader.bool("adjustsFontSizeToFit", default: true) { values.append(("UIAdjustsFontSizeToFit", .bool(true))) }
        if isStyled { values.append(("UIAllowsEditingTextAttributes", .bool(true))) }
        if let size = try reader.number("minimumFontSize"), size != 0 { values.append(("UIMinimumFontSize", .float(Float(size)))) }
        let clear = try reader.value(
            "clearButtonMode", in: ["never": 0, "whileEditing": 1, "unlessEditing": 2, "always": 3], default: 0
        )
        if clear != 0 { values.append(("UIClearButtonMode", .integer(Int64(clear)))) }
        values.append(("UIClearButtonOffset", NibObjectFactory.geometry(3, 1)))
        values += try textInputTraits(reader)
        values.append(("UIDisableTextColorUpdateOnTraitCollectionChange", .bool(!isStyled)))
        if border == 3 || reader.element.attributes["background"] != nil {
            values.append(("UIRoundedRectBackgroundCornerRadius", .double(0)))
        }
        return values
    }

    static let textAlignments = ["left": 0, "center": 1, "right": 2, "justified": 3, "natural": 4]

    private static let keyboardTypes = [
        "default": 0, "alphabet": 1, "ASCIICapable": 1, "numbersAndPunctuation": 2, "URL": 3, "numberPad": 4, "phonePad": 5,
        "namePhonePad": 6, "emailAddress": 7, "decimalPad": 8, "twitter": 9, "webSearch": 10, "ASCIICapableNumberPad": 11,
    ]
    private static let returnKeyTypes = [
        "default": 0, "go": 1, "google": 2, "join": 3, "next": 4, "route": 5, "search": 6, "send": 7, "yahoo": 8, "done": 9,
        "emergencyCall": 10, "continue": 11,
    ]
    private static let toggles = ["default": 0, "no": 1, "yes": 2]

    /// `UITextInputTraits`. Search bars always archive some of them.
    func textInputTraits(_ parent: ElementReader, isSearchBar: Bool = false) throws -> Values {
        let element = parent.child("textInputTraits", key: "textInputTraits")
            ?? Element(name: "textInputTraits", attributes: [:], children: [])
        let reader = ElementReader(element)
        var values: Values = []
        func append(_ key: String, _ value: Int, unless standard: Int = 0) {
            if value != standard { values.append((key, .integer(Int64(value)))) }
        }
        let isSecure = try reader.bool("secureTextEntry", default: false)
        let capitalization = try reader.value(
            "autocapitalizationType", in: ["none": 0, "words": 1, "sentences": 2, "allCharacters": 3], default: 0
        )
        let isTextView = parent.element.name == "textView"
        append("UIAutocapitalizationType", isSecure ? 0 : capitalization, unless: isTextView ? 2 : 0)
        let correction = try reader.value("autocorrectionType", in: Self.toggles, default: isSecure ? 1 : 0)
        let spelling = try reader.value("spellCheckingType", in: Self.toggles, default: 0)
        let appearance = try reader.value("keyboardAppearance", in: ["default": 0, "alert": 1, "light": 2], default: 0)
        let keyboard = try reader.value("keyboardType", in: Self.keyboardTypes, default: 0)
        // Every class has its own order.
        if isSearchBar { append("UIKeyboardType", keyboard) } else { append("UIAutocorrectionType", correction) }
        append("UISpellCheckingType", spelling)
        if isSearchBar { append("UIAutocorrectionType", correction) }
        if isTextView { append("UIKeyboardType", keyboard) }
        append("UIKeyboardAppearance", appearance)
        if !isTextView, !isSearchBar { append("UIKeyboardType", keyboard) }
        let standardKey = isSearchBar && parent.element.attributes["searchBarStyle"] != "minimal" ? 6 : 0
        let returnKey = try reader.value("returnKeyType", in: Self.returnKeyTypes, default: standardKey)
        append("UIReturnKeyType", returnKey, unless: standardKey)
        let enablesReturn = try reader.bool("enablesReturnKeyAutomatically", default: false)
        if enablesReturn || isSearchBar { values.append(("UIEnablesReturnKeyAutomatically", .bool(enablesReturn))) }
        if isSecure || isSearchBar { values.append(("UISecureTextEntry", .bool(isSecure))) }
        if let type = reader.string("textContentType") { values.append(("UITextContentType", factory.string(type))) }
        append("UITextSmartInsertDeleteType", try reader.value("smartInsertDeleteType", in: Self.toggles, default: 0))
        append("UITextSmartQuotesType", try reader.value("smartQuotesType", in: Self.toggles, default: 0))
        append("UITextSmartDashesType", try reader.value("smartDashesType", in: Self.toggles, default: 0))
        if isSecure, !isSearchBar { values.append(("UITextInlinePredictionType", .integer(1))) }
        if isSecure, isTextView {
            values += [("UITextMathExpressionCompletionType", .integer(1)), ("UITextAllowsTextAnimationsType", .integer(1))]
        }
        try reader.finish()
        return values
    }

    /// The text of a field is a mutable string, unlike others, except where it can be translated. Empty texts
    /// are left out there.
    private func textFieldText(_ reader: ElementReader, _ name: String, isMutable: Bool = false) -> Value? {
        if factory.isLocalizable { return reader.text(name)?.isEmpty == false ? text(reader, name) : nil }
        guard isMutable else { return text(reader, name) }
        return reader.text(name).map(factory.mutableString)
    }

    // MARK: UITextView

    private static let dataDetectors: [(name: String, bit: Int64)] = [
        ("phoneNumber", 1), ("link", 2), ("address", 4), ("calendarEvent", 8), ("shipmentTrackingNumber", 16),
        ("flightNumber", 32), ("lookupSuggestion", 64), ("money", 0), ("physicalValue", 0),
    ]

    func textView(_ reader: ElementReader) throws -> Values {
        var values: Values = []
        let isStyled = try reader.bool("allowsEditingTextAttributes", default: false)
        if isStyled {
            values.append(("UIAllowsEditingTextAttributes", .bool(true)))
        }
        if try reader.bool("adjustsFontForContentSizeCategory", default: false) {
            values.append(("UIAdjustsFontForContentSizeCategory", .bool(true)))
        }
        if try reader.bool("usesAttributedText", default: false) {
            return try values + styledTextView(reader) + textViewTraits(reader)
        }
        let text = reader.text("text")
        var color = try color(reader, "textColor", as: "UITextColor")
        let font = try reader.child("fontDescription", key: "fontDescription").map { try FontValue($0) } ?? .system(size: 17)
        var alignment = try reader.value("textAlignment", in: Self.textAlignments, default: 0)
        // Views for styled text start without any style.
        if isStyled { (color, alignment) = ([("UITextColor", factory.color(.label))], 4) }
        _ = reader.child("attributedString", key: "attributedText")
        if let text, !text.isEmpty, !isStyled {
            // Short texts have no object of their own on 64-bit systems, so ibtool takes every use of one for the
            // text of the first view with it.
            let isTagged = text.isTaggedPointer
            // Long texts come out of the text view's storage as mutable strings.
            let isLong = text.utf16.count >= 512 && !factory.isLocalizable
            let string = isLong ? factory.mutableString(text)
                : factory.text(text, key: "\(reader.element.attributes["id"] ?? "").text", isShared: isTagged)
            values.append(("UIText", string))
            var attributes: Values = []
            if let color = color.first { attributes.append(("NSColor", color.value)) }
            attributes.append(("NSFont", factory.font(font)))
            attributes.append(("NSParagraphStyle", .object(
                Object("NSMutableParagraphStyle", Self.paragraphAlignment(alignment) + [("NSTabStops", .nil)])
            )))
            values.append(("UIAttributedText", .object(Object("NSAttributedString", [
                ("NSString", isTagged ? string : isLong ? factory.mutableString(text) : factory.string(text)),
                ("NSAttributes", textAttributes(attributes)),
            ]))))
        }
        if !isStyled { values.append(("UIFont", factory.font(font))) }
        values += color
        values.append(("UITextAlignment", .integer(Int64(alignment))))
        return try values + textViewTraits(reader)
    }

    /// The text of a view with `usesAttributedText`, whose parts have styles of their own.
    private func styledTextView(_ reader: ElementReader) throws -> Values {
        // ibtool leaves the view's own style out.
        _ = (reader.text("text"), reader.child("color", key: "textColor"), reader.child("fontDescription", key: "fontDescription"))
        _ = reader.string("textAlignment")
        guard let element = reader.child("attributedString", key: "attributedText") else {
            throw StoryboardError.unsupported("styled text without a text")
        }
        let styled = try styledText(element)
        // The view has the style of the text's end.
        guard let last = styled.runs.last else {
            return [("UITextColor", factory.color(.label)), ("UITextAlignment", .integer(4))]
        }
        var values: Values = [("UIText", factory.string(styled.text)), ("UIAttributedText", attributedString(styled))]
        if let font = last.font { values.append(("UIFont", factory.font(font))) }
        if let color = last.color { values.append(("UITextColor", color)) }
        values.append(("UITextAlignment", .integer(Int64(last.paragraph?.alignment ?? 4))))
        return values
    }

    private func textViewTraits(_ reader: ElementReader) throws -> Values {
        var values: Values = []
        let isSelectable = try reader.bool("selectable", default: true)
        if try !reader.bool("editable", default: true) || !isSelectable { values.append(("UIEditable", .bool(false))) }
        if let detectors = reader.child("dataDetectorType", key: "dataDetectorTypes") {
            let detectorReader = ElementReader(detectors)
            var types: Int64 = 0
            for (name, bit) in Self.dataDetectors where try detectorReader.bool(name, default: false) { types |= bit }
            try detectorReader.finish()
            if types != 0 { values.append(("UIDataDetectorTypes", .integer(types))) }
        }
        if !isSelectable { values.append(("UISelectable", .bool(false))) }
        // ibtool leaves this out.
        _ = try reader.geometry("inset", key: "textContainerInset", [])
        let traits = try textInputTraits(reader)
        values += traits
        if !traits.contains(where: { $0.key == "UISecureTextEntry" }) {
            values.append(("UITextAllowsNumberPadPopover", .bool(true)))
        }
        let tint = try reader.element.child("color", key: "tintColor").map { factory.color(try ColorValue($0, resources: resources)) }
        values.append(("UITextHighlightAttributes", factory.dictionary([
            factory.string("NSColor"), tint ?? factory.color(.system("systemBlueColor")),
            factory.string("NSTextHighlightOutlineColor"), factory.color(.system("secondarySystemFillColor")),
        ])))
        return values
    }

    // MARK: Attributed strings

    /// The attributes of a run of text, by name.
    func textAttributes(_ attributes: Values) -> Value {
        // Runs with the same attributes share them.
        let key = attributes.map { name, value in
            // Styles are compared by what they say, other objects are shared themselves.
            if case .object(let object) = value, object.className.hasSuffix("ParagraphStyle") {
                "\(object.className) \(object.values)"
            } else if case .object(let object) = value { "\(name) \(ObjectIdentifier(object))" } else { "\(name) \(value)" }
        }
        return factory.shared("text attributes \(key)") {
            Object("NSDictionary", [("NSInlinedValue", .bool(true))] + attributes.flatMap {
                [("UINibEncoderEmptyKey", factory.string($0.key)), ("UINibEncoderEmptyKey", $0.value)]
            })
        }
    }

    /// A styled text's parts, without those that say the same as the one before.
    func styledText(_ element: Element, lineBreakMode: Int? = nil) throws -> StyledText {
        var styled = StyledText()
        // A paragraph has one style, that of its first character. Labels change the styles, which makes them one object.
        var paragraph: StyledText.Paragraph??
        func add(_ text: Substring, _ run: StyledText.Run) {
            var run = run
            run.text = String(text)
            if let paragraph, lineBreakMode != nil || !run.hasParagraph(paragraph) {
                run.attributes.removeAll { $0.key == "NSParagraphStyle" }
                if let paragraph { run.attributes.append(("NSParagraphStyle", paragraph.value)) }
                run.attributes.sort { $0.key < $1.key }
                run.paragraph = paragraph
            }
            paragraph = text.last?.isNewline == true ? nil : .some(run.paragraph)
            if let last = styled.runs.last, isSame(last.attributes, run.attributes) {
                styled.runs[styled.runs.count - 1].text += run.text
            } else {
                styled.runs.append(run)
            }
        }
        for fragment in element.children {
            guard fragment.name == "fragment" else { throw StoryboardError.unsupported("<\(fragment.name)> in styled text") }
            let reader = ElementReader(fragment)
            var part = Substring(reader.text("content") ?? "")
            let run = try reader.child("attributes").map { try styledRun($0, lineBreakMode: lineBreakMode) } ?? StyledText.Run()
            try reader.finish()
            while !part.isEmpty {
                let end = part.firstIndex(where: \.isNewline).map { part.index(after: $0) } ?? part.endIndex
                add(part[..<end], run)
                part = part[end...]
            }
        }
        return styled
    }

    func isSame(_ first: Values, _ second: Values) -> Bool {
        guard case .object(let first) = textAttributes(first), case .object(let second) = textAttributes(second) else { return false }
        return first === second
    }

    func attributedString(_ element: Element) throws -> Value { attributedString(try styledText(element)) }

    /// `string`: the object with the text, if it isn't any with the same text.
    func attributedString(_ styled: StyledText, className: String = "NSAttributedString", string: Value? = nil) -> Value {
        var values: Values = [("NSString", string ?? factory.string(styled.text))]
        if styled.runs.count == 1 {
            values.append(("NSAttributes", textAttributes(styled.runs[0].attributes)))
        } else if !styled.runs.isEmpty {
            // Each run's length and the index of its attributes.
            var different: [Object] = []
            var info = Data()
            for run in styled.runs {
                guard case .object(let attributes) = textAttributes(run.attributes) else { continue }
                let index = different.firstIndex { $0 === attributes } ?? different.count
                if index == different.count { different.append(attributes) }
                for var number in [run.text.utf16.count, index] {
                    while number >= 0x80 { info.append(UInt8(number & 0x7f) | 0x80); number >>= 7 }
                    info.append(UInt8(number))
                }
            }
            values += [
                ("NSAttributes", factory.array(different.map { .object($0) }, mutable: true)),
                ("NSAttributeInfo", .object(Object("NSMutableData", [("NS.bytes", .data(info))]))),
            ]
        }
        return .object(Object(className, values))
    }

    /// The attributes of a part of a styled text, sorted by name.
    private func styledRun(_ element: Element, lineBreakMode: Int?) throws -> StyledText.Run {
        let reader = ElementReader(element)
        var run = StyledText.Run()
        var attributes = try color(reader, "NSColor", as: "NSColor")
        run.color = attributes.first?.value
        for name in ["NSBackgroundColor", "NSStrokeColor"] { attributes += try color(reader, name, as: name) }
        if let element = reader.child("font", key: "NSFont") {
            let font = try FontValue(textFont: element)
            run.font = font
            attributes.append(("NSFont", factory.font(font)))
        }
        for name in ["NSKern", "NSStrokeWidth", "NSBaselineOffset"] {
            if let value = reader.child("real", key: name)?.attributes["value"].flatMap(Double.init) {
                attributes.append((name, factory.number(value)))
            }
        }
        if let element = reader.child("paragraphStyle", key: "NSParagraphStyle") {
            let paragraph = try paragraphStyle(element, lineBreakMode: lineBreakMode)
            attributes.append(("NSParagraphStyle", paragraph.value))
            run.paragraph = paragraph
        }
        for name in ["NSStrikethrough", "NSUnderline"] {
            if let value = reader.child("integer", key: name)?.attributes["value"].flatMap(Int64.init) {
                attributes.append((name, factory.number(integer: value)))
            }
        }
        // ibtool leaves links out.
        _ = reader.child("url", key: "NSLink")
        try reader.finish()
        run.attributes = attributes.sorted { $0.key < $1.key }
        return run
    }

    /// An ibtool on an Intel Mac swaps center and right here, as macOS numbers them differently there.
    private static func paragraphAlignment(_ alignment: Int) -> Values {
        alignment == 0 ? [] : [("NSAlignment", .integer(Int64(alignment)))]
    }

    /// `lineBreakMode`: that of the label with the text, which goes for all of it.
    private func paragraphStyle(_ element: Element, lineBreakMode: Int?) throws -> StyledText.Paragraph {
        let reader = ElementReader(element)
        let alignment = try reader.value("alignment", in: Self.textAlignments, default: 4)
        let ownMode = try reader.value("lineBreakMode", in: [
            "wordWrapping": 0, "charWrapping": 1, "clipping": 2, "truncatingHead": 3, "truncatingTail": 4, "truncatingMiddle": 5,
        ], default: 0)
        let direction = try reader.value("baseWritingDirection", in: ["natural": 0, "leftToRight": 1, "rightToLeft": 2], default: 0)
        _ = reader.string("tighteningFactorForTruncation")
        var values = Self.paragraphAlignment(alignment)
        let mode = lineBreakMode ?? ownMode
        if mode != 0 { values.append(("NSLineBreakMode", .integer(Int64(mode)))) }
        var layout = TextMeasure.Paragraph()
        for (key, name, property) in [
            ("NSLineSpacing", "lineSpacing", \.lineSpacing), ("NSParagraphSpacing", "paragraphSpacing", \.spacing),
            ("NSHeadIndent", "headIndent", \.headIndent), ("NSFirstLineHeadIndent", "firstLineHeadIndent", \.firstLineHeadIndent),
            ("NSTailIndent", "tailIndent", \.tailIndent), ("NSMinLineHeight", "minimumLineHeight", \.minimumLineHeight),
            ("NSMaxLineHeight", "maximumLineHeight", \.maximumLineHeight),
            ("NSLineHeightMultiple", "lineHeightMultiple", \.lineHeightMultiple),
            ("NSParagraphSpacingBefore", "paragraphSpacingBefore", \.spacingBefore),
        ] as [(String, String, WritableKeyPath<TextMeasure.Paragraph, Double>)] {
            guard let value = try reader.number(name), value != 0 else { continue }
            layout[keyPath: property] = value
            values.append((key, .double(value)))
        }
        try reader.finish()
        values.append(("NSTabStops", .nil))
        if direction != 0 { values.append(("NSWritingDirection", .integer(Int64(direction)))) }
        if lineBreakMode != nil { values.append(("NSLineBreakStrategy", .integer(65535))) }
        let className = lineBreakMode == nil ? "NSParagraphStyle" : "NSMutableParagraphStyle"
        return .init(value: .object(Object(className, values)), description: "\(values)", alignment: alignment, layout: layout)
    }

    // MARK: UISearchBar

    func searchBar(_ reader: ElementReader) throws -> Values {
        var values: Values = []
        values += try barStyle(reader)
        for (key, name) in [("UIShowsCancelButton", "showsCancelButton"), ("UIShowsBookmarkButton", "showsBookmarkButton"),
                            ("UIShowsScopeBar", "showsScopeBar"), ("UIShowSearchResultsButton", "showsSearchResultsButton")]
        where try reader.bool(name, default: false) { values.append((key, .bool(true))) }
        // ibtool leaves this out.
        _ = reader.string("searchResultsButtonSelected")
        values.append(("UISearchBarTranslucence", .integer(try reader.bool("translucent", default: true) ? 1 : 2)))
        if let titles = reader.child("scopeButtonTitles")?.children, !titles.isEmpty {
            values.append(("UIScopeButtonTitles", factory.array(titles.enumerated().map {
                factory.text($1.text, key: "\(reader.element.attributes["id"] ?? "").scopeButtonTitles[\($0)]")
            })))
        }
        if let prompt = text(reader, "prompt") { values.append(("UIPrompt", prompt)) }
        values.append(("UIText", factory.string(reader.string("text") ?? "")))
        if let placeholder = text(reader, "placeholder") { values.append(("UIPlaceholder", placeholder)) }
        if let color = reader.child("color", key: "barTintColor") {
            // The bar keeps the color with adjustments, all of them off.
            let base = try ColorValue(color, resources: resources)
            var plain = base.uiKitValue
            (plain.systemName, plain.catalogName) = (nil, nil)
            values.append(("UIBarTintColor", .object(Object("UIColor", [
                ("UIDynamicModifiedBaseColor", factory.color(base)), ("UIDynamicModifiedAlphaComponent", .double(1)),
                ("UIDynamicModifiedContrast", .integer(-1)), ("UIDynamicModifiedProminence", .integer(-1)),
            ] + plain.nibValues(string: factory.string)))))
        }
        values += try textInputTraits(reader, isSearchBar: true)
        for (key, name) in [("UIBackgroundImage", "backgroundImage"), ("UIScopeBarBackgroundImage", "scopeBarBackgroundImage")] {
            if let image = try image(reader, name, catalog: "\(name)Catalog") { values.append((key, image)) }
        }
        for name in ["searchFieldBackgroundPositionAdjustment", "searchTextPositionAdjustment"] {
            if let offset = try offset(reader, name) {
                values.append(("UI" + name.prefix(1).uppercased() + name.dropFirst(), offset))
            }
        }
        let style = try reader.value("searchBarStyle", in: ["default": 0, "prominent": 1, "minimal": 2], default: 0)
        if style != 0 { values.append(("UISearchBarStyle", .integer(Int64(style)))) }
        return values
    }

    func barStyle(_ reader: ElementReader) throws -> Values {
        let style = try reader.value("barStyle", in: ["default": 0, "black": 1, "blackOpaque": 1, "blackTranslucent": 2], default: 0)
        return style == 0 ? [] : [("UIBarStyle", .integer(Int64(style)))]
    }
}

/// Text whose parts have styles of their own.
struct StyledText {
    struct Run {
        var text = ""
        var attributes: InterfaceValues.Values = []
        var font: FontValue?
        var color: NibArchive.Value?
        var paragraph: Paragraph?

        func hasParagraph(_ other: Paragraph?) -> Bool { paragraph?.description == other?.description }
    }

    /// A paragraph style.
    struct Paragraph {
        var value: NibArchive.Value
        /// What it says, to compare it.
        var description: String
        /// `NSTextAlignment`
        var alignment: Int
        var layout: TextMeasure.Paragraph
    }

    var runs: [Run] = []
    var text: String { runs.map(\.text).joined() }
}
