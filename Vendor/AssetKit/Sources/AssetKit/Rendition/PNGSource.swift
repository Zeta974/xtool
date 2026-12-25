import Foundation
import PNG

/// In-memory adapter for swift-png's `PNG.BytestreamSource`. Lets us decode
/// PNG bytes that come from a `Data` buffer (e.g. fresh output from an SVG
/// rasteriser) without round-tripping through a temp file.
private struct MemoryBytestream: PNG.BytestreamSource {
    var bytes: [UInt8]
    var offset: Int = 0
    mutating func read(count: Int) -> [UInt8]? {
        guard offset + count <= bytes.count else { return nil }
        defer { offset += count }
        return Array(bytes[offset..<offset + count])
    }
}

/// PNG source handler: produces one bitmap rendition with BGRA-premultiplied
/// pixels. Shared by both `.imageset` (kind=.image) and `.appiconset`
/// (kind=.appIcon) paths; the caller picks the kind via the Context.
enum PNGSource {
    struct Context {
        var assetName: String
        var idiom: Idiom
        var scale: Scale?
        var appearance: UInt16
        /// The entry's display gamut, if it is for one only.
        var gamut: Gamut?
        /// Whether a P3 entry stands for sRGB displays too, because the set has nothing else for them.
        var isForSRGBToo = false
        var filename: String
        var kind: BitmapBody.Kind
    }

    /// The image's renditions: 8-bit sRGB, plus a 16-bit one keyed for P3 displays when the
    /// file's color profile is wider than sRGB. An entry for one display gamut only gets its own,
    /// except that a P3 entry on its own gets both.
    static func renditions(bytes: Data, context: Context) throws -> [Rendition] {
        let image = try decode(bytes)
        let body = BitmapBody(
            width: image.width,
            height: image.height,
            pixelsBGRA: image.pixelsBGRA,
            colorSpaceID: Gamut.sRGB.colorSpaceID,
            kind: context.kind,
            orientation: context.kind == .image ? ImageOrientation.ofPNG(bytes) : 1,
            renditionName: context.filename
        )
        func rendition(_ body: BitmapBody, gamut: Gamut) -> Rendition {
            Rendition(
                name: context.assetName,
                idiom: context.idiom,
                scale: context.scale,
                appearance: context.appearance,
                gamut: gamut,
                body: .bitmap(body)
            )
        }
        guard let widePixels = image.widePixels, context.gamut != .sRGB else {
            let gamut = context.gamut ?? .sRGB
            return (context.isForSRGBToo ? [rendition(body, gamut: .sRGB)] : []) + [rendition(body, gamut: gamut)]
        }
        var wide = body
        wide.widePixels = widePixels
        let wideRendition = rendition(wide, gamut: .displayP3)
        let isWideOnly = context.gamut == .displayP3 && !context.isForSRGBToo
        return isWideOnly ? [wideRendition] : [rendition(body, gamut: .sRGB), wideRendition]
    }

    struct DecodedImage {
        var width: UInt32
        var height: UInt32
        /// Premultiplied 8-bit sRGB.
        var pixelsBGRA: [UInt8]
        /// See `BitmapBody.widePixels`; nil unless the file's color profile is wider than sRGB.
        var widePixels: [UInt8]?
    }

    /// Decode PNG bytes to BGRA-premultiplied pixels. Shared with SVGSource's
    /// rasterised fanout, which feeds PNG bytes returned by the SVG rasteriser
    /// straight through this path.
    static func decodeBGRA(_ bytes: Data) throws -> (UInt32, UInt32, [UInt8]) {
        let image = try decode(bytes)
        return (image.width, image.height, image.pixelsBGRA)
    }

