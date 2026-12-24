import Foundation

struct LoadedSymbolSet: Sendable {
    var name: String
    var directory: URL
    var contents: SymbolSetContents
}

/// A symbol's outline at one weight and size (layout 1017).
struct GlyphBody: Sendable {
    var svg: Data
    var renditionName: String
    var baseline: Float
    var capline: Float
    var templateVersion: Float
    /// Between the drawing and the template's margins: left, bottom, right, top.
    var insets: (left: Float, vertical: Float, right: Float)
    var isInterpolatable: Bool
    /// The sizes in points this glyph also has bitmaps for.
    var bitmapSizes: [UInt32]
    /// The symbol set's "Render As": 0 automatic, 1 template, 2 multicolor, 3 hierarchical.
    var renderingMode: UInt32
    /// 1: has hierarchical layers, 2: has multicolor layers.
    var layerFlags: UInt32
}

/// What a symbol's renditions add to the key of an image.
struct SymbolKey: Sendable, Hashable {
    /// CoreUI's number for the 2019 systems (iOS 13), the first ones with symbols.
    static let deploymentTarget: UInt16 = 5

    var weight: GlyphWeight
    var size: GlyphSize
    /// Which of the bitmap sizes, for a bitmap.
    var bitmapIndex: UInt16 = 0
    var direction: UInt16 = 0
}

/// Symbol sets (custom SF Symbols), like actool (Xcode 26.6, SymbolProbe reference): each
/// glyph of the template as a small SVG. A template with a Regular-M glyph also gets
/// bitmaps of it at 15, 17 and 20 points; a variable one gets a Medium-M glyph instead.
enum SymbolRenderer {
    /// The point size glyphs are stored at; templates are drawn at 100.
    private static let pointSize = 17.0
    private static let bitmapSizes = [15.0, 17.0, 20.0]
    /// Space actool leaves above and below, at the small size.
    private static let verticalInset = 70.0 / 1024 * pointSize

