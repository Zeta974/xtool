import Foundation

/// Writes `<version>.omo`, the optimized copy of a model that momc adds to a `.momd` with
/// several versions, so that Core Data can open the current one without unarchiving the `.mom`.
///
/// The file is a header (a magic string and big-endian 32-bit integers), then these blocks, each
/// followed by `DEADBEEF` twice: UTF-16 strings, ASCII strings, data (hashes and archives),
/// lookup tables for names (`KnownKeysTable`), properties, entities, fetch requests, and the
/// model itself. Records refer to each other and to the strings by index.
struct OptimizedModelWriter {
    private let model: CoreDataModel
    private let compiler: CoreDataModelCompiler
    private let builder: CoreDataModelCompiler.Builder
    private let entities: [Entity]
    private var utf16 = Table<String>(first: "")
    private var ascii = Table<String>(first: "")
    private var data = Table<Data>(first: Data())
    private var tables: [[String]] = []
    private var properties: [PropertyRecord] = []
    private var fetchRequests: [FetchRequestRecord] = []

    /// Returns nil for models that momc writes no `.omo` for.
    static func data(for model: CoreDataModel, compiler: CoreDataModelCompiler) throws -> Data? {
        let isComposite = { (property: CoreDataModel.Property) in property.attributeType == "Composite" }
        guard !model.entities.contains(where: { $0.properties.contains(where: isComposite) }) else { return nil }
        var writer = OptimizedModelWriter(model: model, compiler: compiler)
        return try writer.write()
    }

    private init(model: CoreDataModel, compiler: CoreDataModelCompiler) {
        self.model = model
        self.compiler = compiler
        builder = CoreDataModelCompiler.Builder(model: model, compiler: compiler)
        entities = Self.entities(of: model)
    }

    // MARK: - The model

    /// Values that appear once in the file and are referred to by index.
    private struct Table<Value: Hashable> {
        private(set) var values: [Value]
        private var indexes: [Value: Int]

        init(first: Value) {
            values = [first]
            indexes = [first: 0]
        }

        mutating func index(_ value: Value?) -> Int {
            guard let value else { return 0 }
            if let index = indexes[value] { return index }
            values.append(value)
            indexes[value] = values.count - 1
            return values.count - 1
        }
    }

    /// A property as an entity lists it: its own or an inherited one.
    private struct Property {
        var owner: Int
        var property: CoreDataModel.Property
        var name: String { property.name }

        enum Group: Int, CaseIterable, Comparable {
            case attribute, transientAttribute
            case toOne, toMany, orderedToMany
            case transientToOne, transientToMany, transientOrderedToMany
            case fetchedProperty

            static func < (first: Group, second: Group) -> Bool { first.rawValue < second.rawValue }
        }

        var group: Group {
            switch property.kind {
            case .attribute: property.isTransient ? .transientAttribute : .attribute
            case .fetchedProperty: .fetchedProperty
            case .relationship where property.isTransient:
                !property.isToMany ? .transientToOne : property.isOrdered ? .transientOrderedToMany : .transientToMany
            case .relationship: !property.isToMany ? .toOne : property.isOrdered ? .orderedToMany : .toMany
            }
        }
    }

    private struct Entity {
        var entity: CoreDataModel.Entity
        var parent: Int?
        var root: Int
        var children: [Int]
        /// Its own and inherited properties, by group; inherited ones come first in each group.
        var properties: [Property]
        var name: String { entity.name }
    }

    private static func isOrdered(_ first: String, before second: String) -> Bool {
        first.utf8.lexicographicallyPrecedes(second.utf8)
    }

    /// The entities by name, which is how the file numbers them.
    private static func entities(of model: CoreDataModel) -> [Entity] {
        let sorted = model.entities.sorted { isOrdered($0.name, before: $1.name) }
        let indexes = Dictionary(sorted.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { first, _ in first })
        return sorted.enumerated().map { index, entity in
            var lineage = [index]
            while let parent = sorted[lineage.last!].parentEntity.flatMap({ indexes[$0] }), !lineage.contains(parent) {
                lineage.append(parent)
            }
            let properties = lineage.flatMap { owner in
                sorted[owner].properties.map { Property(owner: owner, property: $0) }
            }
            return Entity(
                entity: entity,
                parent: lineage.dropFirst().first,
                root: lineage.last!,
                children: sorted.indices.filter { sorted[$0].parentEntity == entity.name },
                properties: properties.sorted {
                    if $0.group != $1.group { return $0.group < $1.group }
                    if $0.owner != $1.owner { return lineage.firstIndex(of: $0.owner)! > lineage.firstIndex(of: $1.owner)! }
                    return isOrdered($0.name, before: $1.name)
                }
            )
        }
    }

