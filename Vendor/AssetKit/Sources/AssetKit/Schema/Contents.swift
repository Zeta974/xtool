import Foundation

enum Idiom: String, Codable, Sendable, Hashable {
    case universal
    case iphone
    case ipad
    case mac
    case tv
    case watch
    case car
    case marketing = "ios-marketing"

    var rawValueByte: UInt16 {
        switch self {
        case .universal: return 0
        case .iphone: return 1
        case .ipad: return 2
        case .tv: return 3
        case .car: return 4
        case .watch: return 5
        case .marketing: return 6
        case .mac: return 7
        }
    }

    /// The idioms actool compiles image and color entries for on iOS. It
    /// drops entries for any other idiom (`watch`, `vision`, ...) without
    /// a diagnostic.
    static let iOS: Set<Idiom> = [.universal, .iphone, .ipad]
}

private enum IdiomCodingKey: String, CodingKey {
    case idiom
}

extension KeyedDecodingContainer {
    /// Decodes an array of per-idiom entries, keeping only those for
    /// ``Idiom/iOS``. Entries for idioms AssetKit doesn't know (like
    /// `vision`) are skipped too, instead of failing the whole asset.
    func decodeIOSEntries<Entry: Decodable>(_ type: Entry.Type, forKey key: Key) throws -> [Entry] {
        var list = try nestedUnkeyedContainer(forKey: key)
        var entries: [Entry] = []
        while !list.isAtEnd {
            let entryDecoder = try list.superDecoder()
            let idiom = try entryDecoder.container(keyedBy: IdiomCodingKey.self)
                .decodeIfPresent(String.self, forKey: .idiom)
            // Without an idiom, let `Entry` report the error.
            if let idiom, Idiom(rawValue: idiom).map(Idiom.iOS.contains) != true { continue }
            entries.append(try Entry(from: entryDecoder))
        }
        return entries
    }
}

enum Scale: String, Codable, Sendable, Hashable {
    case x1 = "1x"
    case x2 = "2x"
    case x3 = "3x"

    var factor: Int {
        switch self {
        case .x1: return 1
        case .x2: return 2
        case .x3: return 3
        }
    }

    var rawValueByte: UInt16 { UInt16(factor) }
}

enum Gamut: String, Codable, Sendable, Hashable {
    case sRGB
    case displayP3 = "display-P3"

    /// CoreUI's per-rendition colorSpaceID (stored in the CSI header). Values
    /// derived from actool's reference Assets.car (Xcode 26 / CoreUI 970):
    /// sRGB renditions carry colorSpaceID=1, display-P3 carries 2.
    var colorSpaceID: UInt8 {
        switch self {
        case .sRGB: return 1
        case .displayP3: return 2
        }
    }

    /// Token used in the rendition key's appearance-adjacent slot. Distinct
    /// from `colorSpaceID` because CoreUI's KEYFORMAT no longer encodes
    /// display-gamut as a top-level key (the slot is gone in v1), but this
    /// value is retained for any internal callers that still distinguish.
    var rawValueByte: UInt16 {
        switch self {
        case .sRGB: return 0
        case .displayP3: return 1
        }
    }
}

struct Appearance: Codable, Sendable, Hashable {
    var appearance: String
    var value: String

    static func keyValue(_ appearances: [Appearance]?) -> UInt16 {
        let appearances = appearances ?? []
        let luminosity = appearances.first { $0.appearance == "luminosity" }?.value
        let highContrast = appearances.contains { $0.appearance == "contrast" && $0.value == "high" }
        switch (luminosity, highContrast) {
        case ("dark", false): return 1
        case ("dark", true): return 3
        case ("light", false): return 4
        case ("light", true): return 5
        case ("tinted", _): return 10
        case (_, true): return 2
        case (_, false): return 0
        }
    }
}

struct CatalogContents: Codable, Sendable {
    struct Info: Codable, Sendable {
        var version: Int
        var author: String
    }
    var info: Info
}

struct FolderContents: Codable, Sendable {
    struct Properties: Codable, Sendable {
        var providesNamespace: Bool?

        enum CodingKeys: String, CodingKey {
            case providesNamespace = "provides-namespace"
        }
    }
    var properties: Properties?
}

/// A `.dataset` (NSDataAsset): one file per idiom, kept as is.
struct DataSetContents: Codable, Sendable {
    struct DataEntry: Codable, Sendable {
        var filename: String
        var idiom: Idiom
        /// The file's type, when Xcode's inspector sets one ("public.json").
        var universalTypeIdentifier: String?

        enum CodingKeys: String, CodingKey {
            case filename, idiom
            case universalTypeIdentifier = "universal-type-identifier"
        }
    }

    var data: [DataEntry]
    var info: CatalogContents.Info
}

/// A `.symbolset` (custom SF Symbol): one template, or one per layout direction.
struct SymbolSetContents: Codable, Sendable {
    struct Symbol: Codable, Sendable {
        var idiom: Idiom
        var filename: String?
        var languageDirection: String?

