import Foundation

/// The names a fetch can search the entities by in a SQLite store: their stored properties, and
/// the columns Core Data adds for its bookkeeping and for relationships.
///
/// The optimized model lists each entity's names twice, in the order of the two dictionaries that
/// `NSSQLEntity` keeps them in. This adds the names in the same order as
/// `-[NSSQLEntity _generateProperties]` and `_generateInverseRelationshipsAndMore`.
struct SQLKeys {
    struct Entity {
        var parent: Int?
        var children: [Int]
        /// Its own and inherited properties, in the order of its lookup table.
        var properties: [(owner: Int, property: CoreDataModel.Property)]
    }

    private let entities: [Entity]
    private let indexes: [String: Int]
    /// The entities with each parent before its children.
    private var hierarchy: [Int] = []
    /// The table column names in use, by root entity.
    private var columns: [Int: Set<String>] = [:]
    private var foreignKeys: [[String: [String]]]
    private var strings: [MutableDictionaryKeys]
    private var searches: [LeopardDictionaryKeys]

    /// The names in the order they are added to the optimized model's strings.
    func stringOrder(ofEntity index: Int) -> [String] { strings[index].ordered }

    /// The names in the order of the optimized model's search table.
    func searchOrder(ofEntity index: Int) -> [String] { searches[index].ordered }

    init(names: [String], entities: [Entity]) {
        self.entities = entities
        indexes = Dictionary(names.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        foreignKeys = Array(repeating: [:], count: entities.count)
        strings = Array(repeating: MutableDictionaryKeys(), count: entities.count)
        searches = Array(repeating: LeopardDictionaryKeys(), count: entities.count)
        hierarchy = entities.indices.filter { entities[$0].parent == nil }.flatMap { Self.tree(under: $0, in: entities) }
        for index in hierarchy { addProperties(to: index) }
        for index in hierarchy { addInverses(from: index) }
    }

    private static func tree(under index: Int, in entities: [Entity]) -> [Int] {
        [index] + entities[index].children.flatMap { tree(under: $0, in: entities) }
    }

    private mutating func insert(_ keys: [String], into index: Int) {
        for key in keys {
            strings[index].insert(key)
            searches[index].insert(key)
        }
    }

    private mutating func addProperties(to index: Int) {
        let entity = entities[index]
        if let parent = entity.parent {
            strings[index] = strings[parent]
            searches[index] = LeopardDictionaryKeys(searches[parent].ordered)
            foreignKeys[index] = foreignKeys[parent]
        } else {
            insert(["_ent", "_pk", "_opt"], into: index)
        }

        let attributes = entity.properties.map(\.property).filter { $0.kind == .attribute }
        let relationships = entity.properties.map(\.property).filter { $0.kind == .relationship }
        for attribute in attributes where !attribute.isTransient {
            if foreignKeys[index][attribute.name] == nil { reserveColumn(for: attribute.name, in: index) }
            foreignKeys[index][attribute.name] = []
            strings[index].insert(attribute.name)
        }
        for relationship in relationships where !relationship.isTransient {
            let name = relationship.name
            if foreignKeys[index][name] == nil {
                foreignKeys[index][name] = relationship.isToMany
                    ? [] : makeForeignKeys(for: name, to: relationship.destinationEntity.flatMap { indexes[$0] }, in: index)
            }
            for key in foreignKeys[index][name]! + [name] { strings[index].insert(key) }
        }

        // The other dictionary takes them in the order of the entity's own dictionaries by name.
        for group in [attributes, relationships] {
            let stored = Set(group.filter { !$0.isTransient }.map(\.name))
            for name in LeopardDictionaryKeys(group.map(\.name)).ordered where stored.contains(name) {
                for key in foreignKeys[index][name]! + [name] { searches[index].insert(key) }
            }
        }
    }

    /// The columns of a to-one relationship: the destination's row, and which entity it is, if it
    /// can be one of several.
    private mutating func makeForeignKeys(for name: String, to destination: Int?, in index: Int) -> [String] {
        var keys = ["_\(reserveColumn(for: name, in: index))"]
        if let destination, !entities[destination].children.isEmpty {
            keys.append("_\(reserveColumn(for: "\(number(of: destination))_\(name)", in: index))")
        }
        return keys
    }

    /// Entities with the same root share a table, so a column's name gets a number if it's taken.
    @discardableResult
    private mutating func reserveColumn(for name: String, in index: Int) -> String {
        var root = index
        while let parent = entities[root].parent { root = parent }
        let base = "Z\(name.uppercased())"
        var column = base
        var number = 0
        while columns[root, default: []].contains(column) {
            number += 1
            column = "\(base)\(number)"
        }
        columns[root, default: []].insert(column)
        return column
    }

    /// Adds the order columns of ordered relationships, and an inverse to each to-many
    /// relationship without one.
    private mutating func addInverses(from index: Int) {
        let relationships = Dictionary(
            entities[index].properties.filter { $0.property.kind == .relationship && !$0.property.isTransient }
                .map { ($0.property.name, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for name in TigerDictionaryOrder.order(searches[index].ordered) {
            guard let (owner, relationship) = relationships[name], owner == index else { continue }
            guard let destination = relationship.destinationEntity.flatMap({ indexes[$0] }) else { continue }
            let inverse = relationship.attributes["inverseName"].flatMap { inverse in
                entities[destination].properties.first { $0.property.name == inverse }?.property
            }
            if !relationship.isToMany {
                guard let inverse, inverse.isOrdered, !inverse.isTransient else { continue }
                for entity in Self.tree(under: index, in: entities) {
                    insert(["_Z_FOK_\(name.uppercased())"], into: entity)
                }
            } else if inverse == nil {
                let inverseName = "\(number(of: index))\(name)"
                let keys = makeForeignKeys(for: inverseName, to: index, in: destination) + [inverseName]
                    + (relationship.isOrdered ? ["_Z_FOK_\(inverseName.uppercased())"] : [])
                for entity in Self.tree(under: destination, in: entities) { insert(keys, into: entity) }
            }
        }
    }

    /// The number Core Data gives an entity in a store.
    private func number(of index: Int) -> Int { hierarchy.firstIndex(of: index)! + 1 }
}