    private func index(ofEntity name: String?) throws -> Int {
        guard let index = entities.firstIndex(where: { $0.name == name }) else {
            throw CoreDataModelCompiler.ModelError(description: "unknown entity '\(name ?? "")'")
        }
        return index
    }

    private func descendants(of index: Int) -> [Int] {
        [index] + entities[index].children.flatMap(descendants)
    }

    // MARK: - Collecting

    private struct FetchRequestRecord {
        var entity: Int
        var predicate: Int
        var options: FetchRequestOptions
        var flags: Int64
    }

    private struct PropertyRecord {
        enum Kind: Int { case attribute = 2, fetchedProperty, relationship, expression, derived }

        var kind: Kind
        var flags = 0
        var modifier = 0
        var hash = 0
        var entity = -1
        var name = 0
        var validation: (predicates: [Int], warnings: [Int])?
        var renamingIdentifier: Int?
        /// The missing one of the two is zero.
        var limits: (minimum: Limit, maximum: Limit)?
        var userInfo = 0
        /// Its position among its entity's properties.
        var position = -1
        var details: [Detail] = []
    }

    /// A minimum or maximum.
    private enum Limit {
        case integer(Int64)
        case double(Double)
    }

    /// The rest of a property's record.
    private enum Detail {
        case int(Int)
        /// These are aligned to 8 bytes.
        case long(Int64)
        case double(Double)
    }

    private struct FetchIndexRecord {
        var name: Int
        var predicate: Int
        var elements: [(name: Int, type: Int, ascending: Bool, expression: Int?)]
    }

    private struct EntityRecord {
        var modifier: Int
        var hash: Int
        var className: Int
        var name: Int
        var renamingIdentifier: Int
        var userInfo: Int
        var indexes: [FetchIndexRecord]
        var constraints: [[Int]]
        var propertyTable: Int
        var childTable: Int?
        var attributeTable: Int
        var relationshipTable: Int
        var searchKeys: [Int]
    }

    private mutating func archive(_ value: ArchiveValue) throws -> Int {
        var archiver = KeyedArchiver(
            classes: CoreDataModelCompiler.classes, sharedClassNames: CoreDataModelCompiler.sharedClassNames
        )
        return data.index(try archiver.archive(value))
    }

    private mutating func table(_ names: [String]) -> Int {
        tables.append(names)
        return tables.count - 1
    }

    private mutating func write() throws -> Data {
        let identifier = model.attributes["userDefinedModelVersionIdentifier"] ?? ""
        _ = try archive(.string(identifier))

        let requests = Dictionary(
            model.fetchRequests.map { ($0.attributes["name"] ?? "", $0) }, uniquingKeysWith: { first, _ in first }
        )
        let requestNames = MutableDictionaryKeys.order(model.orderedFetchRequests.map { $0.attributes["name"] ?? "" })
        for name in requestNames { _ = ascii.index(name) }
        _ = table(entities.map(\.name))
        if !requestNames.isEmpty { _ = table(requestNames) }
        // Core Data adds a configuration with every entity.
        let everything = "PF_DEFAULT_CONFIGURATION_NAME"
        let configurations = MutableDictionaryKeys.order(
            MutableDictionaryKeys.order(model.configurations.map(\.name).sorted()) + [everything]
        ).map { name in
            (name: ascii.index(name), members: model.configurations.first { $0.name == name }?.memberEntities)
        }

        // Where each entity's properties start: relationships refer to inverses that come later.
        var starts: [Int] = []
        var propertyCount = 0
        for entity in entities {
            starts.append(propertyCount)
            propertyCount += entity.entity.properties.count + expressionCount(entity)
        }
        let searchKeys = SQLKeys(names: entities.map(\.name), entities: entities.map { entity in
            SQLKeys.Entity(
                parent: entity.parent, children: entity.children,
                properties: entity.properties.map { ($0.owner, $0.property) }
            )
        })
        var records: [EntityRecord] = []
        for index in entities.indices {
            records.append(try collect(index, starts: starts, searchKeys: searchKeys))
        }
        // The predicates of fetch requests come last in the data.
        fetchRequests = try requestNames.map { try fetchRequest(requests[$0]!, flags: 326) } + fetchedPropertyRequests()
        return try file(
            records: records, starts: starts, requestCount: requestNames.count,
            configurations: configurations.map { ($0.name, try $0.members?.map(index(ofEntity:)) ?? Array(entities.indices)) }
        )
    }

