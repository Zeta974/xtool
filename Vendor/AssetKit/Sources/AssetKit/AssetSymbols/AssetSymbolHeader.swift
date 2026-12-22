import Foundation

extension AssetSymbolGenerator {
    /// `GeneratedAssetSymbols.h`.
    public func objectiveCHeader() -> String {
        var parts = ["""
        #import <Foundation/Foundation.h>

        #if __has_attribute(swift_private)
        #define AC_SWIFT_PRIVATE __attribute__((swift_private))
        #else
        #define AC_SWIFT_PRIVATE
        #endif
        """]
        // actool leaves it out if there are only images.
        if !colors.isEmpty {
            parts.append("""
            /// The resource bundle ID.
            static NSString * const ACBundleID AC_SWIFT_PRIVATE = @\(bundleIdentifier.quotedForObjectiveC);
            """)
        }
        for assets in [Self.indexOrder(colors), Self.indexOrder(images)] {
            var symbols: Set<String> = []
            for asset in assets {
                let reason: AssetSymbolProblem.Reason
                if let symbol = asset.objectiveCSymbol(asset.name) {
                    if symbol.hasSuffix("NameAll") {
                        reason = .disallowed(symbol)
                    } else if symbols.insert(symbol).inserted {
                        let name = asset.name.quotedForObjectiveC
                        parts.append("""
                        /// The \(name) asset catalog \(asset.type.rawValue) resource.
                        static NSString * const \(symbol) AC_SWIFT_PRIVATE = @\(name);
                        """)
                        continue
                    } else {
                        reason = .taken(symbol)
                    }
                } else {
                    reason = .empty
                }
                guard generatesWarnings else { continue }
                let problem = AssetSymbolProblem(name: asset.name, kind: .asset(asset.type), reason: reason)
                parts.append("#warning " + problem.message(quote: \.quotedForObjectiveC))
            }
        }
        parts.append("#undef AC_SWIFT_PRIVATE\n")
        return parts.joined(separator: "\n\n")
    }

    /// `GeneratedAssetSymbols-Index.plist`, which Xcode's editor uses to find assets by name.
    public func symbolIndex() throws -> Data {
        func entries(_ assets: [AssetSymbolSource]) -> [[String: String]] {
            Self.indexOrder(assets).compactMap { asset in
                guard let swiftSymbol = AssetSymbolName.value(asset.leaf) else { return nil }
                let catalog = asset.catalog.standardizedFileURL.path
                var entry = [
                    "catalogPath": catalog,
                    "relativePath": "." + asset.folder.standardizedFileURL.path.dropFirst(catalog.count),
                    "swiftSymbol": swiftSymbol,
                ]
                entry["objcSymbol"] = asset.objectiveCSymbol(asset.leaf)
                return entry
            }
        }
        let index = [
            "colors": entries(colors),
            "images": entries(images.filter { !$0.isSymbolSet }),
            "symbols": entries(images.filter(\.isSymbolSet)),
        ]
        return try PropertyListSerialization.data(fromPropertyList: index, format: .xml, options: 0)
    }

    /// Symbol sets last, and by name, with accents as separate characters. actool leaves the order of assets with
    /// the same name in different folders to chance.
    private static func indexOrder(_ assets: [AssetSymbolSource]) -> [AssetSymbolSource] {
        assets
            .map { (asset: $0, key: Array($0.leaf.decomposedStringWithCanonicalMapping.utf16)) }
            .sorted { lhs, rhs in
                if lhs.asset.isSymbolSet != rhs.asset.isSymbolSet { return rhs.asset.isSymbolSet }
                if lhs.key != rhs.key { return lhs.key.lexicographicallyPrecedes(rhs.key) }
                return lhs.asset.name < rhs.asset.name
            }
            .map(\.asset)
    }
}

extension AssetSymbolSource {
    fileprivate func objectiveCSymbol(_ name: String) -> String? {
        AssetSymbolName.objectiveC(name).map { (type == .color ? "ACColorName" : "ACImageName") + $0 }
    }
}
