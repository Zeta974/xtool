import Foundation

/// Orchestrates the BOM container and CAR-specific blocks/trees.
///
/// Blocks and variables are in actool's order (Xcode 26.6). The order of the
/// variables matters: CoreUI's `UIImage(named:)` lookup walks them in order and
/// silently finds nothing when it doesn't match the reference shape.
struct CARWriter: Sendable {
    var deploymentTarget: String
    var renditions: [Rendition]

    func write() throws -> Data {
        let layout = CARLayout(renditions: renditions)
        let keys = renditions.map(RenditionKey.init(rendition:))
        let attributes = keyFormat(for: keys)
        var bom = BOMWriter()

        bom.setVariable("CARHEADER", blockID: bom.addBlock(CARHeaderBlock.data(renditionCount: UInt32(renditions.count))))

        let renditionTree = BOMTree(in: &bom)
        bom.setVariable("RENDITIONS", blockID: renditionTree.headerID)
        let facetTree = BOMTree(in: &bom)
        bom.setVariable("FACETKEYS", blockID: facetTree.headerID)
        let appearanceTree = BOMTree(in: &bom)
        bom.setVariable("APPEARANCEKEYS", blockID: appearanceTree.headerID)

        appearanceTree.fill(AppearanceKeys.entries(used: layout.usedAppearances), in: &bom)
        facetTree.fill(layout.assets.map { asset in
            BOMTree.Entry(
                key: Data(asset.name.utf8),
                value: FacetKeys.value(for: asset.name, kind: asset.kind)
            )
        }, in: &bom)
        bom.setVariable("KEYFORMAT", blockID: bom.addBlock(KeyFormatBlock.data(attributes: attributes)))
        renditionTree.fill(zip(keys, renditions).map { key, rendition in
            BOMTree.Entry(key: key.encode(attributes: attributes), value: csiData(for: rendition))
        }, in: &bom)
        bom.setVariable(
            "EXTENDED_METADATA",
            blockID: bom.addBlock(ExtendedMetadata.data(deploymentTarget: deploymentTarget))
        )

        if !layout.assets.isEmpty {
            let bitmapTree = BOMTree(in: &bom)
            bom.setVariable("BITMAPKEYS", blockID: bitmapTree.headerID)
            bitmapTree.fill(BitmapKeys.entries(for: layout.assets.map { asset in
                (asset.name, BitmapKeys.descriptor(
                    keys: asset.renditions.map(RenditionKey.init(rendition:)), attributes: attributes
                ))
            }), blockSize: 1024, in: &bom)
        }

        return bom.finalize()
    }

    private func csiData(for rendition: Rendition) -> Data {
        switch rendition.body {
        case .bitmap(let body):
            let scaleFactor = UInt32(rendition.scale?.factor ?? 1) * 100
            return CSIWriter.bitmap(
                name: rendition.name,
                body: body,
                scaleFactor: scaleFactor,
                templateMode: rendition.templateMode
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
                case .jpeg: return UInt32(rendition.scale?.factor ?? 1) * 100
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