    private mutating func fetchedPropertyRequests() throws -> [FetchRequestRecord] {
        var records: [FetchRequestRecord] = []
        for (index, entity) in entities.enumerated() {
            for property in entity.properties where property.property.kind == .fetchedProperty && property.owner == index {
                guard let request = property.property.fetchRequest else {
                    throw CoreDataModelCompiler.ModelError(
                        description: "fetched property '\(property.name)' has no fetch request"
                    )
                }
                records.append(try fetchRequest(request, flags: 70))
            }
        }
        return records
    }

    /// Puts the collected blocks together. `requestCount` leaves out the requests of fetched properties.
    private mutating func file(
        records: [EntityRecord], starts: [Int], requestCount: Int, configurations: [(name: Int, members: [Int])]
    ) throws -> Data {
        var file = OptimizedModelData()
        file.raw(Data("momv2$srsraori55717101jhus-[6910aathnnhi86786714[-;uadmiraenv143".utf8))
        let header = file.count
        for _ in 0..<23 { file.int(0) }
        file.endBlock()
        file.endBlock()

        let utf16Start = file.count
        file.utf16Table(utf16.values)
        file.endBlock()
        let asciiStart = file.count
        file.asciiTable(ascii.values)
        file.endBlock()
        let dataStart = file.count
        file.dataTable(data.values)
        file.endBlock()
        let tablesStart = file.count
        file.int(tables.count)
        for names in tables { file.lookupTable(names, indexes: names.map { ascii.index($0) }) }
        file.endBlock()

        let propertiesStart = file.count
        let kinds: [PropertyRecord.Kind] = [.attribute, .derived, .relationship, .expression, .fetchedProperty]
        let counts = kinds.map { kind in properties.filter { $0.kind == kind }.count }
        for count in counts { file.int(count) }
        for property in properties { write(property, to: &file) }
        file.endBlock()

        let entitiesStart = file.count
        file.int(entities.count)
        for index in entities.indices { write(records[index], index, starts: starts, to: &file) }
        file.endBlock()

        let requestsStart = file.count
        file.int(fetchRequests.count)
        for request in fetchRequests { write(request, to: &file) }
        file.endBlock()

        let modelStart = file.count
        let isConstrained = entities.contains { !$0.entity.uniquenessConstraints.isEmpty }
        file.int(isConstrained ? 15 : 7)
        file.int(entities.count)
        file.int(requestCount)
        for index in 0..<requestCount { file.long(Int64(index)) }
        file.int(configurations.count)
        for configuration in configurations {
            file.int(configuration.name)
            file.array(configuration.members)
        }
        for value: Int64 in [0, 0, 1, 1] { file.long(value) }
        for _ in entities { file.long(0) }
        for record in records { file.array(record.searchKeys) }
        file.long(0)

        let indexes = records.flatMap(\.indexes)
        let values = [
            modelStart, entitiesStart, entities.count, propertiesStart, properties.count,
        ] + counts + [
            tablesStart, tables.count, dataStart, data.values.count, utf16Start, utf16.values.count,
            asciiStart, ascii.values.count, requestsStart, fetchRequests.count, requestCount,
            indexes.count, indexes.reduce(0) { $0 + $1.elements.count },
        ]
        file.replaceInts(values, at: header)
        return file.data
    }

    // MARK: Entities

    /// How many expressions an entity's indexes have. Their records come before its properties.
    private func expressionCount(_ entity: Entity) -> Int {
        entity.entity.allFetchIndexes.reduce(0) { count, index in
            count + index.children.filter { $0.attributes["expression"] != nil }.count
        }
    }

