import Crypto
import Foundation

/// Compiles Core Data models like Xcode's `momc`: a `.xcdatamodel` becomes a `.mom` (an
/// archived `NSManagedObjectModel`), a `.xcdatamodeld` becomes a `.momd` folder.
///
/// The archive is written byte for byte like momc 26.6 writes it: the key order of every
/// dictionary, where each object lands in `$objects`, and which strings and numbers are
/// shared all follow Apple's NSKeyedArchiver and CoreFoundation (see `KeyedArchiver`).
struct CoreDataModelCompiler { // swiftlint:disable:this type_body_length
    /// `CDMCompilerToolVersion` and `CDMCompilerXcodeVersion` of the momc being matched.
    var toolVersion: Double = 24902
    var xcodeVersion: Int64 = 260_600

    struct ModelError: Error, CustomStringConvertible {
        var description: String
    }

    /// The `.mom` for one model version.
    func compile(_ model: CoreDataModel) throws -> Data {
        var archiver = KeyedArchiver(classes: Self.classes, sharedClassNames: Self.sharedClassNames)
        return try archiver.archive(try Builder(model: model, compiler: self).build())
    }

    // MARK: - Building the object graph

    fileprivate final class Builder {
        let model: CoreDataModel
        let compiler: CoreDataModelCompiler
        let managedObjectModel = ArchiveObject("NSManagedObjectModel")
        var entities: [String: ArchiveObject] = [:]
        var relationships: [String: ArchiveObject] = [:]
        let selfExpression = ArchiveObject("NSSelfExpression", [("NSExpressionType", .inline(int32(1)))])
        /// The empty NSDictionary is one shared object in Foundation.
        let emptyDictionary = ArchiveObject("NSDictionary", [("NS.keys", .references([])), ("NS.objects", .references([]))])

        init(model: CoreDataModel, compiler: CoreDataModelCompiler) {
            self.model = model
            self.compiler = compiler
        }

        func build() throws -> ArchiveObject {
            for entity in model.entities {
                entities[entity.name] = ArchiveObject("NSEntityDescription")
                for property in entity.properties where property.kind == .relationship {
                    relationships["\(entity.name).\(property.name)"] = ArchiveObject("NSRelationshipDescription")
                }
            }
            for entity in model.entities {
                try fill(entity)
            }

            var fields: [(key: String, value: ArchiveValue)] = [
                ("NSEntities", .object(dictionary("NSMutableDictionary", model.entities.map {
                    ($0.name, .object(entities[$0.name]))
                }))),
                ("CDMCompilerToolVersion", .inline(.real(compiler.toolVersion))),
                ("CDMCompilerXcodeVersion", .inline(.integer(compiler.xcodeVersion))),
            ]
            let configurations = model.configurations.map { configuration in
                (configuration.name, ArchiveValue.object(set(configuration.memberEntities.map { ($0, .object(entities[$0])) })))
            }
            if !configurations.isEmpty {
                fields.append(("NSConfigurations", .object(dictionary("NSMutableDictionary", configurations))))
            }
            let templates = try model.fetchRequests.map { request in
                (request.attributes["name"] ?? "", ArchiveValue.object(try fetchRequest(request)))
            }
            fields.append(("NSFetchRequestTemplates", .object(templates.isEmpty ? nil : dictionary("NSMutableDictionary", templates))))
            let identifier = model.attributes["userDefinedModelVersionIdentifier"] ?? ""
            fields.append(("NSVersionIdentifiers", .object(ArchiveObject("NSSet", [("NS.objects",
                .references([.string(identifier)]))]))))
            managedObjectModel.fields = fields
            return managedObjectModel
        }

        private func fill(_ entity: CoreDataModel.Entity) throws {
            let object = entities[entity.name]!
            var properties: [(String, ArchiveValue)] = []
            for property in entity.properties {
                switch property.kind {
                case .attribute:
                    properties.append((property.name, .object(try attribute(property, of: object))))
                case .relationship:
                    properties.append((property.name, .object(try relationship(property, of: entity, object))))
                case .fetchedProperty:
                    properties.append((property.name, .object(try fetchedProperty(property, of: object))))
                }
            }
            let subentities = model.entities.filter { $0.parentEntity == entity.name }
            var fields: [(key: String, value: ArchiveValue)] = [
                ("NSEntityName", .string(entity.name)),
                ("NSSuperentity", .conditional(entity.parentEntity.flatMap { entities[$0] })),
                ("NSSubentities", .object(dictionary("NSMutableDictionary", subentities.map {
                    ($0.name, .object(entities[$0.name]))
                }))),
                ("NSProperties", .object(dictionary("NSMutableDictionary", properties))),
                ("NSUserInfo", .object(userInfo(entity.userInfo) ?? emptyDictionary)),
            ]
            if !entity.uniquenessConstraints.isEmpty {
                let tuples = entity.uniquenessConstraints.map { names in
                    ArchiveValue.object(ArchiveObject("NSMutableArray", [("NS.objects", .references(names.map { .string($0) }))]))
                }
                fields.append(("NSUniqueTuples", .object(ArchiveObject("NSMutableArray", [("NS.objects", .references(tuples))]))))
            }
            if !entity.fetchIndexes.isEmpty {
                let indexes = entity.fetchIndexes.map { fetchIndex($0, of: object) }
                fields.append(("NSFetchIndexDescriptions", .object(ArchiveObject("NSMutableArray", [("NS.objects",
                    .references(indexes))]))))
                fields.append(("NSCompoundIndexes", .object(ArchiveObject("NSMutableArray", [("NS.objects", .references([]))]))))
            }
            if entity.isAbstract {
                fields.append(("NSIsAbstract", .inline(.bool(true))))
            }
            fields += [
                ("NSClassNameForEntity", .string(entity.representedClassName)),
                ("NSVersionHashModifier", .string(entity.attributes["versionHashModifier"])),
                ("NSRenamingIdentifier", .string(entity.attributes["elementID"] ?? entity.name)),
                ("NSManagedObjectModel", .conditional(managedObjectModel)),
            ]
            object.fields = fields
        }

        private func fetchIndex(_ index: CoreDataModel.Element, of entity: ArchiveObject) -> ArchiveValue {
            let description = ArchiveObject("NSFetchIndexDescription")
            let elements = index.children.filter { $0.name == "fetchIndexElement" }.map { element in
                ArchiveValue.object(ArchiveObject("NSFetchIndexElementDescription", [
                    ("NSPropertyName", .string(element.attributes["property"])),
                    ("NSFetchIndexElementType", .inline(int32(element.attributes["type"] == "RTree" ? 1 : 0))),
                    ("NSFetchIndexDescription", .conditional(description)),
                    ("NSAscending", .inline(.bool(element.attributes["order"] != "descending"))),
                ]))
            }
            description.fields = [
                ("NSIndexName", .string(index.attributes["name"])),
                ("NSIndexElements", .object(ArchiveObject("NSArray", [("NS.objects", .references(elements))]))),
                ("NSPartialIndexPredicate", .null),
                ("NSEntity", .conditional(entity)),
            ]
            return .object(description)
        }

        /// `_P`: the property's flags as Core Data stores them.
        private func flags(
            _ property: CoreDataModel.Property,
            readOnly: Bool = false,
            transient: Bool,
            validated: Bool = false,
            spotlight: Bool = false
        ) -> Int64 {
            var value: Int64 = 1 | 128
            if property.isOptional { value |= 2 }
            if readOnly { value |= 4 }
            if transient { value |= 8 }
            if !validated { value |= 16 | 32 }
            if property.userInfo.isEmpty { value |= 64 }
            if spotlight { value |= 256 }
            if property.isOrdered { value |= 1024 }
            return value
        }

        private func attribute( // swiftlint:disable:this cyclomatic_complexity
            _ property: CoreDataModel.Property, of entity: ArchiveObject
        ) throws -> ArchiveObject {
            let typeName = property.attributeType ?? "Undefined"
            guard let type = Self.attributeTypes[typeName] else {
                throw ModelError(description: "attribute '\(property.name)' has an unknown type '\(typeName)'")
            }
            var valueClassName = type.className
            if typeName == "Transformable" { valueClassName = property.attributes["customClassName"] }

            var predicates: [ArchiveValue] = []
            var warnings: [ArchiveValue] = []
            let minimum = property.attributes["minValueString"]
            let maximum = property.attributes["maxValueString"]
            if typeName == "String" {
                if let minimum {
                    let value = try number(minimum, typeName: "Integer 64")
                    predicates.append(.object(comparison(keyPath("length"), constant(value), type: 3)))
                    warnings.append(.number(.integer(1670)))
                }
                if let maximum {
                    let value = try number(maximum, typeName: "Integer 64")
                    predicates.append(.object(comparison(keyPath("length"), constant(value), type: 1)))
                    warnings.append(.number(.integer(1660)))
                }
            } else if Self.numericTypes.contains(typeName) {
                if let minimum {
                    let value = try number(minimum, typeName: typeName)
                    predicates.append(.object(comparison(.object(selfExpression), constant(value), type: 3)))
                    warnings.append(.number(.integer(1620)))
                }
                if let maximum {
                    let value = try number(maximum, typeName: typeName)
                    predicates.append(.object(comparison(.object(selfExpression), constant(value), type: 1)))
                    warnings.append(.number(.integer(1610)))
                }
            }
            let spotlight = property.attributes["spotlightIndexingEnabled"] == "YES"
            let transient = property.isTransient

            var fields: [(key: String, value: ArchiveValue)] = [
                ("_P", .inline(.integer(flags(property, transient: transient, validated: !predicates.isEmpty, spotlight: spotlight)))),
            ]
            if property.isOptional { fields.append(("NSIsOptional", .inline(.bool(true)))) }
            if transient { fields.append(("NSIsTransient", .inline(.bool(true)))) }
            fields.append(("NSEntity", .conditional(entity)))
            fields.append(("NSPropertyName", .string(property.name)))
            if !predicates.isEmpty {
                fields.append(("NSValidationPredicates", .object(ArchiveObject("NSArray", [("NS.objects", .references(predicates))]))))
                fields.append(("NSValidationWarnings", .object(ArchiveObject("NSArray", [("NS.objects", .references(warnings))]))))
            }
            if let info = userInfo(property.userInfo) { fields.append(("NSUserInfo", .object(info))) }
            var defaultValue = ArchiveValue.null
            if let text = property.attributes["defaultValueString"] {
                defaultValue = try self.defaultValue(text, typeName: typeName)
            }
            fields += [
                ("NSAttributeType", .inline(.integer(type.code))),
                ("NSAttributeValueClassName", .string(valueClassName)),
                ("NSValueTransformerName", .string(property.attributes["valueTransformerName"])),
                ("NSDefaultValue", defaultValue),
                ("NSFlagsKey", .inline(.integer(property.attributes["allowsExternalBinaryDataStorage"] == "YES" ? 4 : 0))),
                ("NSRenamingIdentifier", .string(property.attributes["elementID"] ?? property.name)),
            ]
            if spotlight {
                fields.append(("NSIsIndexed", .inline(.bool(true))))
                fields.append(("NSIndexedBySpotlight", .inline(.bool(true))))
            }
            return ArchiveObject("NSAttributeDescription", fields)
        }

        private func defaultValue(_ text: String, typeName: String) throws -> ArchiveValue {
            switch typeName {
            case "Integer 16", "Integer 32", "Integer 64", "Double", "Float", "Boolean":
                return .number(try number(text, typeName: typeName))
            case "Decimal":
                return .object(try decimal(text))
            case "String":
                return .string(text)
            default:
                throw ModelError(description: "xtool can't compile default values of \(typeName) attributes yet")
            }
        }

        private func number(_ text: String, typeName: String) throws -> ArchiveNumber {
            let result: ArchiveNumber? = switch typeName {
            case "Integer 16", "Integer 32", "Integer 64", "Date", "Decimal": Int64(text).map(ArchiveNumber.integer)
            case "Double": Double(text).map(ArchiveNumber.double)
            case "Float": Float(text).map(ArchiveNumber.float)
            case "Boolean": ["YES": true, "NO": false][text].map(ArchiveNumber.bool)
            default: nil
            }
            guard let result else { throw ModelError(description: "'\(text)' isn't a valid \(typeName) value") }
            return result
        }

        /// An NSDecimalNumber, as `NSDecimalNumberPlaceholder` archives it.
        private func decimal(_ text: String) throws -> ArchiveObject {
            var digits = text
            let negative = digits.hasPrefix("-")
            if negative || digits.hasPrefix("+") { digits.removeFirst() }
            let parts = digits.split(separator: ".", omittingEmptySubsequences: false)
            guard (1...2).contains(parts.count), parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }) else {
                throw ModelError(description: "'\(text)' isn't a valid Decimal value")
            }
            var exponent = -(parts.count == 2 ? parts[1].count : 0)
            var mantissa = UInt64(String(parts.joined()).drop { $0 == "0" }) ?? 0
            while mantissa != 0 && mantissa % 10 == 0 {
                mantissa /= 10
                exponent += 1
            }
            var length: Int64 = 0
            var rest = mantissa
            while rest != 0 { length += 1; rest >>= 16 }
            var bytes = Data(count: 16)
            for index in 0..<4 {
                let word = UInt16(truncatingIfNeeded: mantissa >> (16 * UInt64(index)))
                bytes[2 * index] = UInt8(word & 0xFF)
                bytes[2 * index + 1] = UInt8(word >> 8)
            }
            return ArchiveObject("NSDecimalNumberPlaceholder", [
                ("NS.exponent", .inline(.integer(Int64(exponent)))),
                ("NS.length", .inline(.integer(length))),
                ("NS.negative", .inline(.bool(negative))),
                ("NS.compact", .inline(.bool(mantissa != 0))),
                ("NS.mantissa.bo", .inline(.integer(1))),
                ("NS.mantissa", .inline(.data(bytes))),
            ])
        }

        private func relationship(
            _ property: CoreDataModel.Property,
            of entity: CoreDataModel.Entity,
            _ entityObject: ArchiveObject
        ) throws -> ArchiveObject {
            let object = relationships["\(entity.name).\(property.name)"]!
            guard let destination = property.destinationEntity, let destinationObject = entities[destination] else {
                throw ModelError(description: "relationship '\(entity.name).\(property.name)' has no destination entity")
            }
            let inverseName = property.attributes["inverseName"]
            let inverse = inverseName.flatMap { relationships["\(destination).\($0)"] }
            let deleteRule = Self.deleteRules[property.attributes["deletionRule"] ?? "Nullify"] ?? 1
            let maxCount = Int64(property.attributes["maxCount"] ?? (property.isToMany ? "0" : "1")) ?? 0
            let minCount = Int64(property.attributes["minCount"] ?? "0") ?? 0
            var fields: [(key: String, value: ArchiveValue)] = [
                ("_P", .inline(.integer(flags(property, transient: property.isTransient)))),
                ("NSDestinationEntity", .conditional(destinationObject)),
                ("NSEntity", .conditional(entityObject)),
                ("NSDeleteRule", .inline(.integer(deleteRule))),
                ("NSInverseRelationship", .conditional(inverse)),
                ("_NSInverseRelationshipName", .string(inverseName)),
            ]
            if property.isOptional { fields.append(("NSIsOptional", .inline(.bool(true)))) }
            fields += [
                ("NSMaxCount", .inline(.integer(maxCount))),
                ("NSPropertyName", .string(property.name)),
                ("NSRenamingIdentifier", .string(property.attributes["elementID"] ?? property.name)),
                ("NSMinCount", .inline(.integer(minCount))),
                ("_NSDestinationEntityName", .string(destination)),
            ]
            if property.isOrdered { fields.append(("NSIsOrdered", .inline(.bool(true)))) }
            object.fields = fields
            return object
        }

        private func fetchedProperty(_ property: CoreDataModel.Property, of entity: ArchiveObject) throws -> ArchiveObject {
            guard let request = property.fetchRequest else {
                throw ModelError(description: "fetched property '\(property.name)' has no fetch request")
            }
            var fields: [(key: String, value: ArchiveValue)] = [
                ("_P", .inline(.integer(flags(property, readOnly: true, transient: true)))),
            ]
            if property.isOptional { fields.append(("NSIsOptional", .inline(.bool(true)))) }
            fields += [
                ("NSIsTransient", .inline(.bool(true))),
                ("NSEntity", .conditional(entity)),
                ("NSPropertyName", .string(property.name)),
                ("_NSFetchRequestEntityName", .string(request.attributes["entity"])),
                ("NSRenamingIdentifier", .string(property.attributes["elementID"] ?? property.name)),
                ("NSIsReadOnly", .inline(.bool(true))),
                ("NSFetchRequest", .object(try fetchRequest(request))),
            ]
            return ArchiveObject("NSFetchedPropertyDescription", fields)
        }

        private func fetchRequest(_ element: CoreDataModel.Element) throws -> ArchiveObject {
            let entityName = element.attributes["entity"] ?? ""
            guard let entity = entities[entityName] else {
                throw ModelError(description: "fetch request '\(element.attributes["name"] ?? "")' "
                    + "uses an unknown entity '\(entityName)'")
            }
            var predicate: ArchiveObject?
            if let text = element.attributes["predicateString"] {
                predicate = try PredicateParser(text: text, builder: self).parse()
            }
            for unsupported in ["fetchBatchSize", "resultType", "includesSubentities", "includesPropertyValues",
                                "returnsObjectsAsFaults", "returnsDistinctResults", "includesPendingChanges"]
            where element.attributes[unsupported] != nil {
                throw ModelError(description: "fetch request option '\(unsupported)' isn't supported yet")
            }
            return ArchiveObject("NSFetchRequest", [
                ("NSPredicate", .object(predicate)),
                ("NSEntity", .conditional(entity)),
                ("NSSortDescriptors", .null),
                ("NSValuesToFetch", .null),
                ("NSHasFetchRequestFlags", .inline(.bool(true))),
                ("NSFetchRequestFlags", .inline(.integer(30))),
                ("NSResultType", .inline(int32(0))),
                ("NSValuesToGroupBy", .null),
                ("NSHavingPredicate", .null),
                ("NSFetchOffset", .inline(.integer(0))),
                ("NSFetchLimit", .inline(.integer(Int64(element.attributes["fetchLimit"] ?? "0") ?? 0))),
                ("NSBatchSize", .inline(.integer(0))),
                ("NSRelationshipKeyPathsForPrefetching", .null),
                ("NSAllocationType", .inline(int32(0))),
            ])
        }

        private func userInfo(_ entries: [CoreDataModel.UserInfoEntry]) -> ArchiveObject? {
            entries.isEmpty ? nil : dictionary("NSDictionary", entries.map { ($0.key, .string($0.value)) })
        }

        // MARK: Predicates

        func keyPath(_ path: String, operand: ArchiveValue? = nil, function: Bool = false) -> ArchiveValue {
            let specifier = ArchiveObject("NSKeyPathSpecifierExpression", [
                ("NSKeyPath", .string(path)),
                ("NSExpressionType", .inline(int32(10))),
            ])
            return .object(ArchiveObject("NSKeyPathExpression", [
                ("NSSelectorName", .string(function ? "valueForKeyPath:" : "valueForKey:")),
                ("NSOperand", operand ?? .object(selfExpression)),
                ("NSArguments", .object(ArchiveObject("NSMutableArray", [("NS.objects", .references([.object(specifier)]))]))),
                ("NSExpressionType", .inline(int32(function ? 4 : 3))),
            ]))
        }

        func variable(_ name: String) -> ArchiveValue {
            .object(ArchiveObject("NSVariableExpression", [
                ("NSVariable", .string(name)),
                ("NSExpressionType", .inline(int32(2))),
            ]))
        }

        func constant(_ value: ArchiveNumber) -> ArchiveValue {
            .object(ArchiveObject("NSConstantValueExpression", [
                ("NSConstantValue", .number(value)),
                ("NSExpressionType", .inline(int32(0))),
            ]))
        }

        func constant(string: String) -> ArchiveValue {
            .object(ArchiveObject("NSConstantValueExpression", [
                ("NSConstantValue", .string(string)),
                ("NSExpressionType", .inline(int32(0))),
            ]))
        }

        /// `type` is an `NSPredicate.Operator` raw value.
        func comparison(_ left: ArchiveValue, _ right: ArchiveValue, type: Int64) -> ArchiveObject {
            let operatorObject: ArchiveObject
            if type == 4 || type == 5 {
                operatorObject = ArchiveObject("NSEqualityPredicateOperator", [
                    ("NSOperatorType", .inline(int32(type))),
                    ("NSModifier", .inline(int32(0))),
                    ("NSNegate", .inline(.bool(type == 5))),
                    ("NSOptions", .inline(int32(0))),
                ])
            } else {
                operatorObject = ArchiveObject("NSComparisonPredicateOperator", [
                    ("NSOperatorType", .inline(int32(type))),
                    ("NSModifier", .inline(int32(0))),
                    ("NSVariant", .inline(int32(type))),
                    ("NSOptions", .inline(int32(0))),
                ])
            }
            return ArchiveObject("NSComparisonPredicate", [
                ("NSLeftExpression", left),
                ("NSRightExpression", right),
                ("NSPredicateOperator", .object(operatorObject)),
            ])
        }

        static let attributeTypes: [String: (code: Int64, className: String?)] = [
            "Undefined": (0, nil), "Integer 16": (100, "NSNumber"), "Integer 32": (200, "NSNumber"),
            "Integer 64": (300, "NSNumber"), "Decimal": (400, "NSDecimalNumber"), "Double": (500, "NSNumber"),
            "Float": (600, "NSNumber"), "String": (700, "NSString"), "Boolean": (800, "NSNumber"),
            "Date": (900, "NSDate"), "Binary": (1000, "NSData"), "UUID": (1100, "NSUUID"), "URI": (1200, "NSURL"),
            "Transformable": (1800, nil), "ObjectID": (2000, "NSManagedObjectID"),
        ]
        static let numericTypes: Set<String> = ["Integer 16", "Integer 32", "Integer 64", "Double", "Float", "Decimal"]
        static let deleteRules: [String: Int64] = ["No Action": 0, "Nullify": 1, "Cascade": 2, "Deny": 3]
    }

    /// A small parser for the comparisons Xcode's model editor writes: `key op value`, where
    /// each side is a key path, `$VARIABLE.keyPath`, a number, `YES`/`NO` or a quoted string.
    fileprivate struct PredicateParser {
        var text: String
        var builder: Builder

        func parse() throws -> ArchiveObject {
            let operators: [(String, Int64)] = [("<=", 1), (">=", 3), ("==", 4), ("!=", 5), ("<>", 5), ("=<", 1), ("=>", 3),
                                                ("<", 0), (">", 2), ("=", 4)]
            for (symbol, type) in operators {
                guard let range = text.range(of: " \(symbol) ") else { continue }
                let left = text[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                let right = text[range.upperBound...].trimmingCharacters(in: .whitespaces)
                return builder.comparison(try operand(left), try operand(right), type: type)
            }
            throw ModelError(description: "xtool can't compile the predicate '\(text)' yet")
        }

        private func operand(_ token: String) throws -> ArchiveValue {
            switch token.uppercased() {
            case "YES", "TRUE": return builder.constant(.bool(true))
            case "NO", "FALSE": return builder.constant(.bool(false))
            default: break
            }
            if let integer = Int64(token) { return builder.constant(.integer(integer)) }
            if token.contains("."), let double = Double(token), token.first.map({ $0.isNumber || $0 == "-" }) == true {
                return builder.constant(.double(double))
            }
            if token.count >= 2, let quote = token.first, quote == "\"" || quote == "'", token.last == quote {
                return builder.constant(string: String(token.dropFirst().dropLast()))
            }
            if token.hasPrefix("$") {
                let parts = token.dropFirst().split(separator: ".", maxSplits: 1)
                let variable = builder.variable(String(parts[0]))
                return parts.count == 2 ? builder.keyPath(String(parts[1]), operand: variable, function: true) : variable
            }
            guard token.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }) else {
                throw ModelError(description: "xtool can't compile the predicate '\(text)' yet")
            }
            return builder.keyPath(token)
        }
    }

    // MARK: - Collections

    /// An NSDictionary or NSMutableDictionary, with its keys in CoreFoundation's order.
    fileprivate static func dictionary(_ className: String, _ pairs: [(String, ArchiveValue)]) -> ArchiveObject {
        var values: [String: ArchiveValue] = [:]
        for (key, value) in pairs { values[key] = value }
        let keys = CFHashOrder.order(pairs.map(\.0))
        return ArchiveObject(className, [
            ("NS.keys", .references(keys.map { .string($0) })),
            ("NS.objects", .references(keys.map { values[$0]! })),
        ])
    }

    /// An NSSet of named objects, in CoreFoundation's order of their names.
    fileprivate static func set(_ items: [(String, ArchiveValue)]) -> ArchiveObject {
        var values: [String: ArchiveValue] = [:]
        for (key, value) in items { values[key] = value }
        return ArchiveObject("NSSet", [("NS.objects", .references(CFHashOrder.order(items.map(\.0)).map { values[$0]! }))])
    }

    // MARK: - Classes

    static let sharedClassNames: Set<String> = [
        "NSObject", "NSMutableDictionary", "NSDictionary", "NSArray", "NSMutableArray", "NSSet", "NSExpression",
        "NSSelfExpression", "NSConstantValueExpression", "NSPredicateOperator", "NSComparisonPredicate", "NSPredicate",
        "NSKeyPathSpecifierExpression", "NSKeyPathExpression", "NSFunctionExpression", "NSEqualityPredicateOperator",
        "NSNumber", "NSValue", "NSPersistentStoreRequest",
    ]

    // Key insertion orders that reproduce the key order of every object momc wrote for the
    // reference models (Tests/XToolTests/Fixtures/CoreDataProbe-Xcode).
    static let classes: [String: ArchiveClass] = [
        "NSManagedObjectModel": .init(
            keyInsertionOrder: ["NSEntities", "$class", "NSConfigurations", "NSFetchRequestTemplates", "CDMCompilerToolVersion",
                                "NSVersionIdentifiers", "CDMCompilerXcodeVersion"],
            chain: ["NSManagedObjectModel", "NSObject"]),
        "NSMutableDictionary": .init(keyInsertionOrder: ["$class", "NS.keys", "NS.objects"],
                                     chain: ["NSMutableDictionary", "NSDictionary", "NSObject"]),
        "NSDictionary": .init(keyInsertionOrder: ["NS.keys", "$class", "NS.objects"], chain: ["NSDictionary", "NSObject"]),
        "NSEntityDescription": .init(
            keyInsertionOrder: ["NSSuperentity", "NSSubentities", "NSIsAbstract", "NSEntityName", "NSRenamingIdentifier",
                                "NSProperties", "NSUserInfo", "$class", "NSUniqueTuples", "NSVersionHashModifier",
                                "NSFetchIndexDescriptions", "NSClassNameForEntity", "NSManagedObjectModel", "NSCompoundIndexes"],
            chain: ["NSEntityDescription", "NSObject"]),
        "NSAttributeDescription": .init(
            keyInsertionOrder: ["_P", "NSIsOptional", "NSValidationPredicates", "NSIsTransient", "NSRenamingIdentifier", "NSEntity",
                                "NSAttributeType", "NSUserInfo", "NSAttributeValueClassName", "NSDefaultValue", "NSValidationWarnings",
                                "NSPropertyName", "NSValueTransformerName", "$class", "NSFlagsKey", "NSIndexedBySpotlight",
                                    "NSIsIndexed"],
            chain: ["NSAttributeDescription", "NSPropertyDescription", "NSObject"]),
        "NSRelationshipDescription": .init(
            keyInsertionOrder: ["NSMaxCount", "NSIsOptional", "NSPropertyName", "NSDestinationEntity", "_P", "NSEntity", "NSIsOrdered",
                                "NSInverseRelationship", "_NSDestinationEntityName", "NSDeleteRule", "NSRenamingIdentifier", "$class",
                                "NSMinCount", "_NSInverseRelationshipName"],
            chain: ["NSRelationshipDescription", "NSPropertyDescription", "NSObject"]),
        "NSFetchedPropertyDescription": .init(
            keyInsertionOrder: ["NSPropertyName", "NSIsOptional", "$class", "_P", "_NSFetchRequestEntityName", "NSIsTransient",
                                "NSRenamingIdentifier", "NSIsReadOnly", "NSFetchRequest", "NSEntity"],
            chain: ["NSFetchedPropertyDescription", "NSPropertyDescription", "NSObject"]),
        "NSFetchRequest": .init(
            keyInsertionOrder: ["NSEntity", "NSAllocationType", "NSFetchLimit", "NSValuesToFetch",
                "NSRelationshipKeyPathsForPrefetching",
                                "NSPredicate", "NSFetchOffset", "NSHavingPredicate", "NSValuesToGroupBy", "NSSortDescriptors",
                                "NSBatchSize", "$class", "NSResultType", "NSHasFetchRequestFlags", "NSFetchRequestFlags"],
            chain: ["NSFetchRequest", "NSPersistentStoreRequest", "NSObject"]),
        "NSFetchIndexDescription": .init(
            keyInsertionOrder: ["$class", "NSIndexName", "NSIndexElements", "NSEntity", "NSPartialIndexPredicate"],
            chain: ["NSFetchIndexDescription", "NSObject"]),
        "NSFetchIndexElementDescription": .init(
            keyInsertionOrder: ["NSFetchIndexElementType", "NSPropertyName", "NSFetchIndexDescription", "NSAscending", "$class"],
            chain: ["NSFetchIndexElementDescription", "NSObject"]),
        "NSArray": .init(keyInsertionOrder: ["NS.objects", "$class"], chain: ["NSArray", "NSObject"]),
        "NSMutableArray": .init(keyInsertionOrder: ["$class", "NS.objects"], chain: ["NSMutableArray", "NSArray", "NSObject"]),
        "NSSet": .init(keyInsertionOrder: ["$class", "NS.objects"], chain: ["NSSet", "NSObject"]),
        "NSComparisonPredicate": .init(
            keyInsertionOrder: ["NSLeftExpression", "NSRightExpression", "NSPredicateOperator", "$class"],
            chain: ["NSComparisonPredicate", "NSPredicate", "NSObject"]),
        "NSComparisonPredicateOperator": .init(
            keyInsertionOrder: ["NSOperatorType", "NSOptions", "NSVariant", "$class", "NSModifier"],
            chain: ["NSComparisonPredicateOperator", "NSPredicateOperator", "NSObject"]),
        "NSEqualityPredicateOperator": .init(
            keyInsertionOrder: ["NSOperatorType", "NSOptions", "NSNegate", "$class", "NSModifier"],
            chain: ["NSEqualityPredicateOperator", "NSPredicateOperator", "NSObject"]),
        "NSSelfExpression": .init(keyInsertionOrder: ["$class", "NSExpressionType"],
                                  chain: ["NSSelfExpression", "NSExpression", "NSObject"]),
        "NSConstantValueExpression": .init(keyInsertionOrder: ["$class", "NSConstantValue", "NSExpressionType"],
                                           chain: ["NSConstantValueExpression", "NSExpression", "NSObject"]),
        "NSKeyPathExpression": .init(
            keyInsertionOrder: ["NSSelectorName", "NSExpressionType", "NSOperand", "$class", "NSArguments"],
            chain: ["NSKeyPathExpression", "NSFunctionExpression", "NSExpression", "NSObject"]),
        "NSKeyPathSpecifierExpression": .init(keyInsertionOrder: ["NSKeyPath", "NSExpressionType", "$class"],
                                              chain: ["NSKeyPathSpecifierExpression", "NSExpression", "NSObject"]),
        "NSVariableExpression": .init(keyInsertionOrder: ["$class", "NSExpressionType", "NSVariable"],
                                      chain: ["NSVariableExpression", "NSExpression", "NSObject"]),
        "NSDecimalNumberPlaceholder": .init(
            keyInsertionOrder: ["NS.mantissa", "NS.compact", "NS.negative", "$class", "NS.mantissa.bo", "NS.length", "NS.exponent"],
            chain: ["NSDecimalNumberPlaceholder", "NSDecimalNumber", "NSNumber", "NSValue", "NSObject"]),
    ]
}