        enum CodingKeys: String, CodingKey {
            case idiom, filename
            case languageDirection = "language-direction"
        }

        /// CoreUI's number for the layout direction; 0 for either.
        var direction: UInt16 {
            languageDirection.flatMap { VariantTraits.layoutDirections[$0] } ?? 0
        }
    }

    struct Properties: Codable, Sendable {
        var symbolRenderingIntent: String?

        enum CodingKeys: String, CodingKey {
            case symbolRenderingIntent = "symbol-rendering-intent"
        }
    }

    var symbols: [Symbol]
    var info: CatalogContents.Info
    var properties: Properties?

    /// Xcode's "Render As" setting, as CoreUI stores it.
    var renderingMode: UInt32 {
        switch properties?.symbolRenderingIntent {
        case "template": 1
        case "multicolor": 2
        case "hierarchical": 3
        default: 0
        }
    }
}

struct ImageSetContents: Codable, Sendable {
    struct Image: Codable, Sendable {
        var idiom: Idiom
        var scale: Scale?
        var filename: String?
        var appearances: [Appearance]?
        var displayGamut: Gamut?
        /// Xcode's Slices setting (resizable image).
        var resizing: Resizing?
        /// Xcode's Alignment insets, in pixels of this file.
        var alignmentInsets: Insets?
        // See `VariantTraits`.
        var locale: String?
        var languageDirection: String?
        var widthClass: String?
        var heightClass: String?
        var memory: String?
        var graphicsFeatureSet: String?
        var subtype: String?

        enum CodingKeys: String, CodingKey {
            case idiom, scale, filename, appearances, resizing, locale, memory, subtype
            case languageDirection = "language-direction"
            case widthClass = "width-class"
            case heightClass = "height-class"
            case graphicsFeatureSet = "graphics-feature-set"
            case displayGamut = "display-gamut"
            case alignmentInsets = "alignment-insets"
        }
    }
    /// Insets in pixels of the file they belong to.
    struct Insets: Codable, Sendable {
        var top: Int?
        var bottom: Int?
        var left: Int?
        var right: Int?
    }
    struct Resizing: Codable, Sendable {
        struct Center: Codable, Sendable {
            /// "stretch" or "tile".
            var mode: String?
            var width: Int?
            var height: Int?
        }
        /// "9-part", "3-part-horizontal" or "3-part-vertical".
        var mode: String
        var capInsets: Insets?
        var center: Center?

        enum CodingKeys: String, CodingKey {
            case mode, center
            case capInsets = "cap-insets"
        }
    }
    struct Properties: Codable, Sendable {
        /// Xcode's "Render As" setting: "template", "original", or absent for "Default".
        var templateRenderingIntent: String?
        /// "Preserve Vector Data" for a PDF: actool then keeps the PDF as the
        /// image's own vector rendition and flags its bitmaps as such.
        var preservesVectorRepresentation: Bool?

        enum CodingKeys: String, CodingKey {
            case templateRenderingIntent = "template-rendering-intent"
            case preservesVectorRepresentation = "preserves-vector-representation"
        }
    }

    var images: [Image]
    var info: CatalogContents.Info
    var properties: Properties?

    enum CodingKeys: String, CodingKey {
        case images, info, properties
    }

    var templateRenderingMode: TemplateRenderingMode {
        switch properties?.templateRenderingIntent {
        case "template": .template
        case "original": .original
        default: .automatic
        }
    }
}

extension ImageSetContents {
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        images = try c.decodeIOSEntries(Image.self, forKey: .images)
        info = try c.decode(CatalogContents.Info.self, forKey: .info)
        properties = try c.decodeIfPresent(Properties.self, forKey: .properties)
    }
}

/// CoreUI's template rendering mode, stored in bits 3...5 of a CSI header's
/// renditionFlags. actool writes 2 (`automatic`, flags 0x10) for an image set's
/// "Render As: Default" and 1 (`template`, flags 0x08) for "Template Image";
/// iOS then tints a template image with the foreground color, as
/// `UIImage.RenderingMode.alwaysTemplate` would.
enum TemplateRenderingMode: UInt32, Sendable {
    case original = 0
    case template = 1
    case automatic = 2

    var renditionFlags: UInt32 { rawValue << 3 }
}

struct AppIconContents: Codable, Sendable {
    struct Image: Codable, Sendable {
        /// Absent in the single-size format Xcode 14+ writes
        /// (`{"platform": "ios", "size": "1024x1024"}`); decoded as `.universal`.
        var idiom: Idiom
        var size: String
        var scale: Scale?
        var filename: String?
        var role: String?
        var subtype: String?
        var platform: String?
        /// Dark / tinted variants (iOS 18+). Absent for the default ("Any") icon.
        var appearances: [Appearance]?

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            idiom = try c.decodeIfPresent(Idiom.self, forKey: .idiom) ?? .universal
            size = try c.decode(String.self, forKey: .size)
            scale = try c.decodeIfPresent(Scale.self, forKey: .scale)
            filename = try c.decodeIfPresent(String.self, forKey: .filename)
            role = try c.decodeIfPresent(String.self, forKey: .role)
            subtype = try c.decodeIfPresent(String.self, forKey: .subtype)
            platform = try c.decodeIfPresent(String.self, forKey: .platform)
            appearances = try c.decodeIfPresent([Appearance].self, forKey: .appearances)
        }