    /// The number of a property's record.
    private func recordIndex(of name: String, in owner: Int, starts: [Int]) -> Int? {
        entities[owner].properties.filter { $0.owner == owner }.firstIndex { $0.name == name }
            .map { starts[owner] + expressionCount(entities[owner]) + $0 }
    }

    private mutating func collect(_ index: Int, starts: [Int], searchKeys: SQLKeys) throws -> EntityRecord {
        let entity = entities[index]
        let modifier = utf16.index(entity.entity.attributes["versionHashModifier"])
        let hash = data.index(try CoreDataVersionHash.hash(of: entity.entity, in: model))
        let name = ascii.index(entity.name)
        let className = compiler.className(of: entity.entity)
        // Core Data's default class isn't stored, but its name is still in the strings.
        let classIndex = ascii.index(className ?? "NSManagedObject")
        let renamingIdentifier = utf16.index(entity.entity.attributes["elementID"] ?? entity.name)

        var indexes: [FetchIndexRecord] = []
        var expressionNumber = 0
        for element in entity.entity.allFetchIndexes {
            indexes.append(try fetchIndex(element, expressionNumber: &expressionNumber))
        }
        let userInfo = try userInfo(entity.entity.userInfo)
        for (position, property) in entity.properties.enumerated() where property.owner == index {
            properties.append(try record(property, position: position, starts: starts))
        }
        let constraints = entity.entity.uniquenessConstraints.map { names in names.map { ascii.index($0) } }
        for key in searchKeys.stringOrder(ofEntity: index) { _ = ascii.index(key) }

        let attributes = entity.properties.filter { $0.property.kind == .attribute }.map(\.name)
        let relationships = entity.properties.filter { $0.property.kind == .relationship }.map(\.name)
        return EntityRecord(
            modifier: modifier, hash: hash, className: className == nil ? 0 : classIndex, name: name,
            renamingIdentifier: renamingIdentifier, userInfo: userInfo, indexes: indexes, constraints: constraints,
            propertyTable: table(entity.properties.map(\.name)),
            childTable: entity.children.isEmpty ? nil : table(entity.children.map { entities[$0].name }),
            attributeTable: table(attributes),
            relationshipTable: table(relationships),
            searchKeys: searchKeys.searchOrder(ofEntity: index).map { ascii.index($0) }
        )
    }

    private mutating func userInfo(_ entries: [CoreDataModel.UserInfoEntry]) throws -> Int {
        guard let info = builder.userInfo(entries) else { return 0 }
        return try archive(.object(info))
    }

    private mutating func fetchIndex(
        _ index: CoreDataModel.Element, expressionNumber: inout Int
    ) throws -> FetchIndexRecord {
        var record = FetchIndexRecord(name: ascii.index(index.attributes["name"]), predicate: 0, elements: [])
        if let predicate = index.attributes["partialIndexPredicate"] {
            record.predicate = try archive(.object(builder.predicate(predicate)))
        }
        for element in index.children where element.name == "fetchIndexElement" {
            var name = element.attributes["property"]
            var expressionIndex: Int?
            if let expression = element.attributes["expression"] {
                expressionNumber += 1
                name = "expression\(expressionNumber)"
                let typeName = element.attributes["expressionType"] ?? ""
                let type = CoreDataModelCompiler.Builder.attributeTypes[typeName]?.code ?? 0
                expressionIndex = properties.count
                properties.append(PropertyRecord(
                    kind: .expression, flags: 1 | 4, name: ascii.index(name),
                    details: [.int(Int(type)), .int(try archive(builder.derivation(expression)))]
                ))
            }
            record.elements.append((
                name: ascii.index(name), type: element.attributes["type"] == "RTree" ? 1 : 0,
                ascending: element.attributes["order"] != "descending", expression: expressionIndex
            ))
        }
        return record
    }

    private mutating func fetchRequest(_ element: CoreDataModel.Element, flags: Int64) throws -> FetchRequestRecord {
        let entity = try index(ofEntity: element.attributes["entity"])
        let predicate = try element.attributes["predicateString"].map { try archive(.object(builder.predicate($0))) } ?? 0
        let options = FetchRequestOptions(element)
        var flags = flags
        switch options.resultType {
        case 1: flags += 4
        case 2: flags += 16
        case 4: flags += 28
        default: break
        }
        if options.flags & 1 != 0 { flags += 1 }
        return FetchRequestRecord(entity: entity, predicate: predicate, options: options, flags: flags)
    }