private func int32(_ value: Int64) -> PlistNode {
    .integer(value, identity: ArchiveIdentity.int32)
}

extension CoreDataModelCompiler.Builder {
    fileprivate func dictionary(_ className: String, _ pairs: [(String, ArchiveValue)]) -> ArchiveObject {
        CoreDataModelCompiler.dictionary(className, pairs)
    }

    fileprivate func set(_ items: [(String, ArchiveValue)]) -> ArchiveObject {
        CoreDataModelCompiler.set(items)
    }
}

// MARK: - Model files

extension CoreDataModelCompiler {
    /// Compiles a `.xcdatamodeld` into `<Model>.momd` (one `.mom` per version and
    /// `VersionInfo.plist`) or a `.xcdatamodel` into `<Model>.mom`, inside `directory`.
    /// Returns the compiled file's URL.
    @discardableResult
    func compileModel(at source: URL, into directory: URL, warn: (String) -> Void = { _ in }) throws -> URL {
        let fileManager = FileManager.default
        let name = source.deletingPathExtension().lastPathComponent
        if source.pathExtension == "xcdatamodel" {
            let output = directory.appendingPathComponent("\(name).mom")
            try compile(CoreDataModel(contentsOf: source)).write(to: output)
            return output
        }
        let bundle = try CoreDataModelBundle(url: source)
        let output = directory.appendingPathComponent("\(name).momd")
        try? fileManager.removeItem(at: output)
        try fileManager.createDirectory(at: output, withIntermediateDirectories: true)
        var hashes: [String: [String: Data]] = [:]
        for version in bundle.versions {
            let model = try bundle.model(version)
            try compile(model).write(to: output.appendingPathComponent("\(version).mom"))
            hashes[version] = try CoreDataVersionHash.entityHashes(of: model)
        }
        try versionInfo(currentVersion: bundle.currentVersion, hashes: hashes)
            .write(to: output.appendingPathComponent("VersionInfo.plist"))
        if bundle.versions.count > 1 {
            // momc also writes "<current version>.omo", an optimized copy of the current model,
            // when there are several versions. Core Data loads the .mom when it's missing.
            warn("\(name).momd: the optimized model (\(bundle.currentVersion).omo) isn't written yet")
        }
        return output
    }

