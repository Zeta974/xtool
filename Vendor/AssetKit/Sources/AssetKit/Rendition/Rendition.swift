import Foundation

struct Rendition: Sendable {
    enum Body: Sendable {
        case bitmap(BitmapBody)
        case color(ColorBody)
        case preservedSource(PreservedSourceBody)
        case data(DataBody)
        case multiSized(MultiSizedBody)
        case glyph(GlyphBody)
    }

    var name: String
    var idiom: Idiom
    var scale: Scale?
    var appearance: UInt16
    var gamut: Gamut?
    var body: Body
    /// The image set's "Render As" setting. Only images use it.
    var templateMode: TemplateRenderingMode = .automatic
    /// Set for the renditions of a symbol set.
    var symbol: SymbolKey?
    var variant = VariantTraits()
}

struct BitmapBody: Sendable {
    /// Which CoreUI rendition category this bitmap belongs to. Determines the
    /// `(element, part)` pair we encode in the rendition key and FACETKEYS
    /// value -- actool picks different codes for appicons vs. generic images,
    /// and UIImage(named:) only finds renditions whose part matches the
    /// expected category for the lookup path.
    enum Kind: Sendable, Equatable {
        /// `element=85, part=220`. Used by SpringBoard's icon-render pipeline.
        case appIcon
        /// `element=85, part=181`. Used by UIImage(named:) for generic image
        /// assets from an `.imageset`.
        case image
        /// The bitmap of a HEIC photo, see `HEICSource`: like an image, but stored another way.
        case photo
        /// An atlas of small images, see `Atlases`. The free pixels of an opaque one are
        /// transparent, so its pixels don't tell whether it's opaque.
        case atlas(isOpaque: Bool, isAppIcon: Bool)
    }

    var width: UInt32
    var height: UInt32
    var pixelsBGRA: [UInt8]
    /// Set for the 16-bit copy of a wide-color image: premultiplied half-float RGBA in
    /// extended sRGB, stored instead of `pixelsBGRA` (which then only tells opacity).
    var widePixels: [UInt8]?
    var colorSpaceID: UInt8
    var kind: Kind
    /// True iff this bitmap was rasterised from a vector source (SVG, PDF)
    /// rather than supplied directly as bitmap pixels. The reference actool
    /// output tags vector-rasterised bitmaps with extra bits in the CSI
    /// header's `renditionFlags`; some CoreUI runtime paths branch on this
    /// classification (e.g. when re-rasterising via the preserved vector
    /// source at a non-intrinsic size). PNG / appicon bitmaps leave it false.
    var derivedFromVector: Bool = false
    /// For a bitmap derived from a vector source: whether that source is kept
    /// as the image's vector representation (always for SVG; for PDF only with
    /// "Preserve Vector Data"). actool adds 0x100 to the flags when it is.
    var preservesVectorRepresentation: Bool = true
    /// App icon sizes are told apart by the key's dimension2 slot (the "icon index"): the
    /// position of the size in points among all of the icon's sizes, from 1. Unused for other
    /// kinds.
    var iconIndex: UInt16 = 1
    /// Slices of a resizable image (see `Slicing`); nil for a one-part image.
    var slicing: Slicing?
    /// Alignment insets, in pixels.
    var alignment = AlignmentInsets()
    /// How the image has to be turned when it's drawn, see `ImageOrientation`.
    var orientation: UInt32 = 1
    /// The source filename (e.g. "icon@2x.png"). Stored in the CSI header's
    /// 128-char name field; actool uses the filename here, not the asset name.
    var renditionName: String
}

/// A data set's file (NSDataAsset), stored as is.
struct DataBody: Sendable {
    var data: Data
    /// The type set in Xcode's inspector, if any. NSDataAsset.typeIdentifier.
    var typeIdentifier: String?
    /// The source filename. actool stores it in the CSI name field, except
    /// that a file with a type set is named "CoreStructuredImage".
    var filename: String
}

struct ColorBody: Sendable {
    var components: [Double]
    var colorSpaceID: UInt32
    /// Set for a color that points at a system color ("systemTealColor").
    /// CoreUI looks the name up at run time, so the color follows the
    /// system's light/dark value; `components` is only the fallback.
    var systemColorName: String?
}

