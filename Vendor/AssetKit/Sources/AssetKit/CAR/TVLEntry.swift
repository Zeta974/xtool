import Foundation

/// One entry in a CSI rendition's TVL (type-length-value) metadata section.
///
/// CoreUI consumes a small fixed set of TVL types between the 184-byte CSI
/// header and the rendition body. Closed enum + exhaustive switch keeps the
/// type IDs and value layouts in one place; the alignment rule for
/// `.bytesPerRow` lives inside the enum (callers pass width, encoding
/// computes the 16-byte-aligned stride).
///
/// Type IDs and value layouts derived from actool's reference Assets.car
/// (Xcode 26 / CoreUI 970). Without these entries, CoreUI can parse the
/// rendition's key but cannot materialise the body -- `assetutil --info`
/// reports AssetType "Unknown" and omits PixelWidth/PixelHeight/Encoding.
enum TVLEntry {
    /// Type 1001 (20-byte value): bitmap descriptor. Encoded fields are
    /// `(1, 0, 0, width, height)`. The leading 1 is presumed a
    /// bitmap-type/flags field; the trailing dims duplicate the CSI header
    /// dims and seem to be what CoreUI consults during materialisation.
    case bitmapDescriptor(width: UInt32, height: UInt32)

    /// Type 1003 (28-byte value): destination rect. Encoded fields are
    /// `(1, 0, 0, 0, 0, width, height)` -- `(flags, x, y, z, w, w, h)`.
    case destRect(width: UInt32, height: UInt32)

    /// Type 1001 for a resizable image: the slice count, then each slice's
    /// x, y, width, height (origin at the bottom left).
    case slices([Slicing.Rect])

    /// Type 1003 with alignment insets: 1, left, top, right, bottom, then the
    /// width and height left inside them.
    case alignedRect(width: UInt32, height: UInt32, insets: AlignmentInsets)

    /// Type 1004 (8-byte value): slice/scale pair. Reference is `(0, 1.0f)`.
    case sliceScale

    /// Type 1004 as named colors carry it: both values zero.
    case colorSliceScale

    /// Type 1005: a data set's type identifier: length including the
    /// terminator, a zero, then the UTF-8 string and a NUL.
    case typeIdentifier(String)

    /// Type 1006 (4-byte value): always 1 in the reference. Likely a
    /// bitmap-count / has-mipmap-stages flag.
    case bitmapFlag

    /// Type 1007 (4-byte value): bytes per row, aligned up to 16. Caller
    /// passes the pixel width; encoding computes `width * 4` then rounds up
    /// to a 16-byte stride.
    case bytesPerRow(width: UInt32, bytesPerPixel: Int)

    /// Type 1010: where in which atlas an image is. 'KLNI', a zero, the rectangle (origin at the
    /// bottom left), the layout the image would have by itself, then the atlas's key as pairs of
    /// attribute and value.
    case atlasLink(AtlasLink, width: UInt32, height: UInt32, layout: UInt16)

    /// Type 1018: a symbol outline's flags (3, plus 4 when iOS can interpolate it), point
    /// size, baseline, cap line, template version, insets, and the bitmap sizes.
    case glyphMetrics(GlyphBody)

    /// Type 1019: 1, the symbol's rendering mode, and which layer kinds it has.
    case glyphLayers(GlyphBody)

    /// The attributes of an atlas's key, in the order that links to it list them.
    private static let linkAttributes: [AttributeID] = [
        .element, .part, .dimension1, .scale, .appearance, .displayGamut, .deploymentTarget,
        .localization, .idiom, .subtype, .layoutDirection, .widthClass, .heightClass, .memory, .graphicsFeatureSet,
    ]

