import Foundation

/// Packed rendition key matching `v1KeyFormat` (CoreUI 970, 10 attributes).
///
/// Encoded as a sequence of little-endian `UInt16` tokens, one per attribute,
/// in the order declared by `KEYFORMAT`. The pair `(attributeID, attributeValue)`
/// is implicit: the position in the tuple selects which attribute the token
/// belongs to. Total size is 20 bytes (10 u16 tokens).
struct RenditionKey: Hashable, Sendable {
    var appearance: UInt16
    var localization: UInt16
    var scale: UInt16
    var idiom: UInt16
    var subtype: UInt16
    var dimension2: UInt16
    var displayGamut: UInt16
    var identifier: UInt16
    var element: UInt16
    var part: UInt16
    // Only in the keys of a catalog with symbols (see `keyFormat(for:)`).
    var glyphWeight: UInt16 = 0
    var glyphSize: UInt16 = 0
    var deploymentTarget: UInt16 = 0
    var layoutDirection: UInt16 = 0

    /// CoreUI element IDs that v1 emits. Values dumped from reference
    /// `Assets.car` produced by actool (Xcode 26 / CoreUI 970).
    enum Element: UInt16 {
        /// Element used by `.image`, `.appIcon` and `.color` renditions. The
        /// category is differentiated by `Part` below.
        case bitmap = 85
    }

    /// CoreUI part IDs that v1 emits.
    enum Part: UInt16 {
        /// Used by SpringBoard's icon-render pipeline (`.appiconset`).
        case appIcon = 220
        /// A single-size app icon's multi-sized image.
        case multiSizedImage = 218
        /// Used by UIImage(named:) for generic `.imageset` assets.
        case image = 181
        /// Slot for preserved-source vector renditions (SVG). Reference
        /// `actool` output places the SVG source rendition under this part
        /// rather than `image`; bitmap variants rasterised from the SVG
        /// (which `UIImage(named:)` actually returns) live under `image`.
        case vectorSource = 42
        case color = 217
        /// A symbol's outlines.
        case glyph = 59
    }

    init(rendition: Rendition) {
        defer {
            if let symbol = rendition.symbol {
                glyphWeight = symbol.weight.rawValue
                glyphSize = symbol.size.rawValue
                dimension2 = symbol.bitmapIndex
                deploymentTarget = SymbolKey.deploymentTarget
                layoutDirection = symbol.direction
            }
        }
        self.appearance = rendition.appearance
        self.localization = 0
        self.scale = rendition.scale?.rawValueByte ?? 0
        self.idiom = rendition.idiom.rawValueByte
        self.subtype = 0
        self.displayGamut = rendition.gamut == .displayP3 ? 1 : 0
        self.identifier = UInt16(FacetKeys.nameHash(rendition.name) & 0xFFFF)
        switch rendition.body {
        case .bitmap(let body):
            self.element = Element.bitmap.rawValue
            switch body.kind {
            case .appIcon:
                self.part = Part.appIcon.rawValue
                // Dimension2 is the appicon "Icon Index" slot: it tells the
                // sizes of one appiconset apart.
                self.dimension2 = body.iconIndex
            case .image:
                self.part = Part.image.rawValue
                // Generic image assets don't use Dimension2 at all.
                self.dimension2 = 0
                self.scale = Self.bitmapScale(rendition.scale)
            }
        case .data:
            // Same category as an image set's files, at scale 1.
            self.element = Element.bitmap.rawValue
            self.part = Part.image.rawValue
            self.scale = 1
            self.dimension2 = 0
        case .glyph:
            self.element = Element.bitmap.rawValue
            self.part = Part.glyph.rawValue
            self.scale = 1
            self.dimension2 = 0
        case .multiSized:
            self.element = Element.bitmap.rawValue
            self.part = Part.multiSizedImage.rawValue
            self.scale = 1
            self.dimension2 = 0
        case .color:
            self.element = Element.bitmap.rawValue
            self.part = Part.color.rawValue
            self.scale = 1
            self.dimension2 = 0
        case .preservedSource(let body):
            self.element = Element.bitmap.rawValue
            self.dimension2 = 0
            switch body.format {
            case .svg:
                // SVG source renditions occupy the dedicated vector-source
                // part; bitmap variants rasterised from the SVG (when the
                // compiler emits them) would use Part.image instead.
                self.part = Part.vectorSource.rawValue
            case .pdf(let preserved):
                // actool (Xcode 26.6): a preserved PDF is the image's vector
                // representation at scale 1; otherwise the PDF sits with the
                // image's files at scale 0, where bitmap lookups never land.
                self.part = preserved ? Part.vectorSource.rawValue : Part.image.rawValue
                self.scale = preserved ? 1 : 0
            case .jpeg:
                // JPEG sits in the generic-image lookup category — CoreUI
                // decodes the JPG body itself at runtime and returns the
                // resulting bitmap from UIImage(named:).
                self.part = Part.image.rawValue
                self.scale = Self.bitmapScale(rendition.scale)
            }
        }
    }

    /// An image without a scale ("single scale" in Xcode) is stored as 1x, like actool does.
    /// CoreUI looks up bitmaps at scales 1 to 3 only, so one stored at scale 0 is never found
    /// and `Image("name")` fails with "No image named ... found in asset catalog".
    static func bitmapScale(_ scale: Scale?) -> UInt16 {
        scale?.rawValueByte ?? 1
    }

    init(
        appearance: UInt16 = 0,
        localization: UInt16 = 0,
        scale: UInt16 = 0,
        idiom: UInt16 = 0,
        subtype: UInt16 = 0,
        dimension2: UInt16 = 0,
        displayGamut: UInt16 = 0,
        identifier: UInt16 = 0,
        element: UInt16 = 0,
        part: UInt16 = 0
    ) {
        self.appearance = appearance
        self.localization = localization
        self.scale = scale
        self.idiom = idiom
        self.subtype = subtype
        self.dimension2 = dimension2
        self.displayGamut = displayGamut
        self.identifier = identifier
        self.element = element
        self.part = part
    }

    func value(for attribute: AttributeID) -> UInt16 {
        switch attribute {
        case .appearance: return appearance
        case .localization: return localization
        case .scale: return scale
        case .idiom: return idiom
        case .subtype: return subtype
        case .dimension2: return dimension2
        case .displayGamut: return displayGamut
        case .identifier: return identifier
        case .element: return element
        case .part: return part
        case .glyphWeight: return glyphWeight
        case .glyphSize: return glyphSize
        case .deploymentTarget: return deploymentTarget
        case .layoutDirection: return layoutDirection
        }
    }

    func encode(attributes: [AttributeID] = v1KeyFormat) -> Data {
        var w = ByteWriter()
        for attribute in attributes { w.writeLE(value(for: attribute)) }
        return w.data
    }

    static func decode(_ data: Data) -> RenditionKey? {
        guard data.count == 20 else { return nil }
        func u16(_ offset: Int) -> UInt16 {
            let lo = UInt16(data[data.index(data.startIndex, offsetBy: offset)])
            let hi = UInt16(data[data.index(data.startIndex, offsetBy: offset + 1)])
            return lo | (hi << 8)
        }
        return RenditionKey(
            appearance: u16(0),
            localization: u16(2),
            scale: u16(4),
            idiom: u16(6),
            subtype: u16(8),
            dimension2: u16(10),
            displayGamut: u16(12),
            identifier: u16(14),
            element: u16(16),
            part: u16(18)
        )
    }
}
