import Foundation

/// kThemeRenditionAttribute IDs for CoreUI 970 (StorageVersion 17, Xcode 26).
///
/// Values determined by dumping the KEYFORMAT block of an actool-produced
/// Assets.car (`xcrun assetutil --info`). Older CoreUI versions used a
/// different numbering; do not rely on writeups that predate Xcode 14.
enum AttributeID: UInt32 {
    case element = 1
    case part = 2
    case layoutDirection = 4
    case appearance = 7
    case dimension2 = 9
    case scale = 12
    case localization = 13
    case idiom = 15
    case subtype = 16
    case identifier = 17
    case displayGamut = 24
    case deploymentTarget = 25
    case glyphWeight = 26
    case glyphSize = 27
}

/// Attribute order CoreUI 970 emits in `KEYFORMAT` (and which the rendition key
/// tuple positions mirror exactly). Order is significant: CoreUI binary-searches
/// rendition keys by raw byte comparison after packing them into this slot
/// layout.
let v1KeyFormat: [AttributeID] = [
    .appearance,
    .localization,
    .scale,
    .idiom,
    .subtype,
    .dimension2,
    .displayGamut,
    .identifier,
    .element,
    .part,
]

/// The key format of a catalog: `v1KeyFormat`, plus the attributes of symbols when it has
/// any, where actool puts them (Xcode 26.6, SymbolProbe reference).
func keyFormat(for renditions: [Rendition]) -> [AttributeID] {
    let symbols = renditions.compactMap(\.symbol)
    guard !symbols.isEmpty else { return v1KeyFormat }
    return v1KeyFormat.flatMap { attribute -> [AttributeID] in
        switch attribute {
        case .dimension2: [.glyphWeight, .glyphSize, .dimension2]
        case .identifier where symbols.contains { $0.direction != 0 }: [.deploymentTarget, .layoutDirection, .identifier]
        case .identifier: [.deploymentTarget, .identifier]
        default: [attribute]
        }
    }
}

/// `kfmt` block payload.
enum KeyFormatBlock {
    static let magic: UInt32 = 0x6B666D74 // 'kfmt' as LE multi-char constant

    static func data(attributes: [AttributeID] = v1KeyFormat) -> Data {
        var w = ByteWriter()
        w.writeLE(magic)
        w.writeLE(UInt32(0))                            // version
        w.writeLE(UInt32(attributes.count))             // maximumRenditionKeyTokenCount
        for attr in attributes {
            w.writeLE(attr.rawValue)
        }
        return w.data
    }
}
