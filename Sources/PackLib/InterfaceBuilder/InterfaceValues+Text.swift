import Foundation

/// Text fields, text views and search bars.
extension InterfaceValues {
    // MARK: UITextField

    // One branch per archived key, in UITextField's order.
    func textField(_ reader: ElementReader) throws -> Values {
        let font = try reader.child("fontDescription", key: "fontDescription").map { try FontValue($0) } ?? .system(size: 17)
        var values: Values = [("UIFont", factory.font(font))]
        if let placeholder = text(reader, "placeholder") { values.append(("UIPlaceholder", placeholder)) }
        let alignment = try reader.value("textAlignment", in: Self.textAlignments, default: 0)
        if alignment != 0 { values.append(("UITextAlignment", .integer(Int64(alignment)))) }
        if let text = textFieldText(reader) { values.append(("UIText", text)) }
        // ibtool drops a text field's styled text.
        _ = reader.child("attributedString", key: "attributedText")
        let color = try color(reader, "textColor", as: "UITextColor")
        reader.all("nil")
        values += color.isEmpty ? [("UITextColor", factory.color(.label))] : color
        let border = try reader.value("borderStyle", in: ["none": 0, "line": 1, "bezel": 2, "roundedRect": 3], default: 0)
        if border != 0 { values.append(("UIBorderStyle", .integer(Int64(border)))) }
        if let image = try image(reader, "background", catalog: "backgroundCatalog") {
            values.append(("UITextFieldBackground", image))
        }
        if let image = try image(reader, "disabledBackground", catalog: "disabledBackgroundCatalog") {
            values.append(("UITextFieldDisabledBackground", image))
        }
        if try reader.bool("clearsOnBeginEditing", default: false) { values.append(("UIClearsOnBeginEditing", .bool(true))) }
        if try reader.bool("adjustsFontSizeToFit", default: true) { values.append(("UIAdjustsFontSizeToFit", .bool(true))) }
        if let size = try reader.number("minimumFontSize"), size != 0 { values.append(("UIMinimumFontSize", .float(Float(size)))) }
        let clear = try reader.value(
            "clearButtonMode", in: ["never": 0, "whileEditing": 1, "unlessEditing": 2, "always": 3], default: 0
        )
        if clear != 0 { values.append(("UIClearButtonMode", .integer(Int64(clear)))) }
        values.append(("UIClearButtonOffset", NibObjectFactory.geometry(3, 1)))
        values += try textInputTraits(reader)
        values.append(("UIDisableTextColorUpdateOnTraitCollectionChange", .bool(true)))
        if border == 3 || (border == 0 && reader.element.attributes["background"] != nil) {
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
        append("UIAutocapitalizationType", try reader.value(
            "autocapitalizationType", in: ["none": 0, "words": 1, "sentences": 2, "allCharacters": 3], default: 0
        ))
        append("UIAutocorrectionType", try reader.value("autocorrectionType", in: Self.toggles, default: isSecure ? 1 : 0))
        append("UISpellCheckingType", try reader.value("spellCheckingType", in: Self.toggles, default: 0))
        append("UIKeyboardAppearance", try reader.value(
            "keyboardAppearance", in: ["default": 0, "alert": 1, "light": 2], default: 0
        ))
        append("UIKeyboardType", try reader.value("keyboardType", in: Self.keyboardTypes, default: 0))
        append("UIReturnKeyType", try reader.value("returnKeyType", in: Self.returnKeyTypes, default: isSearchBar ? 6 : 0),
               unless: isSearchBar && parent.element.attributes["searchBarStyle"] != "minimal" ? 6 : 0)
        let enablesReturn = try reader.bool("enablesReturnKeyAutomatically", default: false)
        if enablesReturn || isSearchBar { values.append(("UIEnablesReturnKeyAutomatically", .bool(enablesReturn))) }
        if isSecure || isSearchBar { values.append(("UISecureTextEntry", .bool(isSecure))) }
        if isSecure { values.append(("UITextInlinePredictionType", .integer(1))) }
        append("UITextSmartInsertDeleteType", try reader.value("smartInsertDeleteType", in: Self.toggles, default: 0))
        append("UITextSmartQuotesType", try reader.value("smartQuotesType", in: Self.toggles, default: 0))
        append("UITextSmartDashesType", try reader.value("smartDashesType", in: Self.toggles, default: 0))
        if let type = reader.string("textContentType") { values.append(("UITextContentType", factory.string(type))) }
        try reader.finish()
        return values
    }

    /// Unlike other texts a mutable string, except where it can be translated.
    private func textFieldText(_ reader: ElementReader) -> Value? {
        if factory.isLocalizable { return text(reader, "text") }
        return reader.text("text").map { .object(Object("NSMutableString", [("NS.bytes", .data(Data($0.utf8)))])) }
    }

    // MARK: UITextView

    private static let dataDetectors: [(name: String, bit: Int64)] = [
        ("phoneNumber", 1), ("link", 2), ("address", 4), ("calendarEvent", 8), ("shipmentTrackingNumber", 16),
        ("flightNumber", 32), ("lookupSuggestion", 64),
    ]

    func textView(_ reader: ElementReader) throws -> Values {
        var values: Values = []
        let isStyled = try reader.bool("allowsEditingTextAttributes", default: false)
        if isStyled {
            values.append(("UIAllowsEditingTextAttributes", .bool(true)))
        }
        let text = reader.text("text")
        let color = try color(reader, "textColor", as: "UITextColor")
        let font = try reader.child("fontDescription", key: "fontDescription").map { try FontValue($0) }
        let alignment = try reader.value("textAlignment", in: Self.textAlignments, default: 0)
        _ = reader.child("attributedString", key: "attributedText")
        if let text, !text.isEmpty, !isStyled {
            values.append(("UIText", factory.text(text, key: "\(reader.element.attributes["id"] ?? "").text")))
            var attributes: Values = []
            if let color = color.first { attributes.append(("NSColor", color.value)) }
            if let font { attributes.append(("NSFont", factory.font(font))) }
            attributes.append(("NSParagraphStyle", .object(Object("NSMutableParagraphStyle", [
                ("NSAlignment", .integer(Int64(alignment))), ("NSTabStops", .nil),
            ]))))
            values.append(("UIAttributedText", .object(Object("NSAttributedString", [
                ("NSString", factory.string(text)), ("NSAttributes", textAttributes(attributes)),
            ]))))
        }
        if let font, !isStyled { values.append(("UIFont", factory.font(font))) }
        values += color
        if alignment != 0 { values.append(("UITextAlignment", .integer(Int64(alignment)))) }
        if try !reader.bool("editable", default: true) { values.append(("UIEditable", .bool(false))) }
        if let detectors = reader.child("dataDetectorType", key: "dataDetectorTypes") {
            let detectorReader = ElementReader(detectors)
            var types: Int64 = 0
            for (name, bit) in Self.dataDetectors where try detectorReader.bool(name, default: false) { types |= bit }
            try detectorReader.finish()
            if types != 0 { values.append(("UIDataDetectorTypes", .integer(types))) }
        }
        if try !reader.bool("selectable", default: true) { values.append(("UISelectable", .bool(false))) }
        values.append(("UITextAllowsNumberPadPopover", .bool(true)))
        values.append(("UITextHighlightAttributes", factory.dictionary([
            factory.string("NSColor"), factory.color(.system("systemBlueColor")),
            factory.string("NSTextHighlightOutlineColor"), factory.color(.system("secondarySystemFillColor")),
        ])))
        _ = try textInputTraits(reader)
        return values
    }

    // MARK: Attributed strings

    /// The attributes of a run of text, by name.
    func textAttributes(_ attributes: Values) -> Value {
        // Runs with the same attributes share them.
        guard attributes.isEmpty else {
            return factory.dictionary(attributes.flatMap { [factory.string($0.key), $0.value] })
        }
        return factory.shared("no text attributes") { Object("NSDictionary", [("NSInlinedValue", .bool(true))]) }
    }

    func attributedString(_ element: Element) throws -> Value {
        guard element.children.count == 1, let fragment = element.children.first, fragment.name == "fragment" else {
            throw StoryboardError.unsupported("styled text with several parts")
        }
        let reader = ElementReader(fragment)
        let text = reader.text("content") ?? ""
        var attributes: Values = []
        if let element = reader.child("attributes") {
            let reader = ElementReader(element)
            attributes += try color(reader, "NSColor", as: "NSColor")
            if let font = reader.child("font", key: "NSFont") {
                attributes.append(("NSFont", factory.font(try FontValue(textFont: font))))
            }
            try reader.finish()
        }
        try reader.finish()
        return .object(Object("NSAttributedString", [
            ("NSString", factory.string(text)), ("NSAttributes", textAttributes(attributes)),
        ]))
    }

    // MARK: UISearchBar

    func searchBar(_ reader: ElementReader) throws -> Values {
        var values: Values = []
        for (key, name) in [("UIShowsScopeBar", "showsScopeBar"), ("UIShowsCancelButton", "showsCancelButton"),
                            ("UIShowsBookmarkButton", "showsBookmarkButton"),
                            ("UIShowSearchResultsButton", "showsSearchResultsButton")]
        where try reader.bool(name, default: false) { values.append((key, .bool(true))) }
        values += try barStyle(reader)
        values.append(("UISearchBarTranslucence", .integer(try reader.bool("translucent", default: true) ? 1 : 2)))
        if let prompt = text(reader, "prompt") { values.append(("UIPrompt", prompt)) }
        if let titles = reader.child("scopeButtonTitles")?.children, !titles.isEmpty {
            values.append(("UIScopeButtonTitles", factory.array(titles.enumerated().map {
                factory.text($1.text, key: "\(reader.element.attributes["id"] ?? "").scopeButtonTitles[\($0)]")
            })))
        }
        values.append(("UIText", factory.string(reader.string("text") ?? "")))
        if let placeholder = text(reader, "placeholder") { values.append(("UIPlaceholder", placeholder)) }
        if let color = reader.child("color", key: "barTintColor") {
            // The bar keeps the color with adjustments, all of them off.
            let base = try ColorValue(color, resources: resources).uiKitValue
            var plain = base
            (plain.systemName, plain.catalogName) = (nil, nil)
            values.append(("UIBarTintColor", .object(Object("UIColor", [
                ("UIDynamicModifiedBaseColor", factory.color(base)), ("UIDynamicModifiedAlphaComponent", .double(1)),
                ("UIDynamicModifiedContrast", .integer(-1)), ("UIDynamicModifiedProminence", .integer(-1)),
            ] + plain.nibValues(string: factory.string)))))
        }
        values += try textInputTraits(reader, isSearchBar: true)
        let style = try reader.value("searchBarStyle", in: ["default": 0, "prominent": 1, "minimal": 2], default: 0)
        if style != 0 { values.append(("UISearchBarStyle", .integer(Int64(style)))) }
        return values
    }

    func barStyle(_ reader: ElementReader) throws -> Values {
        let style = try reader.value("barStyle", in: ["default": 0, "black": 1, "blackOpaque": 1, "blackTranslucent": 2], default: 0)
        return style == 0 ? [] : [("UIBarStyle", .integer(Int64(style)))]
    }
}