    func encode(into w: inout ByteWriter) {
        switch self {
        case .glyphMetrics(let glyph):
            w.writeLE(UInt32(1018))
            w.writeLE(UInt32(40 + 8 * glyph.bitmapSizes.count))
            w.writeLE(UInt32(glyph.isInterpolatable ? 7 : 3))
            w.writeLE(UInt32(17))
            let insets = [glyph.insets.left, glyph.insets.vertical, glyph.insets.right, glyph.insets.vertical]
            for value in [glyph.baseline, glyph.capline, glyph.templateVersion] + insets {
                w.writeLE(value.bitPattern)
            }
            w.writeLE(UInt32(glyph.bitmapSizes.count))
            for (index, size) in glyph.bitmapSizes.enumerated() {
                w.writeLE(UInt32(index))
                w.writeLE(size)
            }
        case .glyphLayers(let glyph):
            w.writeLE(UInt32(1019))
            w.writeLE(UInt32(12))
            w.writeLE(UInt32(1))
            w.writeLE(glyph.renderingMode)
            w.writeLE(glyph.layerFlags)
        case .atlasLink(let link, let width, let height, let layout):
            let key = Self.linkAttributes.map { (UInt16($0.rawValue), link.atlas.value(for: $0)) }.filter { $0.1 != 0 }
            w.writeLE(UInt32(1010))
            w.writeLE(UInt32(30 + 4 * key.count + 4))
            w.writeFourCC("KLNI")
            for value in [0, link.x, link.y, width, height] { w.writeLE(value) }
            w.writeLE(layout)
            w.writeLE(UInt32(4 * key.count + 4))
            for (attribute, value) in key {
                w.writeLE(attribute)
                w.writeLE(value)
            }
            w.writeLE(UInt32(0))
        case .bitmapDescriptor(let width, let height):
            w.writeLE(UInt32(1001))
            w.writeLE(UInt32(20))
            w.writeLE(UInt32(1))
            w.writeLE(UInt32(0))
            w.writeLE(UInt32(0))
            w.writeLE(width)
            w.writeLE(height)
        case .destRect(let width, let height):
            w.writeLE(UInt32(1003))
            w.writeLE(UInt32(28))
            w.writeLE(UInt32(1))
            w.writeLE(UInt32(0))
            w.writeLE(UInt32(0))
            w.writeLE(UInt32(0))
            w.writeLE(UInt32(0))
            w.writeLE(width)
            w.writeLE(height)
        case .slices(let rects):
            w.writeLE(UInt32(1001))
            w.writeLE(UInt32(4 + 16 * rects.count))
            w.writeLE(UInt32(rects.count))
            for r in rects {
                w.writeLE(r.x)
                w.writeLE(r.y)
                w.writeLE(r.width)
                w.writeLE(r.height)
            }
        case .alignedRect(let width, let height, let insets):
            w.writeLE(UInt32(1003))
            w.writeLE(UInt32(28))
            w.writeLE(UInt32(1))
            w.writeLE(insets.left)
            w.writeLE(insets.top)
            w.writeLE(insets.right)
            w.writeLE(insets.bottom)
            w.writeLE(width &- insets.left &- insets.right)
            w.writeLE(height &- insets.top &- insets.bottom)
        case .sliceScale:
            w.writeLE(UInt32(1004))
            w.writeLE(UInt32(8))
            w.writeLE(UInt32(0))
            w.writeLE(UInt32(Float(1).bitPattern))
        case .colorSliceScale:
            w.writeLE(UInt32(1004))
            w.writeLE(UInt32(8))
            w.writeLE(UInt64(0))
        case .typeIdentifier(let uti):
            let bytes = Array(uti.utf8) + [0]
            w.writeLE(UInt32(1005))
            w.writeLE(UInt32(8 + bytes.count))
            w.writeLE(UInt32(bytes.count))
            w.writeLE(UInt32(0))
            w.write(bytes)
        case .bitmapFlag:
            w.writeLE(UInt32(1006))
            w.writeLE(UInt32(4))
            w.writeLE(UInt32(1))
        case .bytesPerRow(let width, let bytesPerPixel):
            w.writeLE(UInt32(1007))
            w.writeLE(UInt32(4))
            w.writeLE(UInt32(MLECBody.bytesPerRow(width: width, bytesPerPixel: bytesPerPixel)))
        }
    }
}
