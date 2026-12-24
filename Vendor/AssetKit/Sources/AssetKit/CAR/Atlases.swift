import Foundation

/// Where a packed image is: the key of its atlas, and its place there from the bottom left.
struct AtlasLink: Sendable, Equatable {
    var atlas: RenditionKey
    var x: UInt32
    var y: UInt32
}

/// One entry of the `RENDITIONS` tree.
struct KeyedRendition: Sendable {
    var key: RenditionKey
    var rendition: Rendition
    /// Set for an image whose pixels are in an atlas.
    var link: AtlasLink?
}

/// Moves small images into shared ones ("ZZZZPackedAsset"), like actool (Xcode 26.6).
///
/// Images share an atlas when their keys are the same apart from the asset, the
/// layout direction and the symbol's weight and size, and they are stored the same way: opaque or not, gray or not. Worked out
/// from the CatalogKeysProbe, ColorProbe, AssetKindsProbe and SymbolProbe references.
enum Atlases {
    private struct Group: Hashable {
        /// The atlas's key, without the number that tells atlases with the same key apart.
        var key: RenditionKey
        var isOpaque: Bool
        var isGray: Bool
        /// App icons aren't compressed like images, so they have their own atlases.
        var isAppIcon: Bool

        var name: String {
            "ZZZZPackedAsset-\(key.scale).\(isOpaque ? 1 : 0).\(isGray ? 1 : 0)-gamut\(key.displayGamut)"
        }
    }

    private struct Candidate {
        var index: Int
        var body: BitmapBody
        /// The image's key.
        var tokens: [UInt16]
        var area: Int { Int(body.width) * Int(body.height) }
    }

    static func pack(_ renditions: [KeyedRendition]) -> [KeyedRendition] {
        var groups: [Group: [Candidate]] = [:]
        for (index, item) in renditions.enumerated() {
            guard case .bitmap(let body) = item.rendition.body, body.kind == .image || body.kind == .appIcon,
                  body.width > 0, body.height > 0, fits(body, scale: item.key.scale) else { continue }
            let group = Group(
                key: item.key.atlasKey,
                isOpaque: body.isOpaque,
                isGray: item.key.displayGamut == 0 && body.grayPixels != nil,
                isAppIcon: body.isAppIcon
            )
            groups[group, default: []].append(Candidate(
                index: index, body: body, tokens: keyAttributeOrder.map(item.key.value(for:))
            ))
        }

        var out = renditions
        var counts: [RenditionKey: UInt16] = [:]
        // Atlases with the same key are numbered with the transparent ones first, then color ones.
        let ordered = groups.sorted { ($0.key.isOpaque ? 2 : 0) + ($0.key.isGray ? 1 : 0)
            < ($1.key.isOpaque ? 2 : 0) + ($1.key.isGray ? 1 : 0) }
        for (group, candidates) in ordered where candidates.count > 1 {
            // The largest image first; images of the same size in the order of their keys.
            let sorted = candidates.sorted {
                $0.area != $1.area ? $0.area > $1.area : $0.tokens.lexicographicallyPrecedes($1.tokens)
            }
            let parts = divide(sorted, scale: group.key.scale)
            let first = counts[group.key, default: 0]
            counts[group.key] = first + UInt16(parts.count)
            // The numbers follow the atlases sorted by name, so the eleventh comes after the second.
            for (number, index) in parts.indices.sorted(by: { String($0) < String($1) }).enumerated() {
                let part = parts[index]
                var key = group.key
                key.dimension1 = first + UInt16(number)
                let placement = AtlasPacker.place(part.map {
                    AtlasPacker.Size(width: Int($0.body.width), height: Int($0.body.height))
                })
                for (candidate, origin) in zip(part, placement.origins) {
                    out[candidate.index].link = AtlasLink(atlas: key, x: UInt32(origin.x), y: UInt32(origin.y))
                }
                out.append(KeyedRendition(key: key, rendition: rendition(for: part, group: group, placement: placement)))
            }
        }
        return out
    }

