import Foundation

/// The attributes of a storyboard element. Every attribute has to be taken by the code that
/// archives the element, so that nothing Xcode would archive is dropped silently.
final class AttributeReader {
    private let element: CoreDataModel.Element
    private var remaining: Set<String>

    init(_ element: CoreDataModel.Element, ignoring ignored: Set<String> = []) {
        self.element = element
        remaining = Set(element.attributes.keys).subtracting(ignored)
    }

    func string(_ name: String) -> String? {
        remaining.remove(name)
        return element.attributes[name]
    }

    func number(_ name: String) throws -> Double? {
        guard let text = string(name) else { return nil }
        guard let value = Double(text) else { throw invalid(name, text) }
        return value
    }

    func integer(_ name: String) throws -> Int64? {
        guard let text = string(name) else { return nil }
        guard let value = Int64(text) else { throw invalid(name, text) }
        return value
    }

    func bool(_ name: String, default fallback: Bool) throws -> Bool {
        switch string(name) {
        case nil: return fallback
        case "YES": return true
        case "NO": return false
        case let text?: throw invalid(name, text)
        }
    }

    /// The UIKit value of an enumeration's Interface Builder name.
    func value(_ name: String, in names: [String: Int], default fallback: Int) throws -> Int {
        guard let text = string(name) else { return fallback }
        guard let value = names[text] else {
            throw StoryboardError.unsupported("<\(element.name)> \(name)=\"\(text)\"")
        }
        return value
    }

    func finish() throws {
        guard let name = remaining.min() else { return }
        throw StoryboardError.unsupported("<\(element.name)> attribute \(name)=\"\(element.attributes[name] ?? "")\"")
    }

    private func invalid(_ name: String, _ text: String) -> StoryboardError {
        .invalid("<\(element.name)> \(name)=\"\(text)\"")
    }
}

/// The values UIKit's classes archive, in the order their `encode(with:)` writes them.
struct ViewNibValues {
    typealias Element = CoreDataModel.Element
    typealias Value = NibArchive.Value
    typealias Values = [(key: String, value: Value)]

    let factory: NibObjectFactory
    let resources: Resources

    private static let contentModes = [
        "scaleToFill": 0, "scaleAspectFit": 1, "scaleAspectFill": 2, "redraw": 3, "center": 4, "top": 5, "bottom": 6,
        "left": 7, "right": 8, "topLeft": 9, "topRight": 10, "bottomLeft": 11, "bottomRight": 12,
    ]
    private static let semanticContentAttributes = [
        "unspecified": 0, "playback": 1, "spatial": 2, "forceLeftToRight": 3, "forceRightToLeft": 4,
    ]

    // MARK: UIView

    /// What the nib's structure adds to a view's own attributes.
    struct Structure {
        var subviews: [NibArchive.Object] = []
        var constraints: [NibArchive.Object] = []
        var safeArea: NibArchive.Object?
        /// Whether Auto Layout places the view: a constraint names it or a stack view arranges it.
        var usesAutoLayout = false
    }

