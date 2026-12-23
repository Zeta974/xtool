import Foundation

/// A storyboard `<fontDescription>` as UIKit archives it (a `UIFont`).
struct FontValue: Hashable {
    enum Kind: Hashable {
        /// `UIFont.systemFont(ofSize:weight:)`, by its CoreText usage.
        case system(usage: String)
        case boldSystem
        /// The font bars use for a title, at its default size: a variant of a text style's.
        case barTitle(String)
        case italicSystem
        case textStyle(String)
        case named
        /// A font the simulator doesn't have, such as one of the app.
        case missing
    }

    var kind: Kind
    var name: String
    /// nil for text styles, whose size depends on the user's settings.
    var pointSize: Double?
    /// `UIFontTraits`: 1 italic, 2 bold, 4 thin, 8 light, 16 ultra light.
    var traits: Int
    /// `NSSize`.
    var archivedSize: Double
    /// The size at the default content size category.
    var nominalSize: Double

    /// The font of a label that names none.
    static let labelFont = system(size: 17)

    /// The font of styled text that names none.
    static let plainText = FontValue(kind: .named, name: "Helvetica", pointSize: 12, traits: 0, archivedSize: 12, nominalSize: 12)

    static func system(size: Double) -> FontValue {
        FontValue(kind: .system(usage: "CTFontRegularUsage"), name: ".SFUI-Regular", pointSize: size, traits: 0,
                  archivedSize: size, nominalSize: size)
    }

    static func boldSystem(size: Double) -> FontValue {
        FontValue(kind: .boldSystem, name: ".SFUI-Bold", pointSize: size, traits: 2, archivedSize: size, nominalSize: size)
    }

    static func largeBarTitle(style: String, size: Double) -> FontValue {
        FontValue(kind: .barTitle("UICTFontTextStyle\(style)"), name: ".SFUI-Bold", pointSize: size, traits: 2,
                  archivedSize: size, nominalSize: size)
    }

    static func barTitle(style: String, size: Double, archivedSize: Double) -> FontValue {
        FontValue(kind: .barTitle("UICTFontTextStyle\(style)"), name: ".SFUI-Semibold", pointSize: size, traits: 2,
                  archivedSize: archivedSize, nominalSize: size)
    }

    /// The `<font>` of a piece of styled text.
    init(textFont element: CoreDataModel.Element) throws {
        let metaFont = element.attributes["metaFont"]
        guard let size = element.attributes["size"].flatMap(Double.init) ?? (metaFont == "message" ? 13 : nil) else {
            throw StoryboardError.unsupported("a font without a size")
        }
        switch metaFont {
        case "system", "message", "menu": self = .system(size: size)
        case "systemBold": self = .boldSystem(size: size)
        case let name? where name.hasPrefix("system"):
            let suffix = name.dropFirst("system".count)
            guard let weight = Self.weights[suffix.prefix(1).lowercased() + suffix.dropFirst()] else {
                throw StoryboardError.unsupported("the font \(name)")
            }
            self = .system(weight, size: size)
        case nil:
            guard let name = element.attributes["name"] else { throw StoryboardError.unsupported("a font without a name") }
            self = .named(name, size: size)
        case let name?: throw StoryboardError.unsupported("the font \(name)")
        }
    }

    /// Weight name → font name suffix, CoreText usage, traits.
    private static let weights: [String: (suffix: String, usage: String, traits: Int)] = [
        "ultraLight": ("Ultralight", "CTFontUltraLightUsage", 16),
        "thin": ("Thin", "CTFontThinUsage", 4),
        "light": ("Light", "CTFontLightUsage", 8),
        "regular": ("Regular", "CTFontRegularUsage", 0),
        "medium": ("Medium", "CTFontMediumUsage", 0),
        "semibold": ("Semibold", "CTFontDemiUsage", 2),
        "heavy": ("Heavy", "CTFontHeavyUsage", 2),
        "black": ("Black", "CTFontBlackUsage", 2),
    ]

    /// Text style → size at the smallest content size category, which ibtool archives, and at the default one.
    private static let textStyleSizes: [String: (smallest: Double, standard: Double)] = [
        "UICTFontTextStyleTitle0": (31, 34), "UICTFontTextStyleTitle1": (25, 28), "UICTFontTextStyleTitle2": (19, 22),
        "UICTFontTextStyleTitle3": (17, 20), "UICTFontTextStyleHeadline": (14, 17), "UICTFontTextStyleSubhead": (12, 15),
        "UICTFontTextStyleBody": (14, 17), "UICTFontTextStyleCallout": (13, 16), "UICTFontTextStyleFootnote": (12, 13),
        "UICTFontTextStyleCaption1": (11, 12), "UICTFontTextStyleCaption2": (11, 11),
    ]

    private init(kind: Kind, name: String, pointSize: Double?, traits: Int, archivedSize: Double, nominalSize: Double) {
        self.kind = kind
        self.name = name
        self.pointSize = pointSize
        self.traits = traits
        self.archivedSize = archivedSize
        self.nominalSize = nominalSize
    }

