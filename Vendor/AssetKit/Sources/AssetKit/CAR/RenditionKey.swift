import Foundation

/// A rendition's value for each attribute CoreUI looks renditions up by.
///
/// Encoded as little-endian `UInt16` tokens, one per attribute of the catalog's `KEYFORMAT`
/// and in its order: the position of a token tells which attribute it belongs to.
struct RenditionKey: Hashable, Sendable {
    var appearance: UInt16
    var localization: UInt16
    var scale: UInt16
    var idiom: UInt16
    var subtype: UInt16
    var dimension2: UInt16
    /// Tells atlases apart whose keys are the same otherwise.
    var dimension1: UInt16 = 0
    var displayGamut: UInt16
    var identifier: UInt16
    var element: UInt16
    var part: UInt16
    var layoutDirection: UInt16 = 0
    var widthClass: UInt16 = 0
    var heightClass: UInt16 = 0
    var memory: UInt16 = 0
    var graphicsFeatureSet: UInt16 = 0
    // Symbols only.
    var glyphWeight: UInt16 = 0
    var glyphSize: UInt16 = 0
    var deploymentTarget: UInt16 = 0

    /// Which iOS versions read HEIC files: those from iOS 11 on.
    static let heicDeploymentTarget: UInt16 = 2

    /// CoreUI element IDs that v1 emits. Values dumped from reference
    /// `Assets.car` produced by actool (Xcode 26 / CoreUI 970).
    enum Element: UInt16 {
        /// Element used by `.image`, `.appIcon` and `.color` renditions. The
        /// category is differentiated by `Part` below.
        case bitmap = 85
        /// An image that others are packed in.
        case atlas = 9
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

    /// `identifier` and `localization` stay 0: they depend on the catalog's other names, see
    /// `CARLayout`.
    init(rendition: Rendition) {
        layoutDirection = rendition.variant.layoutDirection
        widthClass = rendition.variant.widthClass
        heightClass = rendition.variant.heightClass
        memory = rendition.variant.memory
        graphicsFeatureSet = rendition.variant.graphicsFeatureSet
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
        self.subtype = rendition.variant.subtype
        self.displayGamut = rendition.gamut == .displayP3 ? 1 : 0
        self.identifier = 0
        switch rendition.body {
        case .bitmap(let body):
            self.element = Element.bitmap.rawValue
            switch body.kind {
            case .appIcon:
                self.part = Part.appIcon.rawValue
                // Dimension2 is the appicon "Icon Index" slot: it tells the
                // sizes of one appiconset apart.
                self.dimension2 = body.iconIndex
            case .image, .photo:
                self.part = Part.image.rawValue
                // Generic image assets don't use Dimension2 at all.
                self.dimension2 = 0
                self.scale = Self.bitmapScale(rendition.scale)
            case .atlas:
                // `Atlases` makes the key.
                self.element = Element.atlas.rawValue
                self.part = Part.image.rawValue
                self.dimension2 = 0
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
            case .jpeg, .heic:
                // The bitmap next to a HEIC file has the same key otherwise.
                if case .heic = body.format { self.deploymentTarget = Self.heicDeploymentTarget }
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
        case .dimension1: return dimension1
        case .dimension2: return dimension2
        case .state: return 0
        case .displayGamut: return displayGamut
        case .identifier: return identifier
        case .element: return element
        case .part: return part
        case .glyphWeight: return glyphWeight
        case .glyphSize: return glyphSize
        case .deploymentTarget: return deploymentTarget
        case .layoutDirection: return layoutDirection
        case .widthClass: return widthClass
        case .heightClass: return heightClass
        case .memory: return memory
        case .graphicsFeatureSet: return graphicsFeatureSet
        }
    }

    func encode(attributes: [AttributeID]) -> Data {
        var w = ByteWriter()
        for attribute in attributes { w.writeLE(value(for: attribute)) }
        return w.data
    }
}