    /// `VersionInfo.plist`: the current version, and for each version its entities' version
    /// hashes and a checksum of them (SHA-256 of the hashes, entities sorted by name).
    func versionInfo(currentVersion: String, hashes: [String: [String: Data]]) -> Data {
        // momc's string objects: each version name is one object in the checksums, which the
        // hashes reuse only for the current version; the current version's name is another.
        var identities: [String: Int] = [:]
        for (index, version) in hashes.keys.sorted().enumerated() { identities[version] = 100 + index }
        func dictionary(_ pairs: [(String, PlistNode)], identity: (String) -> Int = { _ in 0 }) -> PlistNode {
            var values: [String: PlistNode] = [:]
            for (key, value) in pairs { values[key] = value }
            return .dictionary(CFHashOrder.order(pairs.map(\.0)).map { (.string($0, identity: identity($0)), values[$0]!) })
        }
        // momc adds the current version first.
        let versions = [currentVersion] + hashes.keys.sorted().filter { $0 != currentVersion }
        let checksums = versions.map { version in
            let entities = hashes[version]!
            let joined = entities.keys.sorted().reduce(into: Data()) { $0.append(entities[$1]!) }
            return (version, PlistNode.string(Data(SHA256.hash(data: joined)).base64EncodedString()))
        }
        let versionHashes = versions.map { version in
            let entities = hashes[version]!
            return (version, dictionary(entities.keys.sorted().map { ($0, PlistNode.data(entities[$0]!)) }))
        }
        let root = dictionary([
            ("NSManagedObjectModel_CurrentVersionName", .string(currentVersion, identity: 300)),
            ("NSManagedObjectModel_VersionChecksums", dictionary(checksums) { identities[$0] ?? 0 }),
            ("NSManagedObjectModel_VersionHashes", dictionary(versionHashes) { $0 == currentVersion ? identities[$0] ?? 0 : 200 }),
        ])
        return BinaryPlistWriter.data(root)
    }
}

