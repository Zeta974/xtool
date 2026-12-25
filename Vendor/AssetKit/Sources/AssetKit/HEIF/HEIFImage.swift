import Foundation

/// A picture of a HEIF file, decoded: put together from its tiles and cropped, but
/// not turned.
struct HEIFImage {
    var width: Int
    var height: Int
    /// Premultiplied sRGB.
    var pixelsBGRA: [UInt8]

    init(_ item: HEIFFile.Item, of file: HEIFFile, decoder: any HEVCDecoder) throws {
        let picture = try HEIFPicture(item)
        let plane = try Self.decode(item, picture: picture, of: file, decoder: decoder)
        (width, height) = picture.visibleSize
        pixelsBGRA = plane

        let alphaTypes = ["urn:mpeg:hevc:2015:auxid:1", "urn:mpeg:mpegB:cicp:systems:auxiliary:alpha"]
        let alpha = file.references.filter { $0.type == "auxl" && $0.to.contains(item.id) }
            .compactMap { file.item($0.from) }
            .first { alpha in
                alpha.property("auxC").map { type in alphaTypes.contains { type.dropFirst(4).starts(with: $0.utf8) } } ?? false
            }
        guard let alpha else { return }
        let alphaPicture = try HEIFPicture(alpha)
        guard alphaPicture.visibleSize == (width, height) else { throw HEIFFile.malformed("alpha of another size") }
        let opacity = try Self.decode(alpha, picture: alphaPicture, of: file, decoder: decoder)
        for start in stride(from: 0, to: pixelsBGRA.count, by: 4) {
            let value = opacity[start]
            guard value < 255 else { continue }
            for channel in start..<start + 3 {
                pixelsBGRA[channel] = UInt8((UInt16(pixelsBGRA[channel]) * UInt16(value) + 127) / 255)
            }
            pixelsBGRA[start + 3] = value
        }
    }

    /// The picture's pixels in BGRA, opaque.
    private static func decode(
        _ item: HEIFFile.Item, picture: HEIFPicture, of file: HEIFFile, decoder: any HEVCDecoder
    ) throws -> [UInt8] {
        let tiles: [HEIFFile.Item]
        var columns = 1
        if item.type == "grid" {
            // Version, flags, rows and columns (one less); the size is also in `ispe`.
            guard item.data.count >= 4 else { throw HEIFFile.malformed("grid without a size") }
            columns = Int(item.data[3]) + 1
            tiles = file.references.filter { $0.type == "dimg" && $0.from == item.id }.flatMap(\.to).compactMap(file.item)
            guard tiles.count == columns * (Int(item.data[2]) + 1) else { throw HEIFFile.malformed("missing tiles") }
        } else {
            tiles = [item]
        }
        let first = try HEIFPicture(tiles[0])
        let tile = (width: first.width, height: first.height)
        guard columns * tile.width >= picture.width, tiles.count / columns * tile.height >= picture.height else {
            throw HEIFFile.malformed("tiles too small")
        }

        let stream = try HEVCStream(tiles)
        let format = stream.format
        let decoded = [UInt8](try decoder.decode(stream: stream.data))
        let tileLength = format.byteCount(width: tile.width, height: tile.height)
        guard decoded.count == tileLength * tiles.count else {
            throw HEIFFile.malformed("decoded to \(decoded.count) bytes instead of \(tileLength * tiles.count)")
        }

        let color = [picture, first].first { $0.matrixCoefficients != nil }
        let converter = YCbCrConverter(
            matrixCoefficients: color?.matrixCoefficients ?? stream.color?.matrixCoefficients ?? 6,
            isFullRange: color?.isFullRange ?? stream.color?.isFullRange ?? true,
            bitDepth: format.bitDepth,
            isCoarse: format.bitDepth == 8 && format.chroma.map { $0 == (2, 2) } ?? false && !(picture.crop?.isOdd ?? false)
        )
        let profile = picture.iccProfile ?? first.iccProfile
        let source = SourceColor(iccProfile: profile, gamma: nil, hasSRGBChunk: false)

        let visible = picture.crop ?? .init(x: 0, y: 0, width: picture.width, height: picture.height)
        var out = [UInt8](repeating: 255, count: visible.width * visible.height * 4)
        let size = format.bitDepth > 8 ? 2 : 1
        decoded.withUnsafeBufferPointer { decoded in
            func value(_ offset: Int) -> Int {
                size == 1 ? Int(decoded[offset]) : Int(decoded[offset]) | Int(decoded[offset + 1]) << 8
            }
            for row in 0..<visible.height {
                let y = visible.y + row, inTile = y % tile.height
                for column in 0..<visible.width {
                    let x = visible.x + column
                    let start = (y / tile.height * columns + x / tile.width) * tileLength
                    let brightness = value(start + (inTile * tile.width + x % tile.width) * size)
                    let target = (row * visible.width + column) * 4
                    let rgb: (UInt8, UInt8, UInt8)
                    if let chroma = format.chroma {
                        let width = HEVCStream.Format.half(tile.width, chroma.across)
                        let height = HEVCStream.Format.half(tile.height, chroma.down)
                        let offset = inTile / chroma.down * width + x % tile.width / chroma.across
                        let blue = start + (tile.width * tile.height + offset) * size
                        rgb = converter.convert(brightness, value(blue), value(blue + width * height * size))
                    } else {
                        let gray = converter.gray(brightness)
                        rgb = (gray, gray, gray)
                    }
                    out[target] = rgb.2
                    out[target + 1] = rgb.1
                    out[target + 2] = rgb.0
                }
            }
        }
        if !source.isSRGB {
            for start in stride(from: 0, to: out.count, by: 4) {
                func wide(_ channel: Int) -> UInt16 { UInt16(out[start + channel]) * 257 }
                (out[start + 2], out[start + 1], out[start]) = source.toSRGB(wide(2), wide(1), wide(0))
            }
        }
        return out
    }
}