    static func renditions(for set: LoadedSymbolSet) throws -> [Rendition] {
        try set.contents.symbols.flatMap { entry -> [Rendition] in
            guard let filename = entry.filename else { return [] }
            let url = set.directory.appendingPathComponent(filename)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw XCAssetCompilerError.missingReferencedFile(asset: set.name, filename: filename)
            }
            do {
                return try renditions(
                    template: SymbolTemplate(data: Data(contentsOf: url)),
                    name: set.name, entry: entry, filename: filename, renderingMode: set.contents.renderingMode
                )
            } catch let problem as SymbolTemplate.Problem {
                throw XCAssetCompilerError.unsuitableSymbol(
                    asset: set.name, filename: filename, reason: problem.description
                )
            }
        }
    }

    private static func renditions(
        template: SymbolTemplate, name: String, entry: SymbolSetContents.Symbol, filename: String, renderingMode: UInt32
    ) throws -> [Rendition] {
        var out: [Rendition] = []
        for glyph in template.glyphs + [try template.interpolatedMedium()].compactMap({ $0 }) {
            let shapes = glyph.elements.flatMap { $0.drawings() }
            guard let bounds = shapes.compactMap(\.bounds).reduce(nil, { $0?.union($1) ?? $1 }) else {
                throw SymbolTemplate.Problem(description: "its \(glyph.weight.name)-\(glyph.size.letter) glyph is empty")
            }
            let hasBitmaps = glyph.weight == .regular && glyph.size == .medium
            var key = SymbolKey(weight: glyph.weight, size: glyph.size, direction: entry.direction)
            out.append(Rendition(
                name: name, idiom: entry.idiom, scale: .x1, appearance: 0, gamut: nil,
                body: .glyph(body(
                    of: glyph, bounds: bounds, template: template, filename: filename,
                    renderingMode: renderingMode, hasBitmaps: hasBitmaps
                )),
                symbol: key
            ))
            guard hasBitmaps else { continue }
            for (index, size) in bitmapSizes.enumerated() {
                for scale: Scale in [.x1, .x2, .x3] {
                    key.bitmapIndex = UInt16(index)
                    out.append(Rendition(
                        name: name, idiom: entry.idiom, scale: scale, appearance: 0, gamut: .sRGB,
                        body: .bitmap(bitmap(
                            of: shapes, bounds: bounds, pixelsPerEm: size * Double(scale.factor), filename: filename
                        )),
                        // actool leaves the mode out here: symbols are always tinted.
                        templateMode: .original,
                        symbol: key
                    ))
                }
            }
        }
        return out
    }

    private static func body(
        of glyph: SymbolTemplate.Glyph, bounds: Bounds, template: SymbolTemplate,
        filename: String, renderingMode: UInt32, hasBitmaps: Bool
    ) -> GlyphBody {
        let k = pointSize / 100
        var svg = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<svg version=\"1.1\" "
        svg += "viewBox=\"0 0 \(svgNumber(bounds.width * k)) \(svgNumber(bounds.height * k))\">"
        if !template.layerRules.isEmpty {
            svg += "<defs><style>"
            for (name, properties) in template.layerRules.sorted(by: { $0.key < $1.key }) {
                // The SF Symbols app's own properties ("-sfsymbols-...") come last.
                let ordered = properties.sorted {
                    let (a, b) = ($0.key.hasPrefix("-"), $1.key.hasPrefix("-"))
                    return a == b ? $0.key < $1.key : b
                }
                svg += ".\(name){" + ordered.map { "\($0.key):\($0.value);" }.joined() + "}"
            }
            svg += "</style></defs>"
        }
        let origin = [k, 0, 0, k, -bounds.minX * k, -bounds.minY * k].map { svgNumber($0 == 0 ? 0 : $0) }
        svg += "<g id=\"s\" transform=\"matrix(\(origin.joined(separator: " ")))\">"
        svg += glyph.elements.map { $0.svg(scale: k) }.joined()
        svg += "</g></svg>\n"

        return GlyphBody(
            svg: Data(svg.utf8),
            renditionName: filename,
            baseline: Float((bounds.maxY - glyph.baseline) * k),
            capline: Float(glyph.capHeight * k),
            templateVersion: Float(template.version),
            insets: (
                left: Float((bounds.minX - glyph.leftMargin) * k),
                vertical: Float(verticalInset * glyph.scale),
                right: Float((glyph.rightMargin - bounds.maxX) * k)
            ),
            isInterpolatable: template.isInterpolatable,
            bitmapSizes: hasBitmaps ? bitmapSizes.map { UInt32($0) } : [],
            renderingMode: renderingMode,
            layerFlags: (template.hasHierarchicalLayers ? 1 : 0) | (template.hasMulticolorLayers ? 2 : 0)
        )
    }

    /// The glyph in black, its bottom left corner on the bitmap's. What's left of the last
    /// column and the top row is outside the drawing, and CoreGraphics softens them for it.
    private static func bitmap(
        of shapes: [SymbolDrawing], bounds: Bounds, pixelsPerEm: Double, filename: String
    ) -> BitmapBody {
        // In this order, rounding errors make some bitmaps a pixel larger, as in actool.
        let k = pointSize / 100, scale = pixelsPerEm / 100
        let exact = (width: bounds.width * k * (pixelsPerEm / pointSize), height: bounds.height * k * (pixelsPerEm / pointSize))
        let width = max(1, Int(exact.width.rounded(.up)))
        let height = max(1, Int(exact.height.rounded(.up)))
        var raster = CoverageRasterizer(width: width, height: height)
        let place = Transform(a: scale, d: scale, tx: -bounds.minX * scale, ty: Double(height) - bounds.maxY * scale)
        for shape in shapes {
            let outline = shape.outline.applying(place)
            if shape.style.isFilled { raster.fill(outline, evenOdd: shape.style.evenOdd) }
            // As in the stored SVG, where the line's width is scaled down twice.
            if shape.style.isStroked { raster.stroke(outline, width: shape.style.strokeWidth * k * scale) }
        }
        let lastColumn = min(1, exact.width - Double(width - 1)), topRow = min(1, exact.height - Double(height - 1))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) {
            var alpha = raster.alpha[i]
            if i % width == width - 1 { alpha *= lastColumn }
            if i < width { alpha *= topRow }
            pixels[i * 4 + 3] = UInt8((alpha * 255).rounded())
        }
        return BitmapBody(
            width: UInt32(width), height: UInt32(height), pixelsBGRA: pixels,
            colorSpaceID: Gamut.sRGB.colorSpaceID, kind: .image, derivedFromVector: true,
            preservesVectorRepresentation: false, renditionName: filename
        )
    }
}