    // MARK: Properties

    private mutating func record(_ item: Property, position: Int, starts: [Int]) throws -> PropertyRecord {
        let property = item.property
        var record = PropertyRecord(kind: .attribute, entity: item.owner, position: position)
        record.modifier = utf16.index(property.versionHashModifier)
        record.hash = data.index(try CoreDataVersionHash.hash(of: property, in: entities[item.owner].name))
        record.name = ascii.index(property.name)
        record.userInfo = try userInfo(property.userInfo)
        if property.isTransient { record.flags |= 2 }
        if property.isOptional { record.flags |= 4 }
        if property.isSpotlightIndexed { record.flags |= 32 }
        if property.isStoredInTruth { record.flags |= 64 }
        if property.allowsCloudEncryption { record.flags |= 32768 }
        if property.renamingIdentifier != property.name {
            record.renamingIdentifier = utf16.index(property.renamingIdentifier)
        }

        switch property.kind {
        case .attribute:
            try fill(&record, attribute: property)
        case .relationship:
            record.kind = .relationship
            if property.isOrdered { record.flags |= 256 }
            let destination = try index(ofEntity: property.destinationEntity)
            record.details.append(.int(destination))
            let inverse = property.attributes["inverseName"].flatMap { name -> Int? in
                let owner = entities[destination].properties.first { $0.name == name }?.owner ?? destination
                return recordIndex(of: name, in: owner, starts: starts)
            }
            record.details += inverse.map { [.int(1), .int($0)] } ?? [.int(0)]
            record.details += [
                .int(Int(property.attributes["maxCount"] ?? (property.isToMany ? "0" : "1")) ?? 0),
                .int(Int(property.attributes["minCount"] ?? "0") ?? 0),
                .int(Int(CoreDataModelCompiler.Builder.deleteRules[property.attributes["deletionRule"] ?? "Nullify"] ?? 1)),
            ]
        case .fetchedProperty:
            record.kind = .fetchedProperty
            let earlier = properties.filter { $0.kind == .fetchedProperty }.count
            record.details.append(.int(model.fetchRequests.count + earlier))
        }
        return record
    }

    private mutating func fill(_ record: inout PropertyRecord, attribute property: CoreDataModel.Property) throws {
        let typeName = property.attributeType ?? "Undefined"
        guard let type = CoreDataModelCompiler.Builder.attributeTypes[typeName] else {
            throw CoreDataVersionHash.UnknownTypeError(type: typeName)
        }
        let isExternal = property.isExternal
        if isExternal { record.flags |= 2048 }
        if property.isPreservedAfterDeletion { record.flags |= 4096 }

        record.details = [
            .int(utf16.index(property.attributes["valueTransformerName"])),
            .int(Int(type.code)),
            .int(ascii.index(property.valueClassName)),
        ]
        record.details += try defaultValue(of: property, typeName: typeName)
        var options = Int(property.storageFlags)
        if property.allowsCloudEncryption { options |= 64 }

        if let expression = property.derivationExpression {
            record.kind = .derived
            record.details += [.int(options), .int(try archive(builder.derivation(expression))), .int(0)]
            return
        }
        let limits = try limits(of: property, typeName: typeName)
        if limits.maximum != nil {
            options |= 1
            record.flags |= 512
        }
        if limits.minimum != nil {
            options |= 2
            record.flags |= 1024
        }
        record.details.append(.int(options))
        if limits.minimum != nil || limits.maximum != nil {
            record.limits = (limits.minimum ?? .integer(0), limits.maximum ?? .integer(0))
        }
        if typeName == "String", property.attributes["regularExpressionString"] != nil {
            // Only regular expressions are kept as predicates: the limits are in the record.
            var pattern = property
            pattern.attributes["minValueString"] = nil
            pattern.attributes["maxValueString"] = nil
            let validation = try builder.validation(of: pattern, typeName: typeName)
            record.validation = (
                predicates: try validation.predicates.map { try archive($0) },
                warnings: try validation.warnings.map { try archive($0) }
            )
        }
    }

