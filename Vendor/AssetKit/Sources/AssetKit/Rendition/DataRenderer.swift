import Foundation

/// Data sets (NSDataAsset): one rendition per file, idiom from Contents.json.
enum DataRenderer {
    static func renditions(for set: LoadedDataSet) throws -> [Rendition] {
        try set.contents.data.map { entry in
            let url = set.directory.appendingPathComponent(entry.filename)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw XCAssetCompilerError.missingReferencedFile(asset: set.name, filename: entry.filename)
            }
            return Rendition(
                name: set.name,
                idiom: entry.idiom,
                scale: nil,
                appearance: 0,
                gamut: nil,
                body: .data(DataBody(
                    data: try Data(contentsOf: url),
                    typeIdentifier: entry.universalTypeIdentifier,
                    filename: entry.filename
                ))
            )
        }
    }
}
