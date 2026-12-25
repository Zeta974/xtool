import Foundation

/// Builds the per-rendition CSI ("CTSI") record CoreUI binary-searches at
/// runtime: 184-byte header + TVL metadata block + body bytes.
///
/// Three orchestrators, one per rendition body kind. Each composes a header
/// (`CSIHeader`), a list of TVL entries (`TVLEntry` + `CSITVL`), and a body
/// (`MLECBody` for bitmaps, `DWAREnvelope` for preserved-source, an inline
/// COLR block for color).
enum CSIWriter {
    static func bitmap(
        name: String,
        body: BitmapBody,
        scaleFactor: UInt32,
        templateMode: TemplateRenderingMode = .automatic,
        isMirrored: Bool = false
    ) -> Data {
        let (pixels, bytesPerPixel, pixelFormat, colorSpace) = storedPixels(of: body)
        // Images are compressed with deepmap2, app icons (and images too small or too
        // random for deepmap2) with LZFSE. The row length in the metadata is that of the
        // bitmap actool started from: one gray byte or four channels per pixel, even
        // though both are stored as two bytes.
        let layout: Deepmap2.PixelLayout = body.widePixels != nil ? .wideColor : bytesPerPixel == 2 ? .grayAlpha : .color
        let payload: Data
        let describedBytesPerPixel: Int
        if !body.isAppIcon, body.kind != .photo, let deepmap = MLECBody.deepmap2(
            width: Int(body.width), height: Int(body.height), pixels: pixels, layout: layout, isOpaque: body.isOpaque
        ) {
            payload = deepmap
            describedBytesPerPixel = layout == .grayAlpha ? (body.isOpaque ? 1 : 4) : bytesPerPixel
        } else {
            payload = MLECBody.encode(
                width: body.width,
                height: body.height,
                pixels: pixels,
                bytesPerPixel: bytesPerPixel,
                isOpaque: body.isOpaque,
                isPhoto: body.kind == .photo
            )
            describedBytesPerPixel = bytesPerPixel
        }
        let isAtlas = if case .atlas = body.kind { true } else { false }
        // An atlas gives no size here.
        let geometry: [TVLEntry] = isAtlas ? [.bitmapDescriptor(width: 0, height: 0)] : [
            slices(of: body),
            .alignedRect(width: body.width, height: body.height, insets: body.alignment),
        ]
        let tvl = CSITVL.encode(geometry + [
            .sliceScale,
            .orientation(body.orientation),
            .bytesPerRow(width: body.width, bytesPerPixel: describedBytesPerPixel),
        ])

        let header = CSIHeader.encode(
            renditionFlags: renditionFlags(of: body, templateMode: templateMode, isMirrored: isMirrored),
            width: body.width,
            height: body.height,
            scaleFactor: scaleFactor,
            pixelFormat: pixelFormat,
            colorSpace: colorSpace,
            layoutValue: isAtlas
                ? CSIHeader.Layout.atlas.rawValue
                : body.slicing?.layout ?? CSIHeader.Layout.bitmapIcon.rawValue,
            name: body.renditionName,
            tvlLength: UInt32(tvl.count),
            bitmapCount: 1,
            renditionLength: UInt32(payload.count)
        )
        return header + tvl + payload
    }

    /// An image whose pixels are in an atlas: its metadata and where to find it.
    static func packedBitmap(
        body: BitmapBody,
        link: AtlasLink,
        scaleFactor: UInt32,
        templateMode: TemplateRenderingMode = .automatic,
        isMirrored: Bool = false,
        isSymbol: Bool = false
    ) -> Data {
        let stored = storedPixels(of: body)
        // The layout the image would have outside of an atlas; actool writes 0 for symbols.
        let layout = isSymbol ? 0 : body.slicing?.layout ?? CSIHeader.Layout.bitmapIcon.rawValue
        let tvl = CSITVL.encode([
            slices(of: body),
            .alignedRect(width: body.width, height: body.height, insets: body.alignment),
            .atlasLink(link, width: body.width, height: body.height, layout: layout),
            .sliceScale,
            .orientation(body.orientation),
        ])
        return CSIHeader.encode(
            renditionFlags: renditionFlags(of: body, templateMode: templateMode, isMirrored: isMirrored),
            width: body.width,
            height: body.height,
            scaleFactor: scaleFactor,
            pixelFormat: stored.pixelFormat,
            colorSpace: stored.colorSpace,
            layout: .packed,
            name: body.renditionName,
            tvlLength: UInt32(tvl.count),
            bitmapCount: 1,
            renditionLength: 0
        ) + tvl
    }