    // One branch per archived key, in UIView's order.
    // swiftlint:disable:next cyclomatic_complexity
    func view(_ element: Element, _ structure: Structure) throws -> Values {
        let attributes = AttributeReader(element, ignoring: [
            // Only for Interface Builder's canvas.
            "id", "key", "userLabel", "fixedFrame", "ambiguous", "misplaced",
        ])
        guard let frame = element.child("rect", key: "frame") else {
            throw StoryboardError.invalid("<\(element.name)> without a frame")
        }
        func side(_ name: String) throws -> Double {
            guard let value = frame.attributes[name].flatMap(Double.init) else {
                throw StoryboardError.invalid("frame without \(name)")
            }
            return value
        }
        let (x, y, width, height) = (try side("x"), try side("y"), try side("width"), try side("height"))
        var values: Values = [
            ("UIBounds", NibObjectFactory.geometry(0, 0, width, height)),
            ("UICenter", NibObjectFactory.geometry(x + width / 2, y + height / 2)),
        ]
        if !structure.subviews.isEmpty {
            values.append(("UISubviews", factory.array(structure.subviews.map { .object($0) }, mutable: true)))
        }
        try values += color(element, "backgroundColor", as: "UIBackgroundColor")
        values.append(("UIDeepDrawRect", .bool(true)))
        // UIImageView takes this from the image once it has a symbol configuration or shows its highlighted image.
        let isImageOpaque = element.child("preferredSymbolConfiguration") == nil
            && !(element.attributes["highlighted"] == "YES" && element.attributes["highlightedImage"] != nil)
        if try attributes.bool("opaque", default: true), isImageOpaque {
            values.append(("UIOpaque", .bool(true)))
        }
        if try attributes.bool("hidden", default: false) { values.append(("UIHidden", .bool(true))) }
        if let tag = try attributes.integer("tag"), tag != 0 { values.append(("UITag", .integer(tag))) }
        if try !attributes.bool("userInteractionEnabled", default: true) {
            values.append(("UIUserInteractionDisabled", .bool(true)))
        }
        if try attributes.bool("autoresizesSubviews", default: true) {
            values.append(("UIAutoresizeSubviews", .bool(true)))
        }
        values.append(("UIAutoresizingMask", .integer(Int64(try autoresizingMask(element)))))
        if let alpha = try attributes.number("alpha"), alpha != 1 { values.append(("UIAlpha", .float(Float(alpha)))) }
        if try !attributes.bool("clearsContextBeforeDrawing", default: true) {
            values.append(("UIClearsContextBeforeDrawing", .bool(false)))
        }
        let contentMode = try attributes.value("contentMode", in: Self.contentModes, default: 0)
        // topLeft is never archived.
        if contentMode != 0, contentMode != 9 { values.append(("UIContentMode", .integer(Int64(contentMode)))) }
        if try attributes.bool("clipsSubviews", default: false) { values.append(("UIClipsToBounds", .bool(true))) }
        try values += color(element, "tintColor", as: "UITintColor")
        if try !attributes.bool("translatesAutoresizingMaskIntoConstraints", default: true),
           structure.usesAutoLayout || (element.name == "stackView" && !structure.subviews.isEmpty) {
            values.append(("UIViewDoesNotTranslateAutoresizingMaskIntoConstraints", .bool(true)))
        }
        if !structure.constraints.isEmpty {
            values.append(("UIViewAutolayoutConstraints",
                           factory.array(structure.constraints.map { .object($0) }, mutable: true)))
        }
        if let guide = structure.safeArea {
            values.append(("UIViewLayoutGuides", factory.array([.object(guide)], mutable: true)))
        }
        for (key, name, standard) in [("Hugging", "Hugging", 250), ("CompressionResistance", "CompressionResistance", 750)] {
            let horizontal = try attributes.integer("horizontal\(name)Priority") ?? Int64(standard)
            let vertical = try attributes.integer("vertical\(name)Priority") ?? Int64(standard)
            if horizontal != standard || vertical != standard {
                values.append(("UIViewContent\(key)Priority", factory.string("{\(horizontal), \(vertical)}")))
            }
        }
        if element.name == "stackView" {
            values.append(("UIViewLayoutMargins", NibObjectFactory.geometry(0, 0, 0, 0)))
        }
        if try !attributes.bool("insetsLayoutMarginsFromSafeArea", default: true) {
            values.append(("UIViewInsetsLayoutMarginsFromSafeArea", .integer(0)))
        }
        let semantic = try attributes.value("semanticContentAttribute", in: Self.semanticContentAttributes, default: 0)
        values.append(("UIViewSemanticContentAttribute", .integer(Int64(semantic))))
        values.append(("UIViewLargeContentStoredProperties", .nil))

        switch element.name {
        case "label": try values += label(element, attributes)
        case "imageView": try values += imageView(element, attributes)
        case "stackView": try values += stackView(attributes, arranged: structure.subviews)
        default: break
        }
        try attributes.finish()
        return values
    }

    private func color(_ element: Element, _ key: String, as archiveKey: String) throws -> Values {
        guard let color = element.child("color", key: key) else { return [] }
        return [(archiveKey, factory.color(try ColorValue(color, resources: resources)))]
    }

