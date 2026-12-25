import Foundation

/// LOCALIZATIONKEYS tree: maps the languages of localized assets to the numbers that stand for
/// them in rendition keys. Only catalogs with localized assets have it.
enum LocalizationKeys {
    /// The formula is the one for asset names.
    static func identifiers(for locales: Set<String>) -> [String: UInt16] {
        NameIdentifiers.assign(to: Array(locales))
    }

    static func entries(for identifiers: [String: UInt16]) -> [BOMTree.Entry] {
        identifiers.sorted { $0.key < $1.key }.map { locale, identifier in
            var value = ByteWriter()
            value.writeLE(identifier)
            return BOMTree.Entry(key: Data(locale.utf8), value: value.data)
        }
    }
}