    private static func slices(of body: BitmapBody) -> TVLEntry {
        body.slicing.map { .slices($0.rects) } ?? .bitmapDescriptor(width: body.width, height: body.height)
    }

    private static func renditionFlags(
        of body: BitmapBody, templateMode: TemplateRenderingMode, isMirrored: Bool
    ) -> UInt32 {
        // Bits 3...5: the template rendering mode (see TemplateRenderingMode):
        // 2 << 3 = 0x10 ("automatic") for a default image, 1 << 3 = 0x08 for a
        // template image, 0 for app icons. Matches actool (Xcode 26.6).
        //
        // Bits 2 and 8 (0x104): set when this bitmap was rasterised from a
        // vector source (SVG / PDF). Matches actool's reference output for
        // SVG-rasterised bitmaps (flags=0x114 vs flags=0x10 for native PNG).
        // Bit 2 (0x04) is also set on the standalone vector source rendition
        // emitted from `preservedSource(.svg)`; the pair (0x04, 0x100)
        // together appears to mark "rendition is a raster derived from a
        // vector source", letting CoreUI's runtime branch into the
        // re-rasterise-from-vector path at non-intrinsic sizes.
        var renditionFlags: UInt32 = (body.kind == .image || body.kind == .photo) ? templateMode.renditionFlags : 0x00
        if isMirrored { renditionFlags |= 0x40 }
        // PDF bitmaps without "Preserve Vector Data" get 0x04 alone (Xcode 26.6,
        // AssetKindsProbe reference: 0x14 / 0x0c, 0x114 when preserved).
        if body.derivedFromVector {
            renditionFlags |= body.preservesVectorRepresentation ? 0x104 : 0x04
        }
        return renditionFlags
    }

    /// A bitmap's bytes as actool stores them: the wide copy as is, an all-gray image as
    /// gray and alpha, anything else as BGRA.
    private static func storedPixels(
        of body: BitmapBody
    ) -> (pixels: [UInt8], bytesPerPixel: Int, pixelFormat: UInt32, colorSpace: UInt32) {
        if let wide = body.widePixels {
            return (wide, 8, CSIHeader.pixelFormatRGBW, CSIHeader.colorSpaceExtendedSRGB)
        }
        if body.kind == .photo {
            // Also a gray one. Xcode stores a see-through photo as a JPEG and its alpha, unless
            // LZFSE is shorter; this always takes LZFSE.
            return body.isOpaque
                ? (FiveBitPixels.encode(bgra: body.pixelsBGRA, width: Int(body.width)), 2,
                   CSIHeader.pixelFormatRGB5, UInt32(body.colorSpaceID))
                : (body.pixelsBGRA, 4, CSIHeader.pixelFormatARGB, UInt32(body.colorSpaceID))
        }
        if let gray = body.grayPixels {
            return (gray, 2, CSIHeader.pixelFormatGA8, CSIHeader.colorSpaceGray)
        }
        return (body.pixelsBGRA, 4, CSIHeader.pixelFormatARGB, UInt32(body.colorSpaceID))
    }

