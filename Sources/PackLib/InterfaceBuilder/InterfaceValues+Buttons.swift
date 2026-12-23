import Foundation

extension InterfaceValues {
    // MARK: UIButton

    private static let buttonTypes = [
        "custom": 0, "system": 1, "roundedRect": 1, "detailDisclosure": 2, "infoLight": 3, "infoDark": 4, "contactAdd": 5,
        "close": 7,
    ]
    /// `UIControl.State`, in the order the button stores what it shows in each.
    private static let states: [(name: String, value: Int64)] = [
        ("normal", 0), ("highlighted", 1), ("disabled", 2), ("selected", 4),
    ]

    func button(_ reader: ElementReader) throws -> Values {
        var values: Values = []
        // ibtool ignores configurations with a style it doesn't know.
        let configurationElement = reader.child("buttonConfiguration", key: "configuration")
        let configuration = configurationElement.flatMap { Self.buttonStyles[$0.attributes["style"] ?? "plain"] == nil ? nil : $0
        }
        let states = reader.all("state")
        if configurationElement == nil { try values += statefulContent(states, of: reader.element) }
        let lineBreakMode = try reader.value("lineBreakMode", in: Self.lineBreakModes, default: 5)
        if lineBreakMode != 5 { values.append(("UILineBreakMode", .integer(Int64(lineBreakMode)))) }
        if try reader.bool("reversesTitleShadowWhenHighlighted", default: false) {
            values.append(("UIReversesTitleShadowWhenHighlighted", .bool(true)))
        }
        if try reader.bool("showsTouchWhenHighlighted", default: false) {
            values.append(("UIShowsTouchWhenHighlighted", .bool(true)))
        }
        for key in ["Highlighted", "Disabled"] where try reader.bool("adjustsImageWhen\(key)", default: true) {
            values.append(("UIAdjustsImageWhen\(key)", .bool(true)))
        }
        let type = try reader.value("buttonType", in: Self.buttonTypes, default: 0)
        if type != 0 { values.append(("UIButtonType", .integer(Int64(type)))) }
        var font = try reader.child("fontDescription", key: "fontDescription").map { try FontValue($0) }
        // The font of a styled title.
        let styledTitle = states.first { $0.attributes["key"] == "normal" }?.child("attributedString", key: "attributedTitle")
        if let element = styledTitle?.child("fragment")?.child("attributes")?.child("font", key: "NSFont") {
            font = try FontValue(textFont: element)
        }
        if configuration == nil, ![2, 3, 4, 5].contains(type) {
            values.append(("UIFont", factory.font(font ?? .system(size: type == 0 ? 18 : 15))))
        }
        let changesSelection = try reader.bool("changesSelectionAsPrimaryAction", default: false)
        for key in ["content", "title", "image"] {
            if key == "image", let offset = try reader.geometry("size", key: "titleShadowOffset", ["width", "height"]),
               offset != [0, 0] { values.append(("UITitleShadowOffset", NibObjectFactory.geometry(offset))) }
            guard let inset = try reader.geometry("inset", key: "\(key)EdgeInsets", ["minY", "minX", "maxY", "maxX"]),
                  inset.contains(where: { $0 != 0 }) else { continue }
            values.append(("UI\(key.capitalized)EdgeInsets", NibObjectFactory.geometry(inset)))
        }
        if changesSelection { values.append(("UIButtonChangesSelectionAsPrimaryAction", .bool(true))) }
        let configured = try configuration.map { try buttonConfiguration($0, of: reader.element) }
        values.append(("UIButtonConfiguration", configured ?? .nil))
        return values
    }

    static let lineBreakModes = [
        "wordWrap": 0, "characterWrap": 1, "clip": 2, "headTruncation": 3, "tailTruncation": 4, "middleTruncation": 5,
    ]

    /// `UIButtonStatefulContent`: the button's contents by state.
    private func statefulContent(_ elements: [Element], of button: Element) throws -> Values {
        var entries: [Value] = []
        for state in Self.states {
            guard let element = elements.first(where: { $0.attributes["key"] == state.name }) else { continue }
            let reader = ElementReader(element)
            var content: Values = []
            if let title = reader.text("title") {
                let key = "\(button.attributes["id"] ?? "").\(state.name)Title"
                content.append(("UITitle", factory.text(title, key: key)))
            }
            if let attributed = reader.child("attributedString", key: "attributedTitle") {
                content.append(("UIAttributedTitle", try attributedString(attributed)))
            }
            let colors = try color(reader, "titleColor", as: "UITitleColor")
                + color(reader, "titleShadowColor", as: "UIShadowColor")
            if let image = try image(reader, "image") { content.append(("UIImage", image)) }
            if let configuration = reader.child("preferredSymbolConfiguration", key: "preferredSymbolConfiguration") {
                content.append(("UIImageSymbolConfiguration", try symbolConfiguration(configuration)))
            }
            if let image = try image(reader, "backgroundImage", catalog: "backgroundCatalog") {
                content.append(("UIBackgroundImage", image))
            }
            content += colors
            try reader.finish()
            if content.isEmpty { continue }
            entries += [factory.number(integer: state.value), .object(Object("UIButtonContent", content))]
        }
        if let other = elements.first(where: { element in !Self.states.contains { $0.name == element.attributes["key"] } }) {
            throw StoryboardError.unsupported("the button state \(other.attributes["key"] ?? "")")
        }
        return entries.isEmpty ? [] : [("UIButtonStatefulContent", factory.dictionary(entries, mutable: true))]
    }