    private static func fits(_ body: BitmapBody, scale: UInt16) -> Bool {
        Int(body.width) * Int(body.height) <= areaLimit(scale: scale)
    }

    /// The most pixels an image can have to be packed, and how many make an atlas full.
    private static func areaLimit(scale: UInt16) -> Int { 18_050 * Int(max(scale, 1)) }

    /// Splits a group's images over atlases: one is full with the image that takes it over the
    /// limit. In about 1 atlas out of 25, Xcode adds 3 or more further images, by a rule that
    /// isn't known.
    private static func divide(_ candidates: [Candidate], scale: UInt16) -> [[Candidate]] {
        var parts: [[Candidate]] = []
        var current: [Candidate] = []
        var area = 0
        for candidate in candidates {
            current.append(candidate)
            area += candidate.area
            if area >= areaLimit(scale: scale) {
                // An image that fills an atlas by itself stays out of one.
                if current.count > 1 { parts.append(current) }
                current = []
                area = 0
            }
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    /// Draws the images into one, each with its edge repeated by one pixel.
    private static func rendition(
        for candidates: [Candidate], group: Group, placement: AtlasPacker.Placement
    ) -> Rendition {
        let width = placement.size.width, height = placement.size.height
        func draw(_ bytesPerPixel: Int, background: [UInt8], _ pixels: (BitmapBody) -> [UInt8]) -> [UInt8] {
            var out = [UInt8]()
            out.reserveCapacity(width * height * bytesPerPixel)
            for _ in 0..<width * height { out.append(contentsOf: background) }
            for (candidate, origin) in zip(candidates, placement.origins) {
                let source = pixels(candidate.body)
                let columns = Int(candidate.body.width), rows = Int(candidate.body.height)
                let top = height - origin.y - rows
                for row in -1...rows where 0..<height ~= top + row {
                    let from = min(max(row, 0), rows - 1) * columns * bytesPerPixel
                    let line = source[from..<from + columns * bytesPerPixel]
                    let start = ((top + row) * width + origin.x - 1) * bytesPerPixel
                    let edged = line.prefix(bytesPerPixel) + line + line.suffix(bytesPerPixel)
                    // The repeated edge of images at the atlas's own edge can fall outside.
                    let end = min(start + edged.count, (top + row + 1) * width * bytesPerPixel)
                    out.replaceSubrange(start..<end, with: edged.prefix(end - start))
                }
            }
            return out
        }
        // The free pixels are transparent, except in opaque gray atlases, which have no alpha.
        let background: [UInt8] = group.isOpaque && group.isGray ? [0, 0, 0, 255] : [0, 0, 0, 0]
        // Atlases for P3 displays are wide even when their images aren't.
        let isWide = group.key.displayGamut == 1
        let body = BitmapBody(
            width: UInt32(width),
            height: UInt32(height),
            pixelsBGRA: draw(4, background: background, \.pixelsBGRA),
            widePixels: isWide ? draw(8, background: [UInt8](repeating: 0, count: 8)) { $0.widenedPixels } : nil,
            colorSpaceID: candidates[0].body.colorSpaceID,
            kind: .atlas(isOpaque: group.isOpaque, isAppIcon: group.isAppIcon),
            renditionName: group.name
        )
        return Rendition(
            name: group.name, idiom: .universal, scale: Scale(rawValue: "\(group.key.scale)x"),
            appearance: group.key.appearance, gamut: nil, body: .bitmap(body)
        )
    }
}

extension RenditionKey {
    /// The key of the atlas for images with this key.
    fileprivate var atlasKey: RenditionKey {
        var key = self
        key.identifier = 0
        key.layoutDirection = 0
        key.dimension2 = 0
        key.glyphWeight = 0
        key.glyphSize = 0
        key.element = Element.atlas.rawValue
        key.part = Part.image.rawValue
        return key
    }
}