/// Source file kept verbatim inside a DWAR envelope rather than rasterised
/// or re-encoded. Used for `.svg` (LZFSE-compressed XML inner payload) and
/// `.jpg` (raw JPEG inner payload). The source-format distinction is carried
/// in the surrounding CSI header's `pixelFormat` and in `Format` below.
struct PreservedSourceBody: Sendable {
    /// Source format plus the per-format data CoreUI needs alongside the
    /// raw bytes. JPEG carries its size and how it's drawn; SVG carries
    /// nothing extra (vector is scale-free and the reference Assets.car
    /// leaves the dimension TVL entries out for SVG renditions). Keeping
    /// these in the enum makes it unrepresentable to construct a JPEG body
    /// without dimensions.
    enum Format: Sendable {
        case svg
        case jpeg(Photo)
        case heic(Photo)
        /// The PDF is the image's vector representation ("Preserve Vector
        /// Data") or only the source its bitmaps were drawn from.
        case pdf(preservesVectorRepresentation: Bool)
    }

    /// What the catalog says about a photo that it keeps as a file.
    struct Photo: Sendable {
        /// Of the pixels as they are stored, not turned; of the slices of a resizable image.
        var width: UInt32
        var height: UInt32
        /// See `ImageOrientation`.
        var orientation: UInt32 = 1
        /// The file has the whole image nevertheless.
        var slicing: Slicing?
        /// How the slices grow (see `Slicing.layout`), nil for a one-part image.
        var layout: UInt16?
        var alignment = AlignmentInsets()

        init(
            width: UInt32, height: UInt32, orientation: UInt32 = 1,
            resizing: ImageSetContents.Resizing? = nil, insets: ImageSetContents.Insets? = nil
        ) {
            self.width = width
            self.height = height
            self.orientation = orientation
            if let resizing, let cut = Slicing.Cut(resizing, width: width, height: height) {
                self.width = UInt32(cut.columns.count)
                self.height = UInt32(cut.rows.count)
                slicing = cut.slicing
                layout = cut.slicing.layout
            }
            if let insets { alignment = AlignmentInsets(insets) }
        }
    }

    var format: Format
    /// The user-provided source bytes, unmodified. For SVG this is the raw
    /// XML; for JPG this is the entire JPEG file including JFIF / EXIF
    /// segments.
    var sourceData: Data
    /// The source filename (e.g. "Svg.svg", "Jpg@2x.jpg"). Stored in the
    /// CSI header's 128-char name field; actool uses the filename here, not
    /// the asset name.
    var renditionName: String
}

/// A single-size app icon's multi-sized image (CoreUI "MultiSized Image",
/// body tag SISM): the sizes its icon renditions come in.
struct MultiSizedBody: Sendable {
    struct Size: Sendable, Equatable {
        var width: UInt32
        var height: UInt32
        /// The icon renditions' key dimension2 (icon index).
        var index: UInt16
    }
    var sizes: [Size]
}

extension BitmapBody {
    /// Whether this is an app icon or an atlas of them.
    var isAppIcon: Bool {
        switch kind {
        case .appIcon, .atlas(_, isAppIcon: true): true
        case .image, .photo, .atlas: false
        }
    }

    /// Whether actool treats the bitmap as one without transparency. Those drawn from a PDF,
    /// an SVG or a symbol never are, even when every pixel is opaque.
    var isOpaque: Bool {
        if case .atlas(let isOpaque, _) = kind { return isOpaque }
        guard !derivedFromVector else { return false }
        return stride(from: 3, to: pixelsBGRA.count, by: 4).allSatisfy { pixelsBGRA[$0] == 255 }
    }

    /// The pixels like in `widePixels`, for a bitmap that doesn't have any.
    var widenedPixels: [UInt8] {
        if let widePixels { return widePixels }
        // With 12 bits in between, like for wide-color images.
        let halves = (0...255).map { ExtendedSRGBConverter.halfBits(Float(($0 * 4096 + 127) / 255) / 4096) }
        var out = [UInt8]()
        out.reserveCapacity(pixelsBGRA.count * 2)
        for start in stride(from: 0, to: pixelsBGRA.count, by: 4) {
            for channel in [2, 1, 0, 3] {
                let bits = halves[Int(pixelsBGRA[start + channel])]
                out.append(UInt8(truncatingIfNeeded: bits))
                out.append(UInt8(bits >> 8))
            }
        }
        return out
    }

    /// The pixels as gray and alpha bytes when every one of them is gray, which is how
    /// actool stores such images ('GA8 '); nil for an image with any color. The gray value
    /// is the sRGB one, unconverted.
    var grayPixels: [UInt8]? {
        guard colorSpaceID == Gamut.sRGB.colorSpaceID else { return nil }
        var out = [UInt8](repeating: 0, count: pixelsBGRA.count / 2)
        for i in 0..<pixelsBGRA.count / 4 {
            let gray = pixelsBGRA[i * 4]
            guard gray == pixelsBGRA[i * 4 + 1], gray == pixelsBGRA[i * 4 + 2] else { return nil }
            out[i * 2] = gray
            out[i * 2 + 1] = pixelsBGRA[i * 4 + 3]
        }
        return out
    }
}