    // MARK: UIButtonConfiguration

    private static let buttonStyles = ["plain": 0, "gray": 1, "tinted": 2, "filled": 3]
    private static let buttonSizes = ["medium": 0, "small": 1, "mini": 2, "large": 3]
    private static let cornerStyles = ["dynamic": 0, "fixed": -1, "small": 1, "medium": 2, "large": 3, "capsule": 4]
    /// Leading, trailing: the side of the title the image is on.
    private static let imagePlacements = ["top": 1, "leading": 2, "bottom": 4, "trailing": 8]
    private static let titleAlignments = ["automatic": 0, "leading": 1, "center": 2, "trailing": 3]

    private func buttonConfiguration(_ element: Element, of button: Element) throws -> Value {
        let reader = ElementReader(element)
        let style = try reader.value("style", in: Self.buttonStyles, default: 0)
        let size = try reader.value("buttonSize", in: Self.buttonSizes, default: 0)
        let corners = try reader.value("cornerStyle", in: Self.cornerStyles, default: 0)
        let base = try color(reader, "baseBackgroundColor", as: "")
        let foreground = try color(reader, "baseForegroundColor", as: "")
        let background = try buttonBackground(
            reader.child("backgroundConfiguration", key: "background"), style: style, size: size, corners: corners,
            base: element.child("color", key: "baseBackgroundColor")
        )
        let title = try configurationText(reader, "title", of: button)
        let subtitle = try configurationText(reader, "subtitle", of: button)
        var values: Values = [
            ("ButtonStyle", .integer(Int64(style))),
            ("Background", background),
            ("CornerStyle", .integer(Int64(corners))),
            ("ButtonSize", .integer(Int64(size))),
            ("MacIdiomStyle", .integer(Int64(try reader.value(
                "macIdiomStyle", in: ["automatic": 0, "bordered": 1, "borderless": 2, "borderlessTinted": 3], default: 0
            )))),
            ("BaseBackgroundColor", base.first?.value ?? .nil),
            ("BaseForegroundColor", foreground.first?.value ?? .nil),
            ("Image", try image(reader, "image") ?? .nil),
            ("PreferredSymbolConfigurationForImage", try reader.child(
                "preferredSymbolConfiguration", key: "preferredSymbolConfigurationForImage"
            ).map(symbolConfiguration) ?? .nil),
            ("SymbolContentTransition", .nil),
            ("ShowsActivityIndicator", .bool(try reader.bool("showsActivityIndicator", default: false))),
            ("Title", title),
            ("Subtitle", subtitle),
        ]
        if let insets = try reader.geometry("directionalEdgeInsets", key: "contentInsets",
                                            ["top", "leading", "bottom", "trailing"]) {
            values.append(("ContentInset", factory.string("{\(insets.map(Self.short).joined(separator: ", "))}")))
        }
        values += [
            ("ImagePlacement", .integer(Int64(try reader.value("imagePlacement", in: Self.imagePlacements, default: 2)))),
            ("ImagePadding", .float(Float(try reader.number("imagePadding") ?? 0))),
            ("TitlePadding", .float(Float(try reader.number("titlePadding") ?? 1))),
            ("TitleAlignment", .integer(Int64(try reader.value("titleAlignment", in: Self.titleAlignments, default: 0)))),
        ]
        try reader.finish()
        return .object(Object("UIButtonConfiguration", values.map { ("UIButtonConfiguration\($0.key)", $0.value) }))
    }

    private func configurationText(_ reader: ElementReader, _ name: String, of button: Element) throws -> Value {
        let attributed = reader.child("attributedString", key: "attributed\(name.capitalized)")
        let font = reader.child("fontDescription", key: "\(name)FontDescription")
        let text = reader.text(name)
        if let attributed {
            guard factory.isLocalizable else { return try attributedString(attributed) }
            // Texts that could be translated lose their style, though this one can't be.
            let text = attributed.children.compactMap { ElementReader($0).text("content") }.joined()
            return .object(Object("NSAttributedString", [
                ("NSString", factory.string(text)), ("NSAttributes", textAttributes([])),
            ]))
        }
        guard let text, !text.isEmpty else {
            return .object(Object("NSAttributedString", [("NSString", factory.string(""))]))
        }
        let attributes = try font.map { [("NSFont", factory.font(try FontValue($0)))] } ?? []
        return .object(Object("NSAttributedString", [
            ("NSString", factory.text(text, key: "\(button.attributes["id"] ?? "").configuration.\(name)")),
            ("NSAttributes", textAttributes(attributes)),
        ]))
    }

