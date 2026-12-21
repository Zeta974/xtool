import Foundation

/// Dispatches each source file in an asset to the matching source-format
/// handler (`PNGSource`, `SVGSource`, `JPEGSource`). Owns filesystem I/O,
/// missing-file detection, and the imageset / appiconset iteration; the
/// handlers own per-format rendition construction.
enum ImageRenderer {
    static func renditions(
        for set: LoadedImageSet,
        svgRasterizer: any SVGRasterizer,
        pdfRasterizer: any PDFRasterizer = defaultPDFRasterizer()
    ) throws -> [Rendition] {
        var out: [Rendition] = []
        for image in set.contents.images {
            guard let filename = image.filename, !filename.isEmpty else { continue }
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
                    gamut: image.displayGamut ?? .sRGB,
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
            case .jpeg:
                let ctx = JPEGSource.Context(
                    assetName: set.name,
                    idiom: image.idiom,
                    scale: image.scale,
                    appearance: appearance,
                    filename: filename
                )
                out.append(contentsOf: try JPEGSource.renditions(bytes: bytes, context: ctx))
            }
        }
        let templateMode = set.contents.templateRenderingMode
        for i in out.indices {
            out[i].templateMode = templateMode
        }
        return out
    }

    /// Crops a resizable image to its slices and records them, plus the
    /// alignment insets, like actool.
    private static func applySlicing(_ image: ImageSetContents.Image, to rendition: Rendition) -> Rendition {
        guard case .bitmap(var body) = rendition.body else { return rendition }
        if let resizing = image.resizing,
           let sliced = Slicing.apply(resizing, width: body.width, height: body.height, pixels: body.pixelsBGRA) {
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

    static func appIconRenditions(for appIcon: LoadedAppIcon, files: [IconFile]) throws -> [Rendition] {
        var out: [Rendition] = []
        for file in files {
            let filename = file.sourceName
            guard SourceFormat.detect(filename: filename) == .png else {
                throw XCAssetCompilerError.unsupportedAppIconSource(asset: appIcon.name, filename: filename)
            }
            let bytes = file.data
            let scale: Scale = {
                switch file.scale {
                case 1: return .x1
                case 2: return .x2
                case 3: return .x3
                default: return .x1
                }
            }()
            // The appiconset's basename ("AppIcon") is the rendition name in
            // the CSI header for the reference; the per-file outputName
            // ("AppIcon60x60") is only used for CFBundleIconFiles in
            // Info.plist. We pass the source filename through as renditionName
            // because actool uses the filename (not the asset name) here.
            let ctx = PNGSource.Context(
                assetName: appIcon.name,
                idiom: file.idiom,
                scale: scale,
                appearance: 0,
                gamut: .sRGB,
                filename: filename,
                kind: .appIcon
            )
            var renditions = try PNGSource.renditions(bytes: bytes, context: ctx)
            for i in renditions.indices {
                if case .bitmap(var body) = renditions[i].body {
                    body.iconIndex = file.iconIndex ?? iconIndex(idiom: file.idiom, pointSize: file.pointSize)
                    renditions[i].body = .bitmap(body)
                }
            }
            out.append(contentsOf: renditions)
        }
        return out
    }

    /// See `BitmapBody.iconIndex`.
    private static func iconIndex(idiom: Idiom, pointSize: Double) -> UInt16 {
        if idiom == .marketing { return 8 }
        switch pointSize {
        case 20: return 1
        case 29: return 2
        case 40: return 3
        case 60: return 4
        case 76: return 5
        case 83.5: return 6
        default: return 1
        }
    }
}