    /// Preserved-source rendition for `.svg`, `.pdf` and `.jpg`. The CSI header is
    /// the same shape as for bitmaps (184 bytes) but several fields encode
    /// "not a decoded bitmap": dimensions, scaleFactor (for SVG), and
    /// colorSpace are all zero. The body is a DWAR envelope wrapping the
    /// original source bytes, with LZFSE compression for SVG and raw
    /// passthrough for JPG. Layout, pixelFormat, renditionFlags, and TVL
    /// shape all differ by source format.
    static func preservedSource(
        body: PreservedSourceBody,
        scaleFactor: UInt32,
        templateMode: TemplateRenderingMode = .automatic
    ) -> Data {
        let layout: UInt16
        let pixelFormat: UInt32
        let renditionFlags: UInt32
        let tvl: Data
        let envelope: Data
        switch body.format {
        case .svg:
            layout = CSIHeader.Layout.vector.rawValue
            pixelFormat = CSIHeader.pixelFormatSVG
            // Bit 2 set: vector. actool writes no template mode bits on the SVG
            // source, even for a template image set (0x04 in the Xcode 26.6
            // reference); its rasterised bitmaps carry the mode (0x10c).
            renditionFlags = 0x04
            // Trimmed TVL for vector renditions: only slice/scale and the
            // bitmap-count flag. Width, height, and bytes-per-row are not
            // meaningful for a scale-free vector source.
            tvl = CSITVL.encode([.sliceScale, .orientation()])
            envelope = DWAREnvelope.encode(flags: 1, payload: LZFSE.encode([UInt8](body.sourceData)))
        case .pdf:
            // Like the SVG source, but the PDF is stored uncompressed (Xcode 26.6,
            // AssetKindsProbe reference). actool stores the PDF as CoreGraphics
            // re-writes it; AssetKit keeps the original bytes.
            layout = CSIHeader.Layout.vector.rawValue
            pixelFormat = CSIHeader.pixelFormatPDF
            renditionFlags = 0x04
            tvl = CSITVL.encode([.sliceScale, .orientation()])
            envelope = DWAREnvelope.encode(flags: 0, payload: [UInt8](body.sourceData))
        case .jpeg(let photo), .heic(let photo):
            layout = photo.layout ?? CSIHeader.Layout.bitmapIcon.rawValue
            pixelFormat = if case .heic = body.format { CSIHeader.pixelFormatHEIF } else { CSIHeader.pixelFormatJPEG }
            // Template rendering mode bits, as for a bitmap.
            renditionFlags = templateMode.renditionFlags
            // A bitmap's TVL without the bytes per row, which a file of its own doesn't have.
            tvl = CSITVL.encode([
                photo.slicing.map { .slices($0.rects) } ?? .bitmapDescriptor(width: photo.width, height: photo.height),
                .alignedRect(width: photo.width, height: photo.height, insets: photo.alignment),
                .sliceScale,
                .orientation(photo.orientation),
            ])
            envelope = DWAREnvelope.encode(flags: 0, payload: [UInt8](body.sourceData))
        }
        let header = CSIHeader.encode(
            renditionFlags: renditionFlags,
            // Width / height live in TVL 1001 for JPG; the CSI header carries
            // zeros for both preserved-source variants in the reference.
            width: 0,
            height: 0,
            scaleFactor: scaleFactor,
            pixelFormat: pixelFormat,
            colorSpace: 0,
            layoutValue: layout,
            name: body.renditionName,
            tvlLength: UInt32(tvl.count),
            bitmapCount: 1,
            renditionLength: UInt32(envelope.count)
        )
        return header + tvl + envelope
    }

    /// A symbol's outline: layout 1017 at scale 100, the glyph's metrics in the TVL and its
    /// SVG as the body, compressed when that makes it smaller. Matches actool (Xcode 26.6,
    /// SymbolProbe reference) byte for byte.
    static func glyph(body: GlyphBody) -> Data {
        let tvl = CSITVL.encode([.sliceScale, .orientation(), .glyphMetrics(body), .glyphLayers(body)])
        let compressed = LZFSE.encode([UInt8](body.svg))
        let envelope = compressed.count < body.svg.count
            ? DWAREnvelope.encode(flags: 1, payload: compressed)
            : DWAREnvelope.encode(flags: 0, payload: [UInt8](body.svg))
        let header = CSIHeader.encode(
            renditionFlags: 0x04,
            width: 0,
            height: 0,
            scaleFactor: 100,
            pixelFormat: CSIHeader.pixelFormatSVG,
            colorSpace: 0,
            layout: .glyph,
            name: body.renditionName,
            tvlLength: UInt32(tvl.count),
            bitmapCount: 1,
            renditionLength: UInt32(envelope.count)
        )
        return header + tvl + envelope
    }

