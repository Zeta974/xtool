import Foundation

/// PDF source handler, like actool (Xcode 26.6, AssetKindsProbe reference): the
/// PDF itself (a vector rendition, stored uncompressed) plus bitmaps at 1x, 2x
/// and 3x drawn from its first page. With "Preserve Vector Data" the PDF is the
/// image's vector representation (part 42, scale 1) and the bitmaps are flagged
/// 0x100; otherwise the PDF sits with the image's files at scale 0.
enum PDFSource {
    struct Context {
        var assetName: String
        var idiom: Idiom
        var appearance: UInt16
        var filename: String
        var preservesVectorRepresentation: Bool
    }

    static func renditions(
        bytes: Data,
        context: Context,
        rasterizer: any PDFRasterizer
    ) throws -> [Rendition] {
        var out: [Rendition] = [Rendition(
            name: context.assetName,
            idiom: context.idiom,
            scale: context.preservesVectorRepresentation ? .x1 : nil,
            appearance: context.appearance,
            gamut: nil,
            body: .preservedSource(PreservedSourceBody(
                format: .pdf(preservesVectorRepresentation: context.preservesVectorRepresentation),
                sourceData: bytes,
                renditionName: context.filename
            ))
        )]

        guard let page = PageSize.read(bytes) else {
            throw XCAssetCompilerError.pdfDimensionsMissing(asset: context.assetName, filename: context.filename)
        }
        for scale: Scale in [.x1, .x2, .x3] {
            let factor = Double(scale.factor)
            let width = UInt32(max((page.width * factor).rounded(), 1))
            let height = UInt32(max((page.height * factor).rounded(), 1))
            let (rw, rh, pixels): (UInt32, UInt32, [UInt8])
            do {
                let png = try rasterizer.rasterize(pdfData: bytes, pixelWidth: width, pixelHeight: height)
                (rw, rh, pixels) = try PNGSource.decodeBGRA(png)
            } catch {
                throw XCAssetCompilerError.pdfRasterizationFailed(
                    asset: context.assetName,
                    filename: context.filename,
                    underlying: String(describing: error)
                )
            }
            out.append(Rendition(
                name: context.assetName,
                idiom: context.idiom,
                scale: scale,
                appearance: context.appearance,
                gamut: .sRGB,
                body: .bitmap(BitmapBody(
                    width: rw,
                    height: rh,
                    pixelsBGRA: pixels,
                    colorSpaceID: Gamut.sRGB.colorSpaceID,
                    kind: .image,
                    derivedFromVector: true,
                    preservesVectorRepresentation: context.preservesVectorRepresentation,
                    renditionName: context.filename
                ))
            ))
        }
        return out
    }

    /// The size in points of a PDF's first page: its CropBox, else its MediaBox
    /// (either may be inherited from the page tree). Reads the first box written
    /// in plain text, which covers PDFs from design tools that don't compress
    /// their page objects; returns nil otherwise.
    enum PageSize {
        static func read(_ data: Data) -> (width: Double, height: Double)? {
            let text = String(decoding: data, as: Unicode.ASCII.self)
            return box("CropBox", in: text) ?? box("MediaBox", in: text)
        }

        private static func box(_ name: String, in text: String) -> (width: Double, height: Double)? {
            guard let key = text.range(of: "/\(name)") else { return nil }
            let tail = text[key.upperBound...].drop { $0 == " " || $0 == "\n" || $0 == "\r" || $0 == "\t" }
            guard tail.first == "[", let close = tail.firstIndex(of: "]") else { return nil }
            let numbers = tail[tail.index(after: tail.startIndex)..<close]
                .split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\r" || $0 == "\t" })
                .compactMap { Double($0) }
            guard numbers.count == 4 else { return nil }
            let width = abs(numbers[2] - numbers[0]), height = abs(numbers[3] - numbers[1])
            guard width > 0, height > 0 else { return nil }
            return (width, height)
        }
    }
}
