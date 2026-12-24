import Foundation

/// Labels, image views and stack views.
extension InterfaceValues {
    // MARK: UILabel

    // One branch per archived key, in UILabel's order.
    // swiftlint:disable:next cyclomatic_complexity
    func label(_ attributes: ElementReader) throws -> Values {
        let lineBreakMode = try attributes.value("lineBreakMode", in: [
            "wordWrap": 0, "characterWrap": 1, "clip": 2, "headTruncation": 3, "tailTruncation": 4, "middleTruncation": 5,
        ], default: 4)
        let styled = try attributes.bool("usesAttributedText", default: false)
            ? styledLabelText(attributes, lineBreakMode: lineBreakMode) : nil
        var values: Values = []
        if let styled {
            values.append(("UIText", factory.string(styled.text)))
        } else if let text = text(attributes, "text") {
            values.append(("UIText", text))
        } else if attributes.element.child("string", key: "text") != nil {
            values.append(("UIText", factory.string("")))
        }
        if try attributes.bool("adjustsFontForContentSizeCategory", default: false) {
            values.append(("UIAdjustsFontForContentSizeCategory", .bool(true)))
        }
        if try attributes.bool("showsExpansionTextWhenTruncated", default: false) {
            values.append(("UIShowsExpansionTextWhenTruncated", .bool(true)))
        }
        // ibtool leaves these out; styled text only counts with `usesAttributedText`.
        _ = (attributes.string("highlighted"), attributes.child("attributedString", key: "attributedText"))
        let ownFont = try attributes.child("fontDescription", key: "fontDescription").map { try FontValue($0) }
        let font = (styled == nil ? ownFont : styled?.runs.first?.font) ?? .labelFont
        values.append(("UIFont", factory.font(font)))
        var textColor = try color(attributes, "textColor", as: "UITextColor")
        if let styled { textColor = styled.runs.first?.color.map { [("UITextColor", $0)] } ?? [] }
        // <nil key="textColor"/> means UIKit's default color, as does no text color at all.
        values += textColor.isEmpty
            ? [("UITextColor", factory.color(.label))]
            : textColor
        let element = attributes.element
        if element.child("color", key: "highlightedColor") ?? element.child("nil", key: "highlightedColor") == nil {
            values.append(("UIHighlightedColor", factory.color(.highlightedText)))
        }
        try values += color(attributes, "highlightedColor", as: "UIHighlightedColor")
        try values += color(attributes, "shadowColor", as: "UIShadowColor")
        let offset = attributes.child("size", key: "shadowOffset")?.attributes
        values.append(("UIShadowOffset", NibObjectFactory.geometry(
            offset?["width"].flatMap(Double.init) ?? 0, offset?["height"].flatMap(Double.init) ?? -1
        )))
        if let lines = try attributes.integer("numberOfLines"), lines != 1 {
            values.append(("UINumberOfLines", .integer(lines)))
        }
        let baseline = try attributes.value(
            "baselineAdjustment", in: ["alignBaselines": 0, "alignCenters": 1, "none": 2], default: 1
        )
        if baseline != 0 { values.append(("UIBaselineAdjustment", .integer(Int64(baseline)))) }

        let fits = try attributes.bool("adjustsFontSizeToFit", default: true)
        var minimumSize = try attributes.number("minimumFontSize") ?? 0
        var minimumScale = try attributes.number("minimumScaleFactor") ?? 0
        if !fits {
            (minimumSize, minimumScale) = (0, 0)
        } else if minimumScale != 0 {
            // UILabel rounds the size to a quarter of a point.
            minimumSize = (minimumScale * font.nominalSize * 4).rounded() / 4
        } else {
            minimumScale = minimumSize / font.nominalSize
        }
        if fits { values.append(("UIAdjustsFontSizeToFit", .bool(true))) }
        if minimumSize != 0 { values.append(("UIMinimumFontSize", .float(Float(minimumSize)))) }
        if lineBreakMode != 4 { values.append(("UILineBreakMode", .integer(Int64(lineBreakMode)))) }
        let alignment = try attributes.value("textAlignment", in: [
            "left": 0, "center": 1, "right": 2, "justified": 3, "natural": 4,
        ], default: 0)
        values.append(("UITextAlignment", .integer(Int64(styled.map { $0.runs.first?.paragraph?.alignment ?? 4 } ?? alignment))))
        if try !attributes.bool("enabled", default: true) { values.append(("UIEnabled", .bool(false))) }
        if minimumScale != 0 { values.append(("UIMinimumScaleFactor", .float(Float(minimumScale)))) }
        if try attributes.bool("adjustsLetterSpacingToFitWidth", default: false) {
            values.append(("UIAdjustsLetterSpacingToFit", .bool(true)))
        }
        if let width = try attributes.number("preferredMaxLayoutWidth"), width != 0 {
            values.append(("UIPreferredMaxLayoutWidth", .float(Float(width))))
        }
        if let styled, !styled.runs.isEmpty {
            values.append(("UIAttributedText", attributedString(
                styled, className: "NSMutableAttributedString", string: factory.mutableString(styled.text)
            )))
        }
        let hasOwnColor = styled == nil && element.child("nil", key: "textColor") == nil
        values.append(("UIDisableUpdateTextColorOnTraitCollectionChange", .bool(hasOwnColor)))
        attributes.all("nil")
        return values
    }