    private func buttonBackground(_ element: Element?, style: Int, size: Int, corners: Int, base: Element?) throws -> Value {
        let reader = ElementReader(element ?? Element(name: "backgroundConfiguration", attributes: [:], children: []))
        let radius = try reader.number("cornerRadius")
        let strokeWidth = try reader.number("strokeWidth") ?? 1
        let stroke = try color(reader, "strokeColor", as: "").first?.value
            ?? factory.color(.clear)
        let outset = try reader.number("strokeOutset") ?? 0
        let ownColor = try color(reader, "backgroundColor", as: "").first?.value
        let image = try image(reader, "image")
        let imageMode = try reader.value("imageContentMode", in: Self.contentModes, default: 0)
        // ibtool leaves effects out.
        _ = reader.child("visualEffectView", key: "visualEffect")
        try reader.finish()
        // Buttons are 28, 34 or 50 points high; the corners follow from that, whatever the corner style.
        let halfHeights: [Int: Double] = [0: 17, 1: 14, 2: 14, 3: 25]
        let halfHeight = halfHeights[size] ?? 17
        let standardRadius = corners == 0 || halfHeight == 14 ? halfHeight : 2 * halfHeight * 0.175
        return backgroundConfiguration(
            radius: radius ?? standardRadius, color: try ownColor ?? factory.color(buttonColor(style: style, base: base)),
            stroke: (stroke, strokeWidth, outset), image: (image ?? .nil, imageMode),
            customized: ["strokeColor", "strokeWidth"] + (radius == nil ? [] : ["cornerRadius"])
                + (outset == 0 ? [] : ["strokeOutset"]) + (ownColor == nil ? [] : ["backgroundColor"])
                + (image == nil ? [] : ["image"]) + (imageMode == 0 ? [] : ["imageContentMode"])
        )
    }

    /// `UIBackgroundConfiguration`. `style`: the style whose defaults UIKit goes by, as newer and older systems know it.
    func backgroundConfiguration(
        radius: Double, color: Value, stroke: (color: Value, width: Double, outset: Double), image: (Value, mode: Int) = (.nil, 0),
        style: (Int64, Int64) = (0, 0), customized: [String] = []
    ) -> Value {
        let values: Values = [
            ("customView", .nil),
            ("cornerRadius", .double(radius)),
            ("maskedCorners", .integer(15)),
            ("backgroundColor", color),
            ("backgroundColorTransformerIdentifier", .integer(0)),
            ("visualEffect", .nil),
            ("visualEffectGroupName", .nil),
            ("visualEffectblurClippingMode", .integer(0)),
            ("image", image.0),
            ("imageContentMode", .integer(Int64(image.mode))),
            ("backgroundInsets", factory.string("{0, 0, 0, 0}")),
            ("edgesAddingLayoutMarginsToBackgroundInsets", .integer(0)),
            ("strokeColor", stroke.color),
            ("strokeColorTransformerIdentifier", .integer(0)),
            ("strokeWidth", .double(stroke.width)),
            ("strokeOutset", .double(stroke.outset)),
            ("strokeLocation", .integer(0)),
            ("defaultStyle_v2", .integer(style.0)),
            ("defaultStyle", .integer(style.1)),
        ] + [
            "customView", "cornerRadius", "backgroundInsets", "edgesAddingLayoutMarginsToBackgroundInsets", "backgroundColor",
            "backgroundColorTransformerIdentifier", "visualEffect", "visualEffectGroupName", "image", "imageContentMode",
            "strokeColor", "strokeColorTransformerIdentifier", "strokeWidth", "strokeOutset", "maskedCorners",
        ].map { ("hasCustomized-\($0)", .bool(customized.contains($0))) }
        return .object(Object("UIBackgroundConfiguration", values))
    }

    /// The background a style gives the button.
    private func buttonColor(style: Int, base: Element?) throws -> ColorValue {
        if style == 0 { return .clear }
        var color = try (base.map { try ColorValue($0, resources: resources) }
            ?? .system(style == 1 ? "secondarySystemFillColor" : "systemBlueColor")).uiKitValue
        color.systemName = nil
        if style == 2, case let .rgb(red, green, blue, _) = color.components {
            color.components = .rgb(red: red, green: green, blue: blue, alpha: 0.18)
        }
        return color
    }

    func symbolConfiguration(_ element: Element) throws -> Value {
        guard element.children.isEmpty else { throw StoryboardError.unsupported("symbol configurations with a font") }
        let reader = ElementReader(element)
        _ = try reader.value("configurationType", in: ["pointSize": 0, "font": 0], default: 0)
        let configuration = try symbolConfiguration(reader, scale: "scale")
        try reader.finish()
        return factory.symbolConfiguration(configuration)
    }
}