    private static func named(_ name: String, size: Double) -> FontValue {
        let name = SystemFonts.replacements[name] ?? name
        // UIKit knows nothing about a font it doesn't have, not even whether it's bold.
        let traits = SystemFonts.traits[name]
        return FontValue(kind: traits == nil ? .missing : .named, name: name, pointSize: size, traits: traits ?? 0,
                         archivedSize: size, nominalSize: size)
    }

    private static func system(_ weight: (suffix: String, usage: String, traits: Int), size: Double) -> FontValue {
        FontValue(kind: .system(usage: weight.usage), name: ".SFUI-\(weight.suffix)", pointSize: size, traits: weight.traits,
                  archivedSize: size, nominalSize: size)
    }

    init(_ element: CoreDataModel.Element) throws {
        let attributes = ElementReader(element)
        if let style = attributes.string("style") {
            guard let size = Self.textStyleSizes[style] else { throw StoryboardError.unsupported("text style \(style)") }
            let isBold = style == "UICTFontTextStyleHeadline"
            kind = .textStyle(style)
            name = isBold ? ".SFUI-Semibold" : ".SFUI-Regular"
            traits = isBold ? 2 : 0
            archivedSize = size.smallest
            nominalSize = size.standard
            try attributes.finish()
            return
        }
        guard let size = try attributes.number("pointSize") else {
            throw StoryboardError.unsupported("a font without a size")
        }
        pointSize = size
        archivedSize = size
        nominalSize = size
        let weight = attributes.string("weight")
        switch attributes.string("type") {
        case "boldSystem",
             "system" where weight == "bold":
            (kind, name, traits) = (.boldSystem, ".SFUI-Bold", 2)
        case "italicSystem":
            (kind, name, traits) = (.italicSystem, ".SFUI-RegularItalic", 1)
        case "system":
            guard let weight = Self.weights[weight ?? "regular"] else {
                throw StoryboardError.unsupported("font weight \(weight ?? "")")
            }
            (kind, name, traits) = (.system(usage: weight.usage), ".SFUI-\(weight.suffix)", weight.traits)
        case nil:
            guard let fontName = attributes.string("name") else { throw StoryboardError.unsupported("a font without a name") }
            _ = attributes.string("family")
            self = .named(fontName, size: size)
        case let type?:
            throw StoryboardError.unsupported("font type \(type)")
        }
        try attributes.finish()
    }
}

extension NibObjectFactory {
    func font(_ font: FontValue) -> Value {
        shared("font \(font)") {
            var values: [(key: String, value: Value)] = [("UIFontName", string(font.name))]
            if case .textStyle(let style) = font.kind {
                values.append(("UIIBTextStyle", string(style)))
            } else {
                values.append(("UIFontDescriptor", fontDescriptor(font)))
            }
            var isSystem = true
            if [.named, .missing].contains(font.kind) { isSystem = false }
            values.append(("UIFontPointSize", .double(font.pointSize ?? 0)))
            if font.kind != .missing {
                values += [
                    ("UIFontTextStyleForScaling", .nil), ("UIFontPointSizeForScaling", .double(0)),
                    ("UIFontMaximumPointSizeAfterScaling", .double(0)),
                ]
            }
            values += [
                ("UIFontTraits", .integer(Int64(font.traits))),
                ("UISystemFont", .bool(isSystem)),
                ("NSName", string(font.name)),
                ("NSSize", .double(font.archivedSize)),
            ]
            return Object("UIFont", values)
        }
    }

    private func fontDescriptor(_ font: FontValue) -> Value {
        // Dictionary entries in the order Foundation enumerates them.
        var entries: [Value] = []
        var mutable = false
        var options: Int64 = 0x8000_8404
        let usage = string("NSCTFontUIUsageAttribute")
        switch font.kind {
        case .system(let name):
            entries = [usage, string(name)]
        case .boldSystem:
            mutable = true
            entries = [usage, string("CTFontEmphasizedUsage"),
                       string("NSCTFontUIUsageOverrideAttribute"), string("CTFontBoldUsage")]
        case .barTitle(let name):
            entries = [string("NSCTFontSizeCategoryAttribute"), self.number(integer: 3), usage, string(name)]
        case .italicSystem:
            entries = [string("NSCTFontTraitsAttribute"),
                       dictionary([string("NSCTFontSymbolicTrait"), number(integer: 1)]),
                       usage, string("CTFontObliqueUsage")]
        case .named, .textStyle, .missing:
            options = font.kind == .missing ? 0 : 0x8000_0000
            entries = [string("NSFontNameAttribute"), string(font.name)]
        }
        entries += [string("NSFontSizeAttribute"), number(font.pointSize ?? font.archivedSize)]
        return .object(Object("UIFontDescriptor", [
            ("UIFontDescriptorAttributes", dictionary(entries, mutable: mutable)),
            ("UIFontDescriptorOptions", .integer(options)),
        ]))
    }
}