/// Core Data's version hashes (`NSEntityDescription.versionHash`).
/// Core Data's version hashes (`NSEntityDescription.versionHash`), as momc writes them to
/// `VersionInfo.plist`. Worked out from the bytes Core Data feeds to SHA-256 (logged with the
/// `.github/coredata-probe` lldb probe):
/// - property: SHA-256(name, [optional | transient << 1 | readOnly << 2, 0], versionHashModifier)
/// - attribute: SHA-256(property hash, Int32 type, [1 if external binary storage])
/// - relationship: SHA-256(property hash, destination, inverse, Int32 maxCount, Int32 minCount,
///   [1, 0 if ordered])
/// - entity: SHA-256(name, isAbstract, parent's hash, hashes of its non-transient attributes and
///   relationships (inherited ones too) sorted by name, versionHashModifier, uniqueness constraints)
enum CoreDataVersionHash {
    struct UnknownTypeError: Error, CustomStringConvertible {
        var type: String
        var description: String { "unknown Core Data attribute type '\(type)'" }
    }

    static func entityHashes(of model: CoreDataModel) throws -> [String: Data] {
        var hashes: [String: Data] = [:]
        for entity in model.entities {
            hashes[entity.name] = try hash(of: entity, in: model)
        }
        return hashes
    }

