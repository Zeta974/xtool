import Foundation

/// HEIC photos are stored twice, as Xcode does: the file itself for iOS 11 and later, which is
/// what every supported iPhone shows, and before it a bitmap for older ones, with 5 bits per
/// color when the photo is opaque.
enum HEICSource {
    /// Without a `decoder` there is only the file.
    static func renditions(
        bytes: Data, context: JPEGSource.Context, decoder: (any HEVCDecoder)?
    ) throws -> [Rendition] {
        let file = try HEIFFile(bytes)
        // Not the primary one, if the file has several.
        guard let first = file.pictures.first else { throw HEIFFile.malformed("not a HEVC picture") }
        let picture = try HEIFPicture(first)
        func rendition(_ body: Rendition.Body) -> Rendition {
            Rendition(
                name: context.assetName,
                idiom: context.idiom,
                scale: context.scale,
                appearance: context.appearance,
                gamut: context.gamut,
                body: body
            )
        }

        var out: [Rendition] = []
        if let decoder {
            let image = try HEIFImage(first, of: file, decoder: decoder)
            out.append(rendition(.bitmap(BitmapBody(
                width: UInt32(image.width),
                height: UInt32(image.height),
                pixelsBGRA: image.pixelsBGRA,
                colorSpaceID: Gamut.sRGB.colorSpaceID,
                kind: .photo,
                orientation: picture.orientation,
                renditionName: context.filename
            ))))
        }
        // The slices are only in the bitmap: iOS cuts the file's picture itself.
        var photo = PreservedSourceBody.Photo(
            width: UInt32(picture.visibleSize.width),
            height: UInt32(picture.visibleSize.height),
            orientation: picture.orientation,
            insets: context.insets
        )
        photo.layout = context.resizing
            .flatMap { Slicing.Cut($0, width: photo.width, height: photo.height) }?.slicing.layout
        out.append(rendition(.preservedSource(PreservedSourceBody(
            format: .heic(photo),
            sourceData: try HEIFWriter.rewrite(file) ?? bytes,
            renditionName: context.filename
        ))))
        return out
    }
}