    private func autoresizingMask(_ element: Element) throws -> Int {
        // Views without an <autoresizingMask> keep their left and top margins fixed.
        guard let mask = element.child("autoresizingMask", key: "autoresizingMask") else { return 36 }
        let attributes = AttributeReader(mask, ignoring: ["key"])
        var value = 0
        for (name, bit) in [("flexibleMinX", 1), ("widthSizable", 2), ("flexibleMaxX", 4), ("flexibleMinY", 8),
                            ("heightSizable", 16), ("flexibleMaxY", 32)]
        where try attributes.bool(name, default: false) { value |= bit }
        try attributes.finish()
        return value
    }

    // MARK: UILabel

    // One branch per archived key, in UILabel's order.
    // swiftlint:disable:next cyclomatic_complexity
    private func label(_ element: Element, _ attributes: AttributeReader) throws -> Values {
        var values: Values = []
        let text = attributes.string("text") ?? element.child("string", key: "text")?.text
        if let text { values.append(("UIText", factory.string(text))) }
        if try attributes.bool("adjustsFontForContentSizeCategory", default: false) {
            values.append(("UIAdjustsFontForContentSizeCategory", .bool(true)))
        }
        let font = try element.child("fontDescription", key: "fontDescription").map(FontValue.init) ?? .labelFont
        values.append(("UIFont", factory.font(font)))
        let textColor = try color(element, "textColor", as: "UITextColor")
        // <nil key="textColor"/> means UIKit's default color, as does no text color at all.
        values += textColor.isEmpty
            ? [("UITextColor", factory.color(ColorValue(components: .white(0, alpha: 1), systemName: "labelColor")))]
            : textColor
        if element.child("color", key: "highlightedColor") ?? element.child("nil", key: "highlightedColor") == nil {
            let black = ColorValue(components: .white(0, alpha: 1), systemName: "blackColor")
            values.append(("UIHighlightedColor", factory.color(black)))
        }
        try values += color(element, "highlightedColor", as: "UIHighlightedColor")
        try values += color(element, "shadowColor", as: "UIShadowColor")
        let offset = element.child("size", key: "shadowOffset")?.attributes
        values.append(("UIShadowOffset", NibObjectFactory.geometry(
            offset?["width"].flatMap(Double.init) ?? 0, offset?["height"].flatMap(Double.init) ?? -1
        )))
        if let lines = try attributes.integer("numberOfLines"), lines != 1 {
            values.append(("UINumberOfLines", .integer(lines)))
        }
        let lineBreakMode = try attributes.value("lineBreakMode", in: [
            "wordWrap": 0, "characterWrap": 1, "clip": 2, "headTruncation": 3, "tailTruncation": 4, "middleTruncation": 5,
        ], default: 4)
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
        values.append(("UITextAlignment", .integer(Int64(alignment))))
        if try !attributes.bool("enabled", default: true) { values.append(("UIEnabled", .bool(false))) }
        if minimumScale != 0 { values.append(("UIMinimumScaleFactor", .float(Float(minimumScale)))) }
        if try attributes.bool("adjustsLetterSpacingToFitWidth", default: false) {
            values.append(("UIAdjustsLetterSpacingToFit", .bool(true)))
        }
        if let width = try attributes.number("preferredMaxLayoutWidth"), width != 0 {
            values.append(("UIPreferredMaxLayoutWidth", .float(Float(width))))
        }
        values.append(("UIDisableUpdateTextColorOnTraitCollectionChange", .bool(element.child("nil", key: "textColor") == nil)))
        return values
    }

    // MARK: UIImageView