    static func hash(of entity: CoreDataModel.Entity, in model: CoreDataModel) throws -> Data {
        var sha = SHA256()
        sha.update(data: Data(entity.name.utf8))
        sha.update(data: Data([entity.isAbstract ? 1 : 0]))
        var properties = entity.properties
        if let parentName = entity.parentEntity, let parent = model.entity(named: parentName) {
            sha.update(data: try hash(of: parent, in: model))
            properties += inheritedProperties(of: parent, in: model)
        }
        // Transient and fetched properties don't change the store, so they aren't hashed.
        let stored = properties
            .filter { $0.kind != .fetchedProperty && !$0.isTransient }
            .sorted { Array($0.name.utf8).lexicographicallyPrecedes(Array($1.name.utf8)) }
        for property in stored {
            sha.update(data: try hash(of: property))
        }
        if let modifier = entity.attributes["versionHashModifier"], !modifier.isEmpty {
            sha.update(data: Data(modifier.utf8))
        }
        for constraint in entity.uniquenessConstraints {
            for name in constraint {
                sha.update(data: Data(name.utf8))
            }
        }
        return Data(sha.finalize())
    }

    private static func inheritedProperties(
        of entity: CoreDataModel.Entity, in model: CoreDataModel
    ) -> [CoreDataModel.Property] {
        var properties = entity.properties
        if let parentName = entity.parentEntity, let parent = model.entity(named: parentName) {
            properties += inheritedProperties(of: parent, in: model)
        }
        return properties
    }

