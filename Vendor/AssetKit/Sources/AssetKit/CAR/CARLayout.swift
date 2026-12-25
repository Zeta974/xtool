import Foundation

/// Per-asset facts CARWriter consults when emitting tree-shaped blocks
/// (FACETKEYS, BITMAPKEYS). Built once from the rendition list and queried
/// by both tree builders.
struct AssetFacts {
    let name: String
    let identifier: UInt16
    let kind: FacetKeys.Kind
    let keys: [RenditionKey]
}

/// One-time derivation of facts CARWriter consults across multiple BOM
/// blocks: per-asset facts in canonical (sorted-by-name) order, plus the
/// set of appearances that actually show up in the rendition list.
///
/// Single scan over the rendition list in `init`; everything downstream is
/// cached lookups. Replaces the three independent rendition scans CARWriter
/// previously did for FACETKEYS, APPEARANCEKEYS, and BITMAPKEYS.
struct CARLayout {
    /// Per-asset facts sorted by asset name. Tree-emitting blocks iterate
    /// this array directly; the sort matches BOM tree binary-search order.
    let assets: [AssetFacts]
    let usedAppearances: Set<UInt16>
    /// Every rendition with its key, in the order actool writes them.
    let renditions: [KeyedRendition]
    /// The numbers of the languages some renditions are for.
    let localizations: [String: UInt16]
    /// The attributes in the catalog's rendition keys.
    let attributes: [AttributeID]

    init(renditions: [Rendition]) {
        let identifiers = NameIdentifiers.assign(to: Array(Set(renditions.map(\.name))))
        let localizations = LocalizationKeys.identifiers(for: Set(renditions.compactMap(\.variant.locale)))
        self.localizations = localizations
        let keyed = renditions.map { rendition in
            var key = RenditionKey(rendition: rendition)
            key.identifier = identifiers[rendition.name]!
            if let locale = rendition.variant.locale { key.localization = localizations[locale]! }
            return KeyedRendition(key: key, rendition: rendition)
        }
        let grouped = Dictionary(grouping: keyed, by: \.rendition.name)
        self.assets = grouped.keys.sorted(by: NameIdentifiers.isBefore).map { name in
            // `grouped[name]!` is safe: we are iterating its own keys.
            let assetRenditions = grouped[name]!
            // All renditions for one asset share the same FacetKeys.Kind:
            // imageset, colorset, and appiconset producers each emit exactly
            // one kind per asset. Classifying off the first rendition is
            // therefore equivalent to classifying off any of them.
            return AssetFacts(
                name: name,
                identifier: identifiers[name]!,
                kind: Self.facetKind(for: assetRenditions.map(\.rendition)),
                keys: assetRenditions.map(\.key)
            )
        }

        self.usedAppearances = Set(renditions.map(\.appearance)).union([AppearanceKeys.any])

        // Atlases aren't assets: only this list has them.
        let all = Atlases.pack(keyed)
        let attributes = keyFormat(for: all.map(\.key))
        self.attributes = attributes
        let sorted = all
            .map { (tokens: attributes.map($0.key.value(for:)), item: $0) }
            .sorted { $0.tokens.lexicographicallyPrecedes($1.tokens) }
        self.renditions = Self.treeOrder(sorted.map(\.item)[...])
    }

    /// actool goes through the sorted renditions like through a balanced binary tree: first
    /// the middle one, then those before it, then those after it, each part in the same way.
    private static func treeOrder<Element>(_ sorted: ArraySlice<Element>) -> [Element] {
        guard !sorted.isEmpty else { return [] }
        let middle = sorted.startIndex + sorted.count / 2
        return [sorted[middle]] + treeOrder(sorted[..<middle]) + treeOrder(sorted[(middle + 1)...])
    }

    private static func facetKind(for renditions: [Rendition]) -> FacetKeys.Kind {
        guard renditions[0].symbol == nil else {
            return .symbol(hasBitmaps: renditions.contains { if case .bitmap = $0.body { true } else { false } })
        }
        let rendition = renditions[0]
        switch rendition.body {
        case .bitmap(let body):
            switch body.kind {
            case .appIcon: return .appIcon
            case .image, .photo, .atlas: return .image
            }
        case .color: return .color
        // Preserved-source renditions live in the `.image` category at every
        // layer above the CSI body: FACETKEYS, BITMAPKEYS, and the rendition
        // key all reuse the same element/part as a generic PNG imageset.
        // The source format only shows up in the CSI header's pixelFormat.
        case .preservedSource: return .image
        // Data sets too: actool gives them the image facet and BITMAPKEYS row.
        case .data: return .image
        case .multiSized: return .appIcon
        case .glyph: return .symbol(hasBitmaps: false)
        }
    }
}