        var pointSize: (Double, Double)? {
            let parts = size.split(separator: "x")
            guard parts.count == 2,
                  let w = Double(parts[0]),
                  let h = Double(parts[1]) else { return nil }
            return (w, h)
        }

        /// A single 1024x1024 master that actool expands into every size the
        /// target needs: universal idiom, no scale (or 1x).
        var isSingleSizeMaster: Bool {
            idiom == .universal && (scale ?? .x1) == .x1 && pointSize.map { $0 == (1024, 1024) } == true
        }
    }
    var images: [Image]
    var info: CatalogContents.Info
}

struct ColorSetContents: Codable, Sendable {
    struct ColorEntry: Codable, Sendable {
        var idiom: Idiom
        var appearances: [Appearance]?
        var displayGamut: Gamut?
        var locale: String?
        /// Absent for an entry left at Xcode's default, like a new project's
        /// AccentColor (which then follows the system accent). actool compiles
        /// nothing for such an entry.
        var color: Color?

        enum CodingKeys: String, CodingKey {
            case idiom, appearances, color, locale
            case displayGamut = "display-gamut"
        }
    }

    struct Color: Codable, Sendable {
        /// Absent when the color points at a system color (`reference`).
        var colorSpace: String?
        var components: Components?
        /// A system color name, e.g. "systemTealColor" or "labelColor"
        /// (Content: System in Xcode's color set inspector).
        var reference: String?
        /// "ios" or "osx" for a system color reference.
        var platform: String?

        enum CodingKeys: String, CodingKey {
            case colorSpace = "color-space"
            case components, reference, platform
        }

        static let colorSpaceIDs: [String: UInt32] = [
            "srgb": 1,
            "gray-gamma-22": 2,
            "display-p3": 3,
            "extended-srgb": 4,
            "extended-linear-srgb": 5,
            "extended-gray": 6,
        ]

        func colorSpaceID() throws -> UInt32 {
            guard let colorSpace else { throw XCAssetCompilerError.invalidColorComponent("missing color-space") }
            guard let id = Self.colorSpaceIDs[colorSpace] else {
                throw XCAssetCompilerError.unsupportedColorSpace(colorSpace)
            }
            return id
        }

        /// The CoreUI color body for this entry: its components, or for a
        /// system color reference, the name plus actool's fallback value.
        func body(appearances: [Appearance]? = nil) throws -> ColorBody {
            if let reference {
                let fallback = SystemColors.fallback(for: reference, appearances: appearances ?? [])
                return ColorBody(
                    components: fallback.components,
                    colorSpaceID: fallback.colorSpaceID,
                    systemColorName: reference
                )
            }
            return ColorBody(components: try values(), colorSpaceID: try colorSpaceID())
        }

        func values() throws -> [Double] {
            func parse(_ s: String?, _ name: String) throws -> Double {
                guard let s else { throw XCAssetCompilerError.invalidColorComponent("missing \(name)") }
                if s.hasPrefix("0x") || s.hasPrefix("0X") {
                    guard let n = UInt8(s.dropFirst(2), radix: 16) else {
                        throw XCAssetCompilerError.invalidColorComponent(s)
                    }
                    return Double(n) / 255
                }
                if s.contains(".") {
                    // actool reads decimal components as 32-bit floats (0.9 is
                    // stored as 0.8999999761581421); integer and hex ones divide
                    // in double precision (51 -> exactly 0.2).
                    guard let n = Float(s) else { throw XCAssetCompilerError.invalidColorComponent(s) }
                    return Double(n)
                }
                guard let n = Int(s) else { throw XCAssetCompilerError.invalidColorComponent(s) }
                return Double(n) / 255
            }
            guard let c = components else { throw XCAssetCompilerError.invalidColorComponent("missing components") }
            if ["gray-gamma-22", "extended-gray"].contains(colorSpace) {
                return [try parse(c.white, "white"), try parse(c.alpha, "alpha")]
            }
            return [try parse(c.red, "red"), try parse(c.green, "green"), try parse(c.blue, "blue"), try parse(c.alpha, "alpha")]
        }

        struct Components: Codable, Sendable {
            var red: String?
            var green: String?
            var blue: String?
            var white: String?
            var alpha: String?
        }
    }

    var colors: [ColorEntry]
    var info: CatalogContents.Info

    enum CodingKeys: String, CodingKey {
        case colors, info
    }
}

extension ColorSetContents {
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        colors = try c.decodeIOSEntries(ColorEntry.self, forKey: .colors)
        info = try c.decode(CatalogContents.Info.self, forKey: .info)
    }
}