    private func imageView(_ element: Element, _ attributes: AttributeReader) throws -> Values {
        var values: Values = []
        func isSystem(_ catalog: String?) throws -> Bool {
            guard let catalog else { return false }
            guard catalog == "system" else { throw StoryboardError.unsupported("image catalog \(catalog)") }
            return true
        }
        let system = try isSystem(attributes.string("catalog"))
        if let name = attributes.string("image") {
            values.append(("UIImage", factory.image(ImageValue(name: name, isSystem: system))))
        } else if let reference = element.child("imageReference", key: "image") {
            let reader = AttributeReader(reference, ignoring: ["key"])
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
        if let element = element.child("preferredSymbolConfiguration") {
            guard element.children.isEmpty else { throw StoryboardError.unsupported("symbol configurations with a font") }
            let reader = AttributeReader(element, ignoring: ["key"])
            _ = try reader.value("configurationType", in: ["pointSize": 0, "font": 0], default: 0)
            values.append(("UIPreferredSymbolConfiguration",
                           factory.symbolConfiguration(try symbolConfiguration(reader, scale: "scale"))))
            try reader.finish()
        }
        return values
    }

    private func symbolConfiguration(_ reader: AttributeReader, scale: String) throws -> SymbolConfigurationValue {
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

    private func stackView(_ attributes: AttributeReader, arranged: [NibArchive.Object]) throws -> Values {
        // ibtool ignores this one.
        _ = attributes.string("layoutMarginsRelativeArrangement")
        return (arranged.isEmpty ? [] : [
            ("UIStackViewArrangedSubviews", factory.array(arranged.map { .object($0) })),
        ]) + [
            ("UIStackViewAxis", .integer(Int64(try attributes.value(
                "axis", in: ["horizontal": 0, "vertical": 1], default: 0
            )))),
            ("UIStackViewDistribution", .integer(Int64(try attributes.value("distribution", in: [
                "fill": 0, "fillEqually": 1, "fillProportionally": 2, "equalSpacing": 3, "equalCentering": 4,
            ], default: 0)))),
            ("UIStackViewAlignment", .integer(Int64(try attributes.value("alignment", in: [
                "fill": 0, "leading": 1, "top": 1, "firstBaseline": 2, "center": 3, "trailing": 4, "bottom": 4,
                "lastBaseline": 5,
            ], default: 0)))),
            ("UIStackViewSpacing", .double(try attributes.number("spacing") ?? 0)),
            ("UIStackViewBaselineRelative", .bool(try attributes.bool("baselineRelativeArrangement", default: false))),
            ("UIStackViewLayoutMarginsRelative", .bool(false)),
        ]
    }
}

// MARK: - Images

/// `UIImageNibPlaceholder`: an image the app looks up by name at run time.
struct ImageValue: Hashable {
    var name: String
    /// An SF Symbol.
    var isSystem: Bool
    var renderingMode = 0
    var configuration = SymbolConfigurationValue()
}

/// `UIImageSymbolConfiguration`; zero means unspecified.
struct SymbolConfigurationValue: Hashable {
    var scale = 0
    var pointSize = 0.0
    var weight = 0
}

extension NibObjectFactory {
    func image(_ image: ImageValue) -> Value {
        shared("image \(image)") {
            // ibtool compiles the storyboard on its own, without the asset catalog: it writes 1x1.
            let side: Float = image.isSystem ? 0 : 1
            var values: [(key: String, value: Value)] = [
                ("UIImageWidth", .float(side)),
                ("UIImageHeight", .float(side)),
                ("UIResourceName", string(image.name)),
                ("UISystemSymbolResourceName", image.isSystem ? string(image.name) : .nil),
            ]
            if image.renderingMode != 0 { values.append(("UIRenderingMode", .integer(Int64(image.renderingMode)))) }
            let configuration = image.configuration
            values.append(("UISymbolImageConfiguration",
                           configuration == SymbolConfigurationValue() ? .nil : symbolConfiguration(configuration)))
            values.append(("UIResourceCatalogName", .nil))
            return Object("UIImageNibPlaceholder", values)
        }
    }

    func symbolConfiguration(_ configuration: SymbolConfigurationValue) -> Value {
        shared("symbol configuration \(configuration)") {
            var values: [(key: String, value: Value)] = []
            if configuration.scale != 0 { values.append(("UISymbolScale", .integer(Int64(configuration.scale)))) }
            if configuration.pointSize != 0 { values.append(("UIPointSize", .float(Float(configuration.pointSize)))) }
            if configuration.weight != 0 { values.append(("UISymbolWeight", .integer(Int64(configuration.weight)))) }
            return Object("UIImageSymbolConfiguration", values)
        }
    }
}