    static func decode(_ bytes: Data) throws -> DecodedImage {
        var blob = MemoryBytestream(bytes: [UInt8](bytes))
        let image = try PNG.Image.decompress(stream: &blob)
        let metadata = image.metadata
        let source = SourceColor(
            iccProfile: metadata.colorProfile?.profile,
            gamma: metadata.gamma.map { Double($0.value.points) / 100_000 },
            hasSRGBChunk: metadata.colorRendering != nil
        )
        var out = DecodedImage(width: UInt32(image.size.x), height: UInt32(image.size.y), pixelsBGRA: [])
        if source.isSRGB {
            out.pixelsBGRA = untouchedBGRA(image)
        } else {
            out.pixelsBGRA = convertedBGRA(image, from: source)
            if case .rgb(let converter) = source, converter.isWide {
                out.widePixels = widePixels(image, converter: converter)
            }
        }
        return out
    }

    private static func untouchedBGRA(_ image: PNG.Image) -> [UInt8] {
        let rgba: [PNG.RGBA<UInt8>] = image.unpack(as: PNG.RGBA<UInt8>.self)
        var out = [UInt8](repeating: 0, count: rgba.count * 4)
        for i in 0..<rgba.count {
            let px = rgba[i]
            let a = UInt16(px.a)
            let r = UInt8((UInt16(px.r) * a + 127) / 255)
            let g = UInt8((UInt16(px.g) * a + 127) / 255)
            let b = UInt8((UInt16(px.b) * a + 127) / 255)
            let base = i * 4
            out[base + 0] = b
            out[base + 1] = g
            out[base + 2] = r
            out[base + 3] = px.a
        }
        return out
    }

    /// Converts a PNG with an ICC profile or gAMA chunk to premultiplied sRGB BGRA,
    /// clipping colors sRGB can't show, like actool's 8-bit rendition. Reads the
    /// source at 16 bits so 16-bit PNGs keep their precision until the end.
    private static func convertedBGRA(_ image: PNG.Image, from source: SourceColor) -> [UInt8] {
        let rgba: [PNG.RGBA<UInt16>] = image.unpack(as: PNG.RGBA<UInt16>.self)
        // Pixels repeat a lot (flat colors, gradients' steps): cache conversions.
        var cache: [UInt64: (UInt8, UInt8, UInt8)] = [:]
        var out = [UInt8](repeating: 0, count: rgba.count * 4)
        for i in 0..<rgba.count {
            let px = rgba[i]
            let key = UInt64(px.r) << 32 | UInt64(px.g) << 16 | UInt64(px.b)
            let rgb: (UInt8, UInt8, UInt8)
            if let hit = cache[key] {
                rgb = hit
            } else {
                rgb = source.toSRGB(px.r, px.g, px.b)
                cache[key] = rgb
            }
            let a = UInt16(px.a >> 8)
            let base = i * 4
            out[base + 0] = UInt8((UInt16(rgb.2) * a + 127) / 255)
            out[base + 1] = UInt8((UInt16(rgb.1) * a + 127) / 255)
            out[base + 2] = UInt8((UInt16(rgb.0) * a + 127) / 255)
            out[base + 3] = UInt8(a)
        }
        return out
    }

    /// The 16-bit copy: premultiplied half-float RGBA in extended sRGB.
    private static func widePixels(_ image: PNG.Image, converter: ExtendedSRGBConverter) -> [UInt8] {
        let rgba: [PNG.RGBA<UInt16>] = image.unpack(as: PNG.RGBA<UInt16>.self)
        var cache: [UInt64: UInt64] = [:]
        var out: [UInt64] = []
        out.reserveCapacity(rgba.count)
        for px in rgba {
            let key = UInt64(px.r) << 48 | UInt64(px.g) << 32 | UInt64(px.b) << 16 | UInt64(px.a)
            if let hit = cache[key] {
                out.append(hit)
                continue
            }
            let color = converter.convert(px.r, px.g, px.b)
            let alpha = Float(px.a) / 65535
            func half(_ value: Int32) -> UInt64 {
                UInt64(ExtendedSRGBConverter.halfBits(Float(value) / 4096 * alpha))
            }
            let pixel = half(color.red) | half(color.green) << 16 | half(color.blue) << 32
                | UInt64(ExtendedSRGBConverter.halfBits(alpha)) << 48
            cache[key] = pixel.littleEndian
            out.append(pixel.littleEndian)
        }
        return out.withUnsafeBytes { Array($0) }
    }
}
