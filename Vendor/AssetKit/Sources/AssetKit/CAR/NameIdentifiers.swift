import Foundation

/// The numbers that stand for the names of a catalog's assets: `FACETKEYS` maps each name to
/// one, and the asset's renditions have it in their keys.
///
/// CoreUI only needs both places to agree. The formula is actool's (Xcode 26.3 and 26.6),
/// worked out from the numbers it gave to 5043 names, which this gives too.
enum NameIdentifiers {
    /// Numbers for `names`, which has each name once. A name's number depends on the others
    /// only when two of them would get the same one.
    static func assign(to names: [String]) -> [String: UInt16] {
        precondition(names.count <= 1 << 16, "an asset catalog can't have more than 65536 assets")
        var taken: Set<UInt16> = []
        var identifiers: [String: UInt16] = [:]
        for name in names.sorted(by: isBefore) {
            let words = hashWords(of: name)
            var identifier = words.reduce(0) { $0 &* 33 &+ $1 }
            var fallback = words.reduce(0, ^)
            while !taken.insert(identifier).inserted {
                fallback &+= 1
                identifier = fallback
            }
            identifiers[name] = identifier
        }
        return identifiers
    }

    /// The order in which actool goes through the names.
    static func isBefore(_ first: String, _ second: String) -> Bool {
        first.decomposedStringWithCanonicalMapping.unicodeScalars
            .lexicographicallyPrecedes(second.decomposedStringWithCanonicalMapping.unicodeScalars)
    }

    /// The four 16-bit words of the name's 64-bit hash, lowest first.
    private static func hashWords(of name: String) -> [UInt16] {
        let hash = name.precomposedStringWithCanonicalMapping.utf16.reduce(UInt64(100_823)) {
            $0 &* 33 &+ UInt64($1)
        }
        return [0, 16, 32, 48].map { UInt16(truncatingIfNeeded: hash >> $0) }
    }
}
