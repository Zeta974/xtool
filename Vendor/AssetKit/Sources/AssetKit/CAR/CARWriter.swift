import Foundation

/// Orchestrates the BOM container and CAR-specific blocks/trees.
///
/// Blocks and variables are in actool's order (Xcode 26.6). The order of the
/// variables matters: CoreUI's `UIImage(named:)` lookup walks them in order and
/// silently finds nothing when it doesn't match the reference shape.
struct CARWriter: Sendable {
    var deploymentTarget: String
    var renditions: [Rendition]

    func write() async throws -> Data {
        let layout = CARLayout(renditions: renditions)
        var bom = BOMWriter()

        let header = CARHeaderBlock.data(renditionCount: UInt32(layout.renditions.count))
        bom.setVariable("CARHEADER", blockID: bom.addBlock(header))

        let renditionTree = BOMTree(in: &bom)
        bom.setVariable("RENDITIONS", blockID: renditionTree.headerID)
        let facetTree = BOMTree(in: &bom)
        bom.setVariable("FACETKEYS", blockID: facetTree.headerID)
        // actool leaves this out when the catalog has nothing but data sets.
        if renditions.contains(where: { if case .data = $0.body { false } else { true } }) {
            let appearanceTree = BOMTree(in: &bom)
            bom.setVariable("APPEARANCEKEYS", blockID: appearanceTree.headerID)
            appearanceTree.fill(AppearanceKeys.entries(used: layout.usedAppearances), in: &bom)
        }
        if !layout.localizations.isEmpty {
            let localizationTree = BOMTree(in: &bom)
            bom.setVariable("LOCALIZATIONKEYS", blockID: localizationTree.headerID)
            localizationTree.fill(LocalizationKeys.entries(for: layout.localizations), in: &bom)
        }
        facetTree.fill(layout.assets.map { asset in
            BOMTree.Entry(
                key: FacetKeys.key(for: asset.name),
                value: FacetKeys.value(identifier: asset.identifier, kind: asset.kind)
            )
        }, in: &bom)
        bom.setVariable("KEYFORMAT", blockID: bom.addBlock(KeyFormatBlock.data(attributes: layout.attributes)))
        // Compressing the images takes most of the time.
        let encoded = try await layout.renditions.parallelMap { csiData(for: $0) }
        renditionTree.fill(zip(layout.renditions, encoded).map { item, data in
            BOMTree.Entry(key: item.key.encode(attributes: layout.attributes), value: data)
        }, in: &bom)
        bom.setVariable(
            "EXTENDED_METADATA",
            blockID: bom.addBlock(ExtendedMetadata.data(deploymentTarget: deploymentTarget))
        )

        if !layout.assets.isEmpty {
            let bitmapTree = BOMTree(in: &bom)
            bom.setVariable("BITMAPKEYS", blockID: bitmapTree.headerID)
            let keys = Dictionary(uniqueKeysWithValues: layout.assets.map { ($0.identifier, $0.keys) })
            var seen: Set<UInt16> = []
            let identifiers = layout.renditions.map(\.key.identifier).filter { $0 != 0 && seen.insert($0).inserted }
            bitmapTree.fill(BitmapKeys.order(of: identifiers).map { identifier in
                BOMTree.InlineKeyEntry(
                    key: UInt32(identifier),
                    value: BitmapKeys.descriptor(keys: keys[identifier]!, attributes: layout.attributes)
                )
            }, blockSize: 1024, in: &bom)
        }

        return bom.finalize()
    }

    private func csiData(for item: KeyedRendition) -> Data {
        let rendition = item.rendition
        switch rendition.body {
        case .bitmap(let body):
            let scaleFactor = UInt32(rendition.scale?.factor ?? 1) * 100
            if let link = item.link {
                return CSIWriter.packedBitmap(
                    body: body,
                    link: link,
                    scaleFactor: scaleFactor,
                    templateMode: rendition.templateMode,
                    isMirrored: rendition.variant.isMirrored,
                    isSymbol: rendition.symbol != nil
                )
            }
            return CSIWriter.bitmap(
                name: rendition.name,
                body: body,
                scaleFactor: scaleFactor,
                templateMode: rendition.templateMode,
                isMirrored: rendition.variant.isMirrored
            )
        case .color(let body):
            return CSIWriter.color(name: rendition.name, body: body)
        case .data(let body):
            return CSIWriter.data(body: body)
        case .glyph(let body):
            return CSIWriter.glyph(body: body)
        case .multiSized(let body):
            return CSIWriter.multiSized(name: rendition.name, body: body)
        case .preservedSource(let body):
            // SVG renditions are scale-free; the reference leaves
            // scaleFactor=0 for them. JPGs respect the @Nx suffix the same
            // way PNGs do.
            let scaleFactor: UInt32 = {
                switch body.format {
                case .svg, .pdf: return 0
                case .jpeg, .heic: return UInt32(rendition.scale?.factor ?? 1) * 100
                }
            }()
            return CSIWriter.preservedSource(
                body: body,
                scaleFactor: scaleFactor,
                templateMode: rendition.templateMode
            )
        }
    }
}