    /// Multi-sized image of an app icon, like actool
    /// (Xcode 26.3): an empty header with layout 1010, TVL 1004 (0, 0)
    /// and 1006, then "SISM", version 1, the count and each width, height and
    /// icon index (u16, then a zero u16).
    static func multiSized(name: String, body: MultiSizedBody) -> Data {
        let tvl = CSITVL.encode([.colorSliceScale, .orientation()])
        var w = ByteWriter()
        w.writeLE(UInt32(0x4D53_4953))          // "SISM" in file order
        w.writeLE(UInt32(1))
        w.writeLE(UInt32(body.sizes.count))
        for size in body.sizes {
            w.writeLE(size.width)
            w.writeLE(size.height)
            w.writeLE(size.index)
            w.writeLE(UInt16(0))
        }
        let payload = w.data
        let header = CSIHeader.encode(
            renditionFlags: 0,
            width: 0,
            height: 0,
            scaleFactor: 0,
            pixelFormat: 0,
            colorSpace: 0,
            layoutValue: 1010,
            name: name,
            tvlLength: UInt32(tvl.count),
            bitmapCount: 1,
            renditionLength: UInt32(payload.count)
        )
        return header + tvl + payload
    }

    /// Data set file: layout 1000, pixelFormat 'DATA', scale 100, TVL
    /// slice/scale, the type identifier when set, and 1006; the bytes go in a
    /// DWAR envelope uncompressed. Matches actool (Xcode 26.6, AssetKindsProbe).
    static func data(body: DataBody) -> Data {
        var entries: [TVLEntry] = [.sliceScale]
        if let uti = body.typeIdentifier { entries.append(.typeIdentifier(uti)) }
        entries.append(.orientation())
        let tvl = CSITVL.encode(entries)
        let payload = DWAREnvelope.encode(flags: 0, payload: [UInt8](body.data))
        let header = CSIHeader.encode(
            renditionFlags: 0,
            width: 0,
            height: 0,
            scaleFactor: 100,
            pixelFormat: CSIHeader.pixelFormatDATA,
            colorSpace: 0,
            layout: .data,
            name: body.typeIdentifier == nil ? body.filename : "CoreStructuredImage",
            tvlLength: UInt32(tvl.count),
            bitmapCount: 1,
            renditionLength: UInt32(payload.count)
        )
        return header + tvl + payload
    }

    /// Named color: header, a two-entry TVL and a COLR body. Layout from
    /// actool's reference (Xcode 26.6, ColorProbe and SystemColorProbe):
    /// scale 0, TVL `1004 = (0, 0)` and `1006 = 1`, body version 1.
    static func color(name: String, body: ColorBody) -> Data {
        let tvl = CSITVL.encode([.colorSliceScale, .orientation()])
        let payload = colorBody(body: body)
        let header = CSIHeader.encode(
            renditionFlags: 0,
            width: 0,
            height: 0,
            scaleFactor: 0,
            pixelFormat: 0,
            colorSpace: 0,
            layout: .namedColor,
            name: name,
            tvlLength: UInt32(tvl.count),
            bitmapCount: 1,
            renditionLength: UInt32(payload.count)
        )
        return header + tvl + payload
    }

    /// COLR body: 'RLOC', version 1, flags (colorspace id in the low byte,
    /// 0x100 when the color names a system color), component count, the
    /// components as doubles. A system color adds a second record:
    /// 'RLOC', version 1, name length, name bytes (no terminator).
    private static func colorBody(body: ColorBody) -> Data {
        var w = ByteWriter()
        w.writeFourCC("RLOC")
        w.writeLE(UInt32(1))                    // version
        w.writeLE(body.colorSpaceID | (body.systemColorName == nil ? 0 : 0x100))
        w.writeLE(UInt32(body.components.count))
        for component in body.components {
            w.writeLE(component.bitPattern)
        }
        if let name = body.systemColorName {
            let bytes = Data(name.utf8)
            w.writeFourCC("RLOC")
            w.writeLE(UInt32(1))
            w.writeLE(UInt32(bytes.count))
            w.write(bytes)
        }
        return w.data
    }
}