    private func limits(
        of property: CoreDataModel.Property, typeName: String
    ) throws -> (minimum: Limit?, maximum: Limit?) {
        let texts = (property.attributes["minValueString"], property.attributes["maxValueString"])
        switch typeName {
        case "Integer 16", "Integer 32", "Integer 64", "String":
            return (texts.0.flatMap { Int64($0) }.map(Limit.integer), texts.1.flatMap { Int64($0) }.map(Limit.integer))
        case "Decimal":
            return (try decimalLimit(texts.0), try decimalLimit(texts.1))
        case "Double", "Float":
            return (texts.0.flatMap { Double($0) }.map(Limit.double), texts.1.flatMap { Double($0) }.map(Limit.double))
        case "Date":
            return (
                try property.date("minDateTimeInterval").map(Limit.double),
                try property.date("maxDateTimeInterval").map(Limit.double)
            )
        default:
            return (nil, nil)
        }
    }

    private func decimalLimit(_ text: String?) throws -> Limit? {
        guard let text else { return nil }
        guard let value = Double(CoreDataModelCompiler.Builder.wholeLimit(text)) else {
            throw CoreDataModelCompiler.ModelError(description: "'\(text)' isn't a valid Decimal value")
        }
        return .double(value)
    }

    private mutating func defaultValue(of property: CoreDataModel.Property, typeName: String) throws -> [Detail] {
        if typeName == "Date" {
            return try property.date("defaultDateTimeInterval").map { [.int(1), .double($0)] } ?? [.int(0)]
        }
        guard let text = property.attributes["defaultValueString"] else { return [.int(0)] }
        let value: Detail? = switch typeName {
        case "Integer 16", "Integer 32": Int(text).map(Detail.int)
        case "Integer 64": Int64(text).map(Detail.long)
        case "Boolean": .int(text == "YES" ? 1 : 0)
        case "Double": Double(text).map(Detail.double)
        case "Float": Float(text).map { .int(Int(Int32(bitPattern: $0.bitPattern))) }
        case "Decimal": .int(ascii.index(Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))?.description ?? text))
        case "String": .int(utf16.index(text))
        default: nil
        }
        return value.map { [.int(1), $0] } ?? [.int(0)]
    }

}

// MARK: - Writing

extension OptimizedModelWriter {
    private func write(_ record: PropertyRecord, to file: inout OptimizedModelData) {
        let start = file.count
        for value in [
            0, record.kind.rawValue, record.flags, record.modifier, record.hash, record.entity, record.name,
        ] { file.int(value) }
        file.int(record.validation == nil ? 0 : 1)
        if let validation = record.validation {
            file.array(validation.predicates)
            file.optionalArray(validation.warnings)
        }
        let hasExtras = record.limits != nil || record.renamingIdentifier != nil
        file.int(hasExtras ? 1 : 0)
        if hasExtras {
            file.int(record.renamingIdentifier == nil ? 0 : 1)
            file.int(record.renamingIdentifier ?? 0)
            write(record.limits, to: &file)
        }
        file.int(record.userInfo)
        file.int(record.position)
        for detail in record.details {
            switch detail {
            case .int(let value): file.int(value)
            case .long(let value): file.long(value)
            case .double(let value): file.long(Int64(bitPattern: value.bitPattern))
            }
        }
        file.align(4)
        file.replaceInts([file.count - start], at: start)
    }

    private func write(_ limits: (minimum: Limit, maximum: Limit)?, to file: inout OptimizedModelData) {
        guard let limits else {
            for _ in 0..<4 { file.int(0) }
            return
        }
        for limit in [limits.minimum, limits.maximum] {
            switch limit {
            case .integer(let value): file.long(value)
            case .double(let value): file.long(Int64(bitPattern: value.bitPattern))
            }
        }
    }

    private func flags(of index: Int) -> Int {
        let entity = entities[index]
        let properties = entity.properties.map(\.property)
        var flags = entity.entity.isAbstract ? 13 : 12
        if properties.contains(where: \.isSpotlightIndexed) { flags |= 32 }
        if properties.contains(where: \.isStoredInTruth) { flags |= 64 }
        if properties.contains(where: { $0.isExternal }) { flags |= 256 }
        var ancestor: Int? = index
        while let current = ancestor {
            if !entities[current].entity.uniquenessConstraints.isEmpty { flags |= 0x1800 }
            ancestor = entities[current].parent
        }
        if descendants(of: index).contains(where: { !entities[$0].entity.uniquenessConstraints.isEmpty }) { flags |= 0x1000 }
        return flags
    }

