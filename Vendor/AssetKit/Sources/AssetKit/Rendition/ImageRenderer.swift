import Foundation

/// Dispatches each source file in an asset to the matching source-format
/// handler (`PNGSource`, `SVGSource`, `JPEGSource`). Owns filesystem I/O,
/// missing-file detection, and the imageset / appiconset iteration; the
/// handlers own per-format rendition construction.
enum ImageRenderer {
    /// Whether the set has an image for sRGB displays besides this one for P3 displays.
    private static func hasSRGB(for image: ImageSetContents.Image, in images: [ImageSetContents.Image]) -> Bool {
        var traits = image.traits
        traits.displayGamut = nil
        return images.contains { other in
            guard other.hasContent, other.displayGamut != .displayP3, other.idiom == image.idiom else { return false }
            var otherTraits = other.traits
            otherTraits.displayGamut = nil
            return otherTraits == traits
        }
    }

    static func renditions(
        for set: LoadedImageSet,
        svgRasterizer: any SVGRasterizer,
        pdfRasterizer: any PDFRasterizer = defaultPDFRasterizer(),
        hevcDecoder: (any HEVCDecoder)? = defaultHEVCDecoder()
    ) throws -> [Rendition] {
        var out: [Rendition] = []
        for image in set.contents.images {
            guard let filename = image.filename, !filename.isEmpty else { continue }
            let (variant, unknown) = VariantTraits.parse(image)
            guard unknown.isEmpty else { continue } // see `warnings(for:)`
            let first = out.count
            let src = set.directory.appendingPathComponent(filename)
            guard FileManager.default.fileExists(atPath: src.path) else {
                throw XCAssetCompilerError.missingReferencedFile(asset: set.name, filename: filename)
            }
            guard let format = SourceFormat.detect(filename: filename) else {
                throw XCAssetCompilerError.unsupportedAssetType(filename)
            }
            let bytes = try Data(contentsOf: src)
            let appearance = Appearance.keyValue(image.appearances)
            switch format {
            case .png:
                let ctx = PNGSource.Context(
                    assetName: set.name,
                    idiom: image.idiom,
                    scale: image.scale,
                    appearance: appearance,
                    gamut: image.displayGamut,
                    isForSRGBToo: image.displayGamut == .displayP3 && !hasSRGB(for: image, in: set.contents.images),
                    filename: filename,
                    kind: .image
                )
                var renditions = try PNGSource.renditions(bytes: bytes, context: ctx)
                if image.resizing != nil || image.alignmentInsets != nil {
                    renditions = renditions.map { applySlicing(image, to: $0) }
                }
                out.append(contentsOf: renditions)
            case .svg:
                let ctx = SVGSource.Context(
                    assetName: set.name,
                    idiom: image.idiom,
                    appearance: appearance,
                    filename: filename
                )
                out.append(contentsOf: try SVGSource.renditions(
                    bytes: bytes,
                    context: ctx,
                    rasteriser: svgRasterizer
                ))
            case .pdf:
                let ctx = PDFSource.Context(
                    assetName: set.name,
                    idiom: image.idiom,
                    appearance: appearance,
                    filename: filename,
                    preservesVectorRepresentation: set.contents.properties?.preservesVectorRepresentation ?? false
                )
                out.append(contentsOf: try PDFSource.renditions(bytes: bytes, context: ctx, rasterizer: pdfRasterizer))
            case .jpeg, .heic:
                let ctx = JPEGSource.Context(
                    assetName: set.name,
                    idiom: image.idiom,
                    scale: image.scale,
                    appearance: appearance,
                    gamut: image.displayGamut,
                    resizing: image.resizing,
                    insets: image.alignmentInsets,
                    filename: filename
                )
                guard format == .heic else {
                    out.append(contentsOf: try JPEGSource.renditions(bytes: bytes, context: ctx))
                    break
                }
                out.append(contentsOf: try HEICSource.renditions(bytes: bytes, context: ctx, decoder: hevcDecoder)
                    .map { applySlicing(image, to: $0) })
            }
            for index in out[first...].indices { out[index].variant = variant }
        }
        let templateMode = set.contents.templateRenderingMode
        let hasOneDirection = Set(out.map(\.variant.layoutDirection)).subtracting([0]).count == 1
        for i in out.indices {
            out[i].variant.isMirrored = hasOneDirection && out[i].variant.layoutDirection != 0
            out[i].templateMode = templateMode
        }
        return out
    }

    /// Says which of the set's images are left out, and why.
    static func warnings(for set: LoadedImageSet) -> [String] {
        set.contents.images.filter(\.hasContent).compactMap { image in
            let unknown = VariantTraits.parse(image).unknown
            guard !unknown.isEmpty else { return nil }
            return "\(set.name): left out \(image.filename ?? "an image"), "
                + "which is only for \(unknown.joined(separator: ", ")): xtool doesn't support that yet"
        }
    }

    /// Crops a resizable image to its slices and records them, plus the
    /// alignment insets, like actool.
    private static func applySlicing(_ image: ImageSetContents.Image, to rendition: Rendition) -> Rendition {
        guard case .bitmap(var body) = rendition.body else { return rendition }
        if let resizing = image.resizing,
           let sliced = Slicing.apply(resizing, width: body.width, height: body.height, pixels: body.pixelsBGRA) {
            body.widePixels = body.widePixels.flatMap {
                Slicing.apply(resizing, width: body.width, height: body.height, pixels: $0, bytesPerPixel: 8)?.pixels
            }
            body.width = sliced.width
            body.height = sliced.height
            body.pixelsBGRA = sliced.pixels
            body.slicing = sliced.slicing
        }
        if let insets = image.alignmentInsets {
            body.alignment = AlignmentInsets(insets)
        }
        var out = rendition
        out.body = .bitmap(body)
        return out
    }

    static func appIconRenditions(for appIcon: LoadedAppIcon, files: [IconFile]) -> [Rendition] {
        files.flatMap { file in
            [Gamut.sRGB, .displayP3].compactMap { appIconRendition(for: appIcon, file: file, gamut: $0) }
        }
    }

    /// The icon's 8-bit sRGB rendition or, for a wide-color source, its 16-bit one for P3 displays.
    private static func appIconRendition(for appIcon: LoadedAppIcon, file: IconFile, gamut: Gamut) -> Rendition? {
        guard gamut == .sRGB || file.image.widePixels != nil else { return nil }
        let scale: Scale = switch file.scale {
        case 2: .x2
        case 3: .x3
        default: .x1
        }
        return Rendition(
            name: appIcon.name,
            idiom: file.idiom,
            scale: scale,
            appearance: file.appearance,
            gamut: gamut,
            body: .bitmap(BitmapBody(
                width: UInt32(file.image.width),
                height: UInt32(file.image.height),
                pixelsBGRA: file.image.pixels,
                widePixels: gamut == .displayP3 ? file.image.widePixels : nil,
                colorSpaceID: Gamut.sRGB.colorSpaceID,
                kind: .appIcon,
                iconIndex: file.iconIndex,
                // actool uses the source filename here, not the asset name.
                renditionName: file.sourceName
            )),
            variant: VariantTraits(subtype: file.subtype)
        )
    }
}
