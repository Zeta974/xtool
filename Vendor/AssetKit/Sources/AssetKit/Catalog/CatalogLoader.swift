import Foundation

struct LoadedCatalog: Sendable {
    var url: URL
    var imageSets: [LoadedImageSet]
    var colorSets: [LoadedColorSet]
    var dataSets: [LoadedDataSet] = []
    var symbolSets: [LoadedSymbolSet] = []
    var appIcon: LoadedAppIcon?
    var alternateAppIcons: [LoadedAppIcon] = []
}

struct LoadedImageSet: Sendable {
    var name: String
    var directory: URL
    var contents: ImageSetContents
}

struct LoadedColorSet: Sendable {
    var name: String
    var directory: URL
    var contents: ColorSetContents
}

struct LoadedDataSet: Sendable {
    var name: String
    var directory: URL
    var contents: DataSetContents
}

struct LoadedAppIcon: Sendable {
    var name: String
    var directory: URL
    var contents: AppIconContents
}

struct CatalogLoader: Sendable {
    /// The devices to keep image and color entries for. Empty keeps them all.
    var targetDevices: Set<TargetDevice>
    /// The app icon sets to load.
    var appIcons: AppIconSelection

    init(targetDevices: Set<TargetDevice> = [], appIcons: AppIconSelection = AppIconSelection()) {
        self.targetDevices = targetDevices
        self.appIcons = appIcons
    }

    func load(catalog url: URL) async throws -> LoadedCatalog {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            throw XCAssetCompilerError.notADirectory(path: url.path)
        }

        let decoder = JSONDecoder()

        var imageSets: [LoadedImageSet] = []
        var colorSets: [LoadedColorSet] = []
        var appIcons: [LoadedAppIcon] = []
        var dataSets: [LoadedDataSet] = []
        var symbolSets: [LoadedSymbolSet] = []

        try walk(url, namespace: "", fileManager: fm, decoder: decoder) { entry, kind, namespace in
            let name = namespace + entry.deletingPathExtension().lastPathComponent
            switch kind {
            case .imageSet:
                var contents = try decode(ImageSetContents.self, at: entry, decoder: decoder)
                contents.images = contents.images.thinned(for: targetDevices)
                // Like an empty color set, a set without images gets no symbol.
                guard contents.images.contains(where: \.hasContent) else { return }
                imageSets.append(LoadedImageSet(name: name, directory: entry, contents: contents))
            case .colorSet:
                var contents = try decode(ColorSetContents.self, at: entry, decoder: decoder)
                // actool compiles nothing for an entry without a color, and
                // generates no symbol for a set that's left without entries.
                contents.colors.removeAll { $0.color == nil }
                contents.colors = contents.colors.thinned(for: targetDevices)
                guard !contents.colors.isEmpty else { return }
                colorSets.append(LoadedColorSet(name: name, directory: entry, contents: contents))
            case .dataSet:
                let contents = try decode(DataSetContents.self, at: entry, decoder: decoder)
                dataSets.append(LoadedDataSet(name: name, directory: entry, contents: contents))
            case .symbolSet:
                let contents = try decode(SymbolSetContents.self, at: entry, decoder: decoder)
                guard contents.symbols.contains(where: { $0.filename != nil }) else { return }
                symbolSets.append(LoadedSymbolSet(name: name, directory: entry, contents: contents))
            case .appIconSet:
                guard namespace.isEmpty else { throw XCAssetCompilerError.appIconSetInNamespace(name) }
                let contents = try decode(AppIconContents.self, at: entry, decoder: decoder)
                appIcons.append(LoadedAppIcon(name: name, directory: entry, contents: contents))
            case .unsupported, .otherPlatform, .group:
                break
            }
        }

        guard appIcons.count <= 1 || self.appIcons.primary != nil else {
            throw XCAssetCompilerError.multipleAppIconSets(appIcons.map(\.name))
        }
        let primary = appIcons.first { self.appIcons.primary == nil || $0.name == self.appIcons.primary }

        return LoadedCatalog(
            url: url,
            imageSets: imageSets,
            colorSets: colorSets,
            dataSets: dataSets,
            symbolSets: symbolSets,
            appIcon: primary,
            alternateAppIcons: appIcons.filter { $0.name != primary?.name && self.appIcons.isAlternate($0.name) }
                .sorted { $0.name < $1.name }
        )
    }

    func decode<T: Decodable>(_ type: T.Type, at directory: URL, decoder: JSONDecoder) throws -> T {
        let contentsURL = directory.appendingPathComponent("Contents.json")
        guard FileManager.default.fileExists(atPath: contentsURL.path) else {
            throw XCAssetCompilerError.missingContentsJSON(path: directory.path)
        }
        do {
            let data = try Data(contentsOf: contentsURL)
            return try decoder.decode(T.self, from: data)
        } catch let error as XCAssetCompilerError {
            throw error
        } catch {
            throw XCAssetCompilerError.malformedContentsJSON(
                path: contentsURL.path,
                underlying: String(describing: error)
            )
        }
    }

    func walk(
        _ root: URL,
        namespace: String,
        fileManager fm: FileManager,
        decoder: JSONDecoder,
        visit: (URL, AssetFolderKind, String) throws -> Void
    ) throws {
        let children = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])
        for child in children {
            let values = try child.resourceValues(forKeys: [.isDirectoryKey])
            guard values.isDirectory == true else { continue }
            let kind = AssetFolderKind(extension: child.pathExtension)
            if kind != .group {
                try visit(child, kind, namespace)
            } else {
                let hasContents = fm.fileExists(atPath: child.appendingPathComponent("Contents.json").path)
                let folder = hasContents ? try decode(FolderContents.self, at: child, decoder: decoder) : nil
                let providesNamespace = folder?.properties?.providesNamespace == true
                try walk(
                    child,
                    namespace: providesNamespace ? namespace + child.lastPathComponent + "/" : namespace,
                    fileManager: fm,
                    decoder: decoder,
                    visit: visit
                )
            }
        }
    }
}