    /// Where each kind of property is among an entity's properties.
    private func ranges(of entity: Entity) -> [(location: Int, length: Int)] {
        let counts = Property.Group.allCases.map { group in entity.properties.filter { $0.group == group }.count }
        func range(_ groups: ClosedRange<Property.Group>) -> (location: Int, length: Int) {
            (
                counts[..<groups.lowerBound.rawValue].reduce(0, +),
                counts[groups.lowerBound.rawValue...groups.upperBound.rawValue].reduce(0, +)
            )
        }
        func range(_ group: Property.Group) -> (location: Int, length: Int) { range(group...group) }
        return [
            (0, entity.properties.count), range(.attribute ... .transientAttribute),
            range(.toOne ... .transientOrderedToMany), range(.attribute), range(.toOne ... .orderedToMany),
            range(.transientAttribute), range(.toOne), range(.toMany), range(.orderedToMany),
            range(.toMany ... .orderedToMany), range(.transientToOne), range(.transientToMany),
            range(.transientOrderedToMany), range(.transientToMany ... .transientOrderedToMany),
            range(.fetchedProperty), range(.attribute), (range(.attribute).length, 0),
            (entity.properties.count + range(.fetchedProperty).length, 0),
        ]
    }

    private func write(_ record: EntityRecord, _ index: Int, starts: [Int], to file: inout OptimizedModelData) {
        let entity = entities[index]
        let magic = Int(Int32(bitPattern: 0xDAED_FEEB))
        file.int(magic)
        let start = file.count
        for value in [0, record.modifier, record.hash, record.className, record.name] { file.int(value) }
        file.byte(entity.parent == nil ? 0 : 1)
        if let parent = entity.parent { file.int(parent) }
        file.int(entity.root)
        file.byte(entity.children.isEmpty ? 0 : 1)
        if let childTable = record.childTable {
            file.int(childTable)
            file.int(entity.children.count)
            for child in entity.children { file.long(Int64(child)) }
        }
        file.int(record.propertyTable)
        for _ in entity.properties { file.long(0) }
        for (position, property) in entity.properties.enumerated() {
            let recordIndex = recordIndex(of: property.name, in: property.owner, starts: starts)!
            if property.owner == index {
                file.int(0)
                file.int(recordIndex)
            } else {
                file.int(1)
                file.align(8)
                file.int(recordIndex)
                file.int(position)
                file.zeros(28)
            }
        }
        for range in ranges(of: entity) {
            file.long(Int64(range.location))
            file.long(Int64(range.length))
        }
        file.int(flags(of: index))
        for _ in 0..<8 { file.long(0) }
        file.long(Int64(record.renamingIdentifier))
        file.long(0)
        file.long(Int64(record.indexes.count))
        for index in record.indexes {
            file.long(Int64(index.name))
            file.optionalLong(index.predicate == 0 ? nil : Int64(index.predicate))
            file.long(Int64(index.elements.count))
            for element in index.elements {
                file.long(Int64(element.name))
                file.long(Int64(element.type))
                file.long(element.ascending ? 1 : 0)
                file.optionalLong(element.expression.map(Int64.init))
            }
        }
        file.long(Int64(record.constraints.count))
        for constraint in record.constraints { file.array(constraint) }
        file.int(record.userInfo)
        let family = descendants(of: index)
        file.int(family.count)
        // Core Data hashes these by their address, so their order differs with every run of momc.
        file.array(family.reversed())
        file.int(index)
        file.int(record.attributeTable)
        file.int(record.relationshipTable)
        file.int(magic)
        file.replaceInts([file.count - start], at: start)
    }

    private func write(_ request: FetchRequestRecord, to file: inout OptimizedModelData) {
        let magic = Int(Int32(bitPattern: 0xBEEF_CAFE))
        for value in [
            magic, 76, 0, 0, 0, 0, 0, 0, 1, request.entity, request.predicate, 0, 0, 0,
            Int(request.options.batchSize), 0, Int(request.options.fetchLimit), 0, Int(request.flags), magic,
        ] { file.int(value) }
    }
}