    static func hash(of property: CoreDataModel.Property) throws -> Data {
        var sha = SHA256()
        sha.update(data: Data(property.name.utf8))
        let readOnly = property.kind == .fetchedProperty
        let transient = property.isTransient || property.kind == .fetchedProperty
        let flags = (property.isOptional ? 1 : 0) | (transient ? 2 : 0) | (readOnly ? 4 : 0)
        sha.update(data: Data([UInt8(flags), 0]))
        if let modifier = property.attributes["versionHashModifier"], !modifier.isEmpty {
            sha.update(data: Data(modifier.utf8))
        }
        let base = Data(sha.finalize())

        switch property.kind {
        case .fetchedProperty:
            return base
        case .attribute:
            let typeName = property.attributeType ?? "Undefined"
            guard let type = CoreDataModelCompiler.Builder.attributeTypes[typeName] else {
                throw UnknownTypeError(type: typeName)
            }
            var attribute = SHA256()
            attribute.update(data: base)
            attribute.update(data: int32(type.code))
            if property.attributes["allowsExternalBinaryDataStorage"] == "YES" {
                attribute.update(data: Data([1]))
            }
            return Data(attribute.finalize())
        case .relationship:
            let maxCount = Int64(property.attributes["maxCount"] ?? (property.isToMany ? "0" : "1")) ?? 0
            let minCount = Int64(property.attributes["minCount"] ?? "0") ?? 0
            var relationship = SHA256()
            relationship.update(data: base)
            relationship.update(data: Data((property.destinationEntity ?? "").utf8))
            if let inverse = property.attributes["inverseName"], !inverse.isEmpty {
                relationship.update(data: Data(inverse.utf8))
            }
            relationship.update(data: int32(maxCount))
            relationship.update(data: int32(minCount))
            if property.isOrdered {
                relationship.update(data: Data([1, 0]))
            }
            return Data(relationship.finalize())
        }
    }

    private static func int32(_ value: Int64) -> Data {
        withUnsafeBytes(of: Int32(truncatingIfNeeded: value).littleEndian) { Data($0) }
    }
}
