import Foundation

/// Reads the names in an Assets.car and the variants (scale, idiom, appearance, …) of each.
/// Only what a comparison needs; the images themselves are compared as bytes.
enum AssetCatalogNames {
    struct NotACatalog: Error {}

    private static let attributeNames: [UInt32: String] = [
        1: "element", 2: "part", 3: "size", 4: "direction", 6: "value", 7: "appearance",
        8: "dimension1", 9: "dimension2", 10: "state", 11: "layer", 12: "scale",
        13: "localization", 14: "presentation", 15: "idiom", 16: "subtype", 17: "identifier",
        20: "sizeClassH", 21: "sizeClassV", 22: "memoryClass", 23: "graphicsClass",
        24: "gamut", 25: "deploymentTarget", 26: "glyphWeight", 27: "glyphSize",
    ]

    /// Asset name -> its variants, e.g. `["AppIcon": ["idiom 1, scale 3", …]]`.
    static func read(_ data: Data) throws -> [String: Set<String>] {
        let file = try BOM(data)
        let format = ByteReader(try file.variable("KEYFORMAT"))
        let attributes = try (0..<Int(min(try format.le32(8), 64))).map { try format.le32(12 + 4 * $0) }

        var names: [UInt16: String] = [:]
        for (key, value) in try file.tree("FACETKEYS") {
            let value = ByteReader(value)
            for index in 0..<Int(try value.le16(4)) where try value.le16(6 + 4 * index) == 17 {
                names[try value.le16(8 + 4 * index)] = String(decoding: key, as: UTF8.self)
            }
        }
        var appearances: [UInt16: String] = [:]
        if file.has("APPEARANCEKEYS") {
            for (key, value) in try file.tree("APPEARANCEKEYS") {
                appearances[try ByteReader(value).le16(0)] = String(decoding: key, as: UTF8.self)
            }
        }

        var assets: [String: Set<String>] = [:]
        for (key, _) in try file.tree("RENDITIONS") {
            let reader = ByteReader(key)
            var identifier: UInt16 = 0
            var parts: [String] = []
            for (index, attribute) in attributes.enumerated() where 2 * index + 2 <= key.count {
                let value = try reader.le16(2 * index)
                guard value != 0 else { continue }
                switch attribute {
                case 17: identifier = value
                case 7: parts.append("appearance \(appearances[value] ?? "\(value)")")
                default: parts.append("\(attributeNames[attribute] ?? "\(attribute)") \(value)")
                }
            }
            assets[names[identifier] ?? "#\(identifier)", default: []].insert(parts.sorted().joined(separator: ", "))
        }
        return assets
    }

    /// Apple's "bill of materials" container: numbered blocks, some of them named.
    private struct BOM {
        private let file: ByteReader
        private var blocks: [(address: Int, size: Int)] = []
        private var variables: [String: Int] = [:]

        init(_ data: Data) throws {
            file = ByteReader(data)
            guard file.bytes.starts(with: Array("BOMStore".utf8)) else { throw NotACatalog() }
            let index = Int(try file.be32(16))
            let vars = Int(try file.be32(24))
            let count = Int(try file.be32(index))
            guard count <= file.count / 8 else { throw NotACatalog() }
            for block in 0..<count {
                blocks.append((Int(try file.be32(index + 4 + 8 * block)), Int(try file.be32(index + 8 + 8 * block))))
            }
            var position = vars + 4
            for _ in 0..<(try file.be32(vars)) {
                let length = Int(try file.integer(UInt8.self, at: position + 4))
                let name = String(decoding: try file.slice(position + 5, length), as: UTF8.self)
                variables[name] = Int(try file.be32(position))
                position += 5 + length
            }
        }

        func has(_ name: String) -> Bool { variables[name] != nil }

        private func block(_ index: Int) throws -> [UInt8] {
            guard blocks.indices.contains(index) else { throw NotACatalog() }
            return try file.slice(blocks[index].address, blocks[index].size)
        }

        func variable(_ name: String) throws -> [UInt8] {
            guard let index = variables[name] else { throw NotACatalog() }
            return try block(index)
        }

        func tree(_ name: String) throws -> [(key: [UInt8], value: [UInt8])] {
            var result: [(key: [UInt8], value: [UInt8])] = []
            var next: Int? = Int(try ByteReader(variable(name)).be32(8))
            var visited: Set<Int> = [] // damaged files can loop
            while let index = next, visited.insert(index).inserted {
                let node = ByteReader(try block(index))
                if try node.be16(0) == 0 {
                    // an inner node: the leaves are linked, so go to the first one
                    next = Int(try node.be32(12))
                    continue
                }
                for entry in 0..<Int(try node.be16(2)) {
                    result.append((
                        try block(Int(try node.be32(16 + 8 * entry))),
                        try block(Int(try node.be32(12 + 8 * entry)))
                    ))
                }
                let forward = Int(try node.be32(4))
                next = forward == 0 ? nil : forward
            }
            return result
        }
    }
}
