import Foundation

/// A color or image that gets a name, and where it is.
struct AssetSymbolSource: Sendable {
    var type: AssetSymbolType
    var isSymbolSet = false
    /// The name it's loaded by, with its namespaces: "Icons/logo".
    var name: String
    /// Whether some devices the target runs on don't get the asset, so that its name is optional.
    var isThinnable = false
    var catalog: URL
    var folder: URL

    var leaf: String { String(name.split(separator: "/").last ?? "") }
    var namespaces: [Substring] { name.split(separator: "/").dropLast() }
    /// The Swift names of the namespaces.
    var namespaceSymbols: [String] { namespaces.compactMap { AssetSymbolName.namespace(String($0)) } }
}

/// The names of one namespace (or of the catalogs themselves), in the order actool writes them.
struct AssetSymbolTree {
    enum Member {
        case asset(AssetSymbolSource, symbol: String)
        case namespace(String, symbol: String, AssetSymbolTree)
        case problem(AssetSymbolProblem)
    }

    var members: [Member] = []

    init(_ assets: [AssetSymbolSource], namespace: String = "") {
        var leaves: [String: AssetSymbolSource] = [:]
        var children: [String: [AssetSymbolSource]] = [:]
        let depth = namespace.split(separator: "/").count
        for asset in assets {
            if asset.namespaces.count > depth {
                children[String(asset.namespaces[depth]), default: []].append(asset)
            } else if leaves[asset.leaf]?.isSymbolSet ?? true {
                // An image wins over a symbol set with its name.
                leaves[asset.leaf] = asset
            }
        }

        var seen: Set<String> = []
        func problem(_ symbol: String?, name: String, kind: AssetSymbolProblem.Kind) -> AssetSymbolProblem? {
            guard let symbol else { return AssetSymbolProblem(name: name, kind: kind, reason: .empty) }
            if symbol == "all" { return AssetSymbolProblem(name: name, kind: kind, reason: .disallowed(symbol)) }
            guard seen.insert(symbol).inserted else {
                return AssetSymbolProblem(name: name, kind: kind, reason: .taken(symbol))
            }
            return nil
        }
        for name in Set(leaves.keys).union(children.keys).sorted() {
            if let contents = children[name] {
                let path = namespace + name
                let symbol = AssetSymbolName.namespace(name)
                if let problem = problem(symbol, name: path, kind: .namespace) {
                    members.append(.problem(problem))
                } else if let symbol {
                    members.append(.namespace(path, symbol: symbol, AssetSymbolTree(contents, namespace: path + "/")))
                }
            }
            // A namespace hides an asset with its name.
            if children[name] == nil, let asset = leaves[name] {
                let symbol = AssetSymbolName.value(name)
                if let problem = problem(symbol, name: asset.name, kind: .asset(asset.type)) {
                    members.append(.problem(problem))
                } else if let symbol {
                    members.append(.asset(asset, symbol: symbol))
                }
            }
        }
    }
}

/// Why an asset or a namespace gets no name.
struct AssetSymbolProblem {
    enum Reason {
        case empty
        case taken(String)
        case disallowed(String)
    }

    enum Kind: Equatable {
        case asset(AssetSymbolType)
        case namespace
    }

    var name: String
    var kind: Kind
    var reason: Reason

    /// The warning, with the names in it quoted by `quote`.
    func message(quote: (String) -> String) -> String {
        let (subject, advice) = switch kind {
        case .asset(let type): ("The \(quote(name)) \(type.rawValue) asset name", "Try renaming the asset.")
        case .namespace: ("The \(quote(name)) namespace", "Try renaming the namespace.")
        }
        return switch reason {
        case .empty: "\(subject) resolves to an empty symbol. \(advice)"
        case .taken(let symbol): "\(subject) resolves to the symbol \(quote(symbol)) which already exists. \(advice)"
        case .disallowed(let symbol): "\(subject) resolves to a disallowed symbol \(quote(symbol)). \(advice)"
        }
    }
}

extension String {
    /// The string as a Swift literal.
    var quoted: String { quoted { "\\u{\(String($0.value, radix: 16, uppercase: true))}" } }

    /// The string as an Objective-C literal, without the `@`.
    var quotedForObjectiveC: String {
        quoted { scalar in
            String(scalar).utf8.map { "\\x" + ($0 < 16 ? "0" : "") + String($0, radix: 16, uppercase: true) }.joined()
        }
    }

    private func quoted(escape: (Unicode.Scalar) -> String) -> String {
        var result = "\""
        for scalar in unicodeScalars {
            switch scalar {
            case "\\", "\"", "'": result += "\\\(scalar)"
            default:
                switch scalar.properties.generalCategory {
                case .control, .format, .lineSeparator, .paragraphSeparator: result += escape(scalar)
                default: result.unicodeScalars.append(scalar)
                }
            }
        }
        return result + "\""
    }
}

extension AssetSymbolSource {
    /// The colors, images and symbols of a catalog that get a name.
    static func load(catalog url: URL, targetDevices: Set<TargetDevice>) throws -> [AssetSymbolSource] {
        let loader = CatalogLoader()
        let decoder = JSONDecoder()
        var sources: [AssetSymbolSource] = []

        func add(_ folder: URL, _ kind: AssetFolderKind, _ namespace: String) throws {
            let type: AssetSymbolType
            let idioms: [String]
            switch kind {
            case .colorSet:
                type = .color
                idioms = try loader.decode(Entries.self, at: folder, decoder: decoder).colors ?? []
            case .imageSet:
                type = .image
                idioms = try loader.decode(Entries.self, at: folder, decoder: decoder).images ?? []
            case .symbolSet:
                type = .image
                idioms = try loader.decode(Entries.self, at: folder, decoder: decoder).symbols ?? []
            case .unsupported where folder.pathExtension == "spriteatlas":
                // The images in a sprite atlas can be used on their own.
                let contents = try? loader.decode(FolderContents.self, at: folder, decoder: decoder)
                let name = contents?.properties?.providesNamespace == true
                    ? folder.deletingPathExtension().lastPathComponent + "/" : ""
                try loader.walk(folder, namespace: namespace + name, fileManager: .default, decoder: decoder, visit: add)
                return
            default:
                return
            }
            let devices = targetDevices.filter { idioms.contains("universal") || idioms.contains($0.rawValue) }
            guard !devices.isEmpty || idioms.contains("car") else { return }
            sources.append(AssetSymbolSource(
                type: type,
                isSymbolSet: kind == .symbolSet,
                name: namespace + folder.deletingPathExtension().lastPathComponent,
                isThinnable: devices != targetDevices,
                catalog: url,
                folder: folder
            ))
        }
        try loader.walk(url, namespace: "", fileManager: .default, decoder: decoder, visit: add)
        return sources
    }

    /// The idioms a set has a file or color for, including ones that AssetKit doesn't compile for.
    private struct Entries: Decodable {
        struct Entry: Decodable {
            struct Color: Decodable {}
            var idiom: String?
            var filename: String?
            var color: Color?
        }

        var colors: [String]?
        var images: [String]?
        var symbols: [String]?

        enum CodingKeys: CodingKey {
            case colors, images, symbols
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func idioms(_ key: CodingKeys) throws -> [String]? {
                try container.decodeIfPresent([Entry].self, forKey: key)?
                    .filter { $0.filename?.isEmpty == false || $0.color != nil }
                    .compactMap(\.idiom)
            }
            colors = try idioms(.colors)
            images = try idioms(.images)
            symbols = try idioms(.symbols)
        }
    }
}
