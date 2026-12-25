import Foundation

/// kThemeRenditionAttribute IDs for StorageVersion 17 (Xcode 26).
///
/// Values determined by dumping the KEYFORMAT block of an actool-produced
/// Assets.car (`xcrun assetutil --info`). Older CoreUI versions used a
/// different numbering; do not rely on writeups that predate Xcode 14.
enum AttributeID: UInt32 {
    case element = 1
    case part = 2
    case layoutDirection = 4
    case appearance = 7
    case dimension1 = 8
    case dimension2 = 9
    case state = 10
    case scale = 12
    case localization = 13
    case idiom = 15
    case subtype = 16
    case identifier = 17
    case widthClass = 20
    case heightClass = 21
    case memory = 22
    case graphicsFeatureSet = 23
    case displayGamut = 24
    case deploymentTarget = 25
    case glyphWeight = 26
    case glyphSize = 27
}

/// Every attribute in the order actool (Xcode 26.6) lists them in `KEYFORMAT`, which the
/// tokens of the rendition keys follow. CoreUI binary-searches rendition keys by raw byte
/// comparison, so the order matters.
let keyAttributeOrder: [AttributeID] = [
    .appearance,
    .localization,
    .scale,
    .idiom,
    .subtype,
    .glyphWeight,
    .glyphSize,
    .dimension2,
    .dimension1,
    .deploymentTarget,
    .displayGamut,
    .layoutDirection,
    .widthClass,
    .heightClass,
    .graphicsFeatureSet,
    .memory,
    .identifier,
    .element,
    .part,
    .state,
]

/// The attributes every catalog lists, even when all its keys have 0 for them.
private let permanentAttributes: Set<AttributeID> = [.scale, .idiom, .subtype, .identifier, .element, .part, .state]

/// The key format of a catalog: actool leaves out an attribute that is 0 in every key.
func keyFormat(for keys: [RenditionKey]) -> [AttributeID] {
    keyAttributeOrder.filter { attribute in
        permanentAttributes.contains(attribute) || keys.contains { $0.value(for: attribute) != 0 }
    }
}

/// `kfmt` block payload.
enum KeyFormatBlock {
    static let magic: UInt32 = 0x6B666D74 // 'kfmt' as LE multi-char constant

    static func data(attributes: [AttributeID]) -> Data {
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