    /// The text of a label with `usesAttributedText`.
    private func styledLabelText(_ reader: ElementReader, lineBreakMode: Int) throws -> StyledText {
        _ = reader.text("text")
        guard let element = reader.child("attributedString", key: "attributedText") else {
            throw StoryboardError.unsupported("styled text without a text")
        }
        var styled = try styledText(element, lineBreakMode: lineBreakMode)
        // The label's shadow goes to all parts, even without a color if there are several.
        let color = try reader.element.child("color", key: "shadowColor").map {
            factory.color(try ColorValue($0, resources: resources))
        }
        guard styled.runs.count > 1 || !styled.runs.isEmpty && color != nil else { return styled }
        let offset = reader.element.child("size", key: "shadowOffset")?.attributes
        let width = offset?["width"].flatMap { Double($0) } ?? 0
        let height = offset?["height"].flatMap { Double($0) } ?? -1
        var shadowValues: Values = []
        if width != 0 { shadowValues.append(("NSShadowHoriz", .double(width))) }
        if height != 0 { shadowValues.append(("NSShadowVert", .double(-height))) }
        shadowValues.append(("NSShadowColor", color ?? .nil))
        var key = "\(width) \(height)"
        if case .object(let color)? = color { key += " \(ObjectIdentifier(color))" }
        // UILabel sets it twice. Parts that share their attributes keep the first one.
        let isRepeated = styled.runs.map { run in styled.runs.filter { isSame($0.attributes, run.attributes) }.count > 1 }
        for index in styled.runs.indices {
            let shadow = factory.shared("label shadow \(key) \(isRepeated[index])") {
                Object("NSShadow", shadowValues)
            }
            styled.runs[index].attributes = (styled.runs[index].attributes + [("NSShadow", shadow)]).sorted { $0.key < $1.key }
        }
        return styled
    }

    // MARK: UIImageView

    func imageView(_ attributes: ElementReader) throws -> Values {
        var values: Values = []
        func isSystem(_ catalog: String?) throws -> Bool {
            guard let catalog else { return false }
            guard catalog == "system" else { throw StoryboardError.unsupported("image catalog \(catalog)") }
            return true
        }
        let system = try isSystem(attributes.string("catalog"))
        if let name = attributes.string("image") {
            values.append(("UIImage", factory.image(ImageValue(name: name, isSystem: system))))
        } else if let reference = attributes.child("imageReference", key: "image") {
            let reader = ElementReader(reference)
            guard let name = reader.string("image") else { throw StoryboardError.invalid("image reference without a name") }
            var image = ImageValue(name: name, isSystem: try isSystem(reader.string("catalog")))
            // ibtool only looks at these for symbols, and leaves out the weight and the point size.
            let renderingMode = try reader.value("renderingMode", in: ["original": 1, "template": 2], default: 0)
            var configuration = try symbolConfiguration(reader, scale: "symbolScale")
            (configuration.weight, configuration.pointSize) = (0, 0)
            if image.isSystem { (image.renderingMode, image.configuration) = (renderingMode, configuration) }
            try reader.finish()
            values.append(("UIImage", factory.image(image)))
        }
        if let name = attributes.string("highlightedImage") {
            values.append(("UIHighlightedImage", factory.image(ImageValue(name: name, isSystem: false))))
        }
        if try attributes.bool("highlighted", default: false) { values.append(("UIHighlighted", .double(1))) }
        if try attributes.bool("adjustsImageSizeForAccessibilityContentSizeCategory", default: false) {
            values.append(("UIAdjustsImageSizeForAccessibilityContentSizeCategory", .bool(true)))
        }
        // ibtool leaves these out.
        _ = (attributes.string("animating"), attributes.string("animationDuration"), attributes.string("animationRepeatCount"))
        if let element = attributes.child("preferredSymbolConfiguration") {
            let reader = ElementReader(element)
            // ibtool leaves these out, at least for text styles.
            _ = reader.string("renderingMode")
            guard reader.child("fontDescription", key: "font").map({ $0.attributes["style"] != nil }) ?? true else {
                throw StoryboardError.unsupported("symbol configurations with a font")
            }
            _ = try reader.value("configurationType", in: ["pointSize": 0, "font": 0], default: 0)
            values.append(("UIPreferredSymbolConfiguration",
                           factory.symbolConfiguration(try symbolConfiguration(reader, scale: "scale"))))
            try reader.finish()
        }
        return values
    }

    func symbolConfiguration(_ reader: ElementReader, scale: String) throws -> SymbolConfigurationValue {
        SymbolConfigurationValue(
            scale: try reader.value(scale, in: ["default": -1, "small": 1, "medium": 2, "large": 3], default: 0),
            pointSize: try reader.number("pointSize") ?? 0,
            weight: try reader.value("weight", in: [
                "ultraLight": 1, "thin": 2, "light": 3, "regular": 4, "medium": 5, "semibold": 6, "bold": 7, "heavy": 8,
                "black": 9,
            ], default: 0)
        )
    }

    // MARK: UIStackView

    static let stackAxes = ["horizontal": 0, "vertical": 1]
    static let stackDistributions = [
        "fill": 0, "fillEqually": 1, "fillProportionally": 2, "equalSpacing": 3, "equalCentering": 4,
    ]
    static let stackAlignments = [
        "fill": 0, "leading": 1, "top": 1, "firstBaseline": 2, "center": 3, "trailing": 4, "bottom": 4, "lastBaseline": 5,
    ]

    func stackView(_ attributes: ElementReader, _ node: InterfaceNode) throws -> Values {
        let arranged = node.subviews.map(\.object)
        // ibtool ignores this one, and looks at the margins instead.
        _ = attributes.string("layoutMarginsRelativeArrangement")
        let hasMargins = node.element.child("edgeInsets", key: "layoutMargins") != nil
        return (arranged.isEmpty ? [] : [
            ("UIStackViewArrangedSubviews", factory.array(arranged.map { .object($0) })),
        ]) + [
            ("UIStackViewAxis", .integer(Int64(try attributes.value("axis", in: Self.stackAxes, default: 0)))),
            ("UIStackViewDistribution", .integer(Int64(try attributes.value(
                "distribution", in: Self.stackDistributions, default: 0
            )))),
            ("UIStackViewAlignment", .integer(Int64(try attributes.value("alignment", in: Self.stackAlignments, default: 0)))),
            ("UIStackViewSpacing", .double(try attributes.number("spacing") ?? 0)),
            ("UIStackViewBaselineRelative", .bool(try attributes.bool("baselineRelativeArrangement", default: false))),
            ("UIStackViewLayoutMarginsRelative", .bool(hasMargins)),
        ]
    }
}
