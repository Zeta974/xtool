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
    /// The Swift module of the target the model belongs to (momc's `--module`): entity classes
    /// set to "Current Product Module" (`.Item`) are in this module.
    var module: String?

    struct ModelError: Error, CustomStringConvertible {
        var description: String
    }

    /// The `.mom` for one model version.
    func compile(_ model: CoreDataModel) throws -> Data {
        var archiver = KeyedArchiver(classes: Self.classes, sharedClassNames: Self.sharedClassNames)
        return try archiver.archive(try Builder(model: model, compiler: self).build())
    }

    func className(of entity: CoreDataModel.Entity) -> String? {
        // Core Data doesn't store its default class.
        guard let name = entity.representedClassName, name != "NSManagedObject" else { return nil }
        guard let module, name.hasPrefix(".") else { return name }
        return module + name
    }

    // MARK: - Building the object graph

    final class Builder {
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
            // momc collects the entities in a dictionary first, then adds them in its order.
            let entityNames = CFHashOrder.order(CoreDataModel.sorted(model.entities.map(\.name)))

            var fields: [(key: String, value: ArchiveValue)] = [
                ("NSEntities", .object(dictionary("NSMutableDictionary", entityNames.map {
                    ($0, .object(entities[$0]))
                }))),
                ("CDMCompilerToolVersion", .inline(.real(compiler.toolVersion))),
                ("CDMCompilerXcodeVersion", .inline(.integer(compiler.xcodeVersion))),
            ]
            let configurations = model.configurations.sorted { $0.name < $1.name }.map { configuration in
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
            for property in entity.orderedProperties {
                switch property.kind {
                case .attribute:
                    properties.append((property.name, .object(try attribute(property, of: entity, object))))
                case .relationship:
                    properties.append((property.name, .object(try relationship(property, of: entity, object))))
                case .fetchedProperty:
                    properties.append((property.name, .object(try fetchedProperty(property, of: object))))
                }
            }
            let subentities = CoreDataModel.sorted(
                model.entities.filter { $0.parentEntity == entity.name }.map(\.name)
            )
            var fields: [(key: String, value: ArchiveValue)] = [
                ("NSEntityName", .string(entity.name)),
                ("NSClassNameForEntity", .string(compiler.className(of: entity))),
                ("NSSuperentity", .conditional(entity.parentEntity.flatMap { entities[$0] })),
                ("NSSubentities", .object(dictionary("NSMutableDictionary", subentities.map {
                    ($0, .object(entities[$0]))
                }))),
                ("NSProperties", .object(dictionary("NSMutableDictionary", properties))),
                ("NSUserInfo", .object(userInfo(entity.userInfo) ?? emptyDictionary)),
            ]
            fields.append(("NSVersionHashModifier", .string(entity.attributes["versionHashModifier"])))
            if !entity.uniquenessConstraints.isEmpty {
                let tuples = entity.uniquenessConstraints.map { names in
                    ArchiveValue.object(ArchiveObject("NSMutableArray", [("NS.objects", .references(names.map { .string($0) }))]))
                }
                fields.append(("NSUniqueTuples", .object(ArchiveObject("NSMutableArray", [("NS.objects", .references(tuples))]))))
            }
            let indexes = entity.allFetchIndexes
            if !indexes.isEmpty {
                fields.append(("NSFetchIndexDescriptions", .object(ArchiveObject("NSMutableArray", [("NS.objects",
                    .references(try indexes.map { try fetchIndex($0, of: object) }))]))))
                // The older form of the indexes that cover several properties.
                let compound = indexes.map { $0.children.compactMap { $0.attributes["property"] } }.filter { $0.count > 1 }
                fields.append(("NSCompoundIndexes", .object(ArchiveObject("NSMutableArray", [("NS.objects", .references(
                    compound.map { names in
                        .object(ArchiveObject("NSMutableArray", [("NS.objects", .references(names.map { .string($0) }))]))
                    }
                ))]))))
            }
            if entity.isAbstract {
                fields.append(("NSIsAbstract", .inline(.bool(true))))
            }
            fields += [
                ("NSRenamingIdentifier", .string(entity.attributes["elementID"] ?? entity.name)),
                ("NSManagedObjectModel", .conditional(managedObjectModel)),
            ]
            object.fields = fields
        }

        private func fetchIndex(_ index: CoreDataModel.Element, of entity: ArchiveObject) throws -> ArchiveValue {
            let description = ArchiveObject("NSFetchIndexDescription")
            let elements = try index.children.filter { $0.name == "fetchIndexElement" }.enumerated().map { position, element in
                var fields: [(key: String, value: ArchiveValue)] = [
                    ("NSPropertyName", .string(element.attributes["property"])),
                ]
                if let expression = element.attributes["expression"] {
                    let name = "expression\(position + 1)"
                    let type = Self.attributeTypes[element.attributes["expressionType"] ?? ""]?.code ?? 0
                    fields = [("NSPropertyName", .string(name)), ("NSIndexedProperty", .object(ArchiveObject("NSExpressionDescription", [
                        ("_P", .inline(.integer(247))),
                        ("NSIsOptional", .inline(.bool(true))),
                        ("NSIsReadOnly", .inline(.bool(true))),
                        ("NSEntity", .null),
                        ("NSPropertyName", .string(name)),
                        ("NSRenamingIdentifier", .string(name)),
                        ("NSExpression", try derivation(expression)),
                        ("NSExpressionType", .inline(int32(type))),
                    ])))]
                }
                fields += [
                    ("NSFetchIndexElementType", .inline(int32(element.attributes["type"] == "RTree" ? 1 : 0))),
                    ("NSFetchIndexDescription", .conditional(description)),
                    ("NSAscending", .inline(.bool(element.attributes["order"] != "descending"))),
                ]
                return ArchiveValue.object(ArchiveObject("NSFetchIndexElementDescription", fields))
            }
            let predicate = try index.attributes["partialIndexPredicate"].map {
                try self.predicate($0)
            }
            description.fields = [
                ("NSIndexName", .string(index.attributes["name"])),
                ("NSIndexElements", .object(array(elements))),
                ("NSPartialIndexPredicate", .object(predicate)),
                ("NSEntity", .conditional(entity)),
            ]
            return .object(description)
        }

        /// `_P`: the property's flags as Core Data stores them.
        private func flags(
            _ property: CoreDataModel.Property,
            readOnly: Bool = false,
            transient: Bool,
            validated: Bool = false
        ) -> Int64 {
            var value: Int64 = 1
            if property.isOptional { value |= 2 }
            if readOnly { value |= 4 }
            if transient { value |= 8 }
            if !validated { value |= 16 | 32 }
            if property.userInfo.isEmpty { value |= 64 }
            if property.versionHashModifier == nil { value |= 128 }
            if property.isSpotlightIndexed { value |= 256 }
            if property.isStoredInTruth { value |= 512 }
            if property.isOrdered { value |= 1024 }
            if property.allowsCloudEncryption { value |= 2048 }
            return value
        }

        /// What every kind of property archives: `NSPropertyDescription`'s part.
        private func commonFields(
            _ property: CoreDataModel.Property,
            of entity: ArchiveObject,
            readOnly: Bool = false,
            transient: Bool,
            validation: (predicates: [ArchiveValue], warnings: [ArchiveValue]) = ([], [])
        ) -> [(key: String, value: ArchiveValue)] {
            let validated = !validation.predicates.isEmpty
            var fields: [(key: String, value: ArchiveValue)] = [
                ("_P", .inline(.integer(flags(property, readOnly: readOnly, transient: transient, validated: validated)))),
            ]
            if property.isOptional { fields.append(("NSIsOptional", .inline(.bool(true)))) }
            if transient { fields.append(("NSIsTransient", .inline(.bool(true)))) }
            if readOnly { fields.append(("NSIsReadOnly", .inline(.bool(true)))) }
            fields.append(("NSEntity", .conditional(entity)))
            fields.append(("NSPropertyName", .string(property.name)))
            if validated {
                fields.append(("NSValidationPredicates", .object(array(validation.predicates))))
                fields.append(("NSValidationWarnings", .object(array(validation.warnings))))
            }
            fields.append(("NSRenamingIdentifier", .string(property.renamingIdentifier)))
            if let info = userInfo(property.userInfo) { fields.append(("NSUserInfo", .object(info))) }
            if let modifier = property.versionHashModifier { fields.append(("NSVersionHashModifier", .string(modifier))) }
            if property.isSpotlightIndexed { fields.append(("NSIndexedBySpotlight", .inline(.bool(true)))) }
            if property.isStoredInTruth { fields.append(("NSIsStoredInTruth", .inline(.bool(true)))) }
            if property.allowsCloudEncryption { fields.append(("NSAllowsCloudEncryption", .inline(.bool(true)))) }
            return fields
        }

        private func array(_ items: [ArchiveValue]) -> ArchiveObject {
            ArchiveObject("NSArray", [("NS.objects", .references(items))])
        }

        private func attribute(
            _ property: CoreDataModel.Property, of entity: CoreDataModel.Entity, _ entityObject: ArchiveObject
        ) throws -> ArchiveObject {
            let typeName = property.attributeType ?? "Undefined"
            guard let type = Self.attributeTypes[typeName] else {
                throw ModelError(description: "attribute '\(property.name)' has an unknown type '\(typeName)'")
            }
            let derivation = property.derivationExpression
            var fields = commonFields(
                property, of: entityObject, readOnly: derivation != nil, transient: property.isTransient,
                validation: derivation == nil ? try validation(of: property, typeName: typeName) : ([], [])
            )
            fields += [
                ("NSAttributeType", .inline(.integer(type.code))),
                ("NSAttributeValueClassName", .string(property.valueClassName)),
                ("NSValueTransformerName", .string(property.attributes["valueTransformerName"])),
                ("NSDefaultValue", try defaultValue(of: property, typeName: typeName)),
                ("NSFlagsKey", .inline(.integer(property.attributes["allowsExternalBinaryDataStorage"] == "YES" ? 4 : 0))),
            ]
            if entity.isIndexed(property) { fields.append(("NSIsIndexed", .inline(.bool(true)))) }
            if let derivation {
                fields.append(("NSDerivationExpression", try self.derivation(derivation)))
                fields.append(("NSFilteringPredicate", .null))
                return ArchiveObject("NSDerivedAttributeDescription", fields)
            }
            if typeName == "Composite" {
                // momc 26.6 leaves the elements out: Core Data gets them from the composite's class.
                fields.append(("NSCompositeElements", .null))
                return ArchiveObject("NSCompositeAttributeDescription", fields)
            }
            return ArchiveObject("NSAttributeDescription", fields)
        }

        /// The predicates that check an attribute's limits, and the error code of each.
        func validation(
            of property: CoreDataModel.Property, typeName: String
        ) throws -> (predicates: [ArchiveValue], warnings: [ArchiveValue]) {
            var result: (predicates: [ArchiveValue], warnings: [ArchiveValue]) = ([], [])
            func add(_ left: ArchiveValue, _ limit: ArchiveNumber, type: Int64, warning: Int64) {
                result.predicates.append(.object(comparison(left, constant(limit), type: type)))
                result.warnings.append(.number(.integer(warning)))
            }
            let minimum = property.attributes["minValueString"]
            let maximum = property.attributes["maxValueString"]
            switch typeName {
            case "String":
                if let minimum { add(keyPath("length"), try number(minimum, typeName: "Integer 64"), type: 3, warning: 1670) }
                if let maximum { add(keyPath("length"), try number(maximum, typeName: "Integer 64"), type: 1, warning: 1660) }
                if let pattern = property.attributes["regularExpressionString"] {
                    result.predicates.append(.object(matches(.object(selfExpression), constant(string: pattern))))
                    result.warnings.append(.number(.integer(1680)))
                }
            case "Date":
                func time() -> ArchiveValue { keyPath(value: .freshString("timeIntervalSinceReferenceDate")) }
                if let minimum = try property.date("minDateTimeInterval") { add(time(), .double(minimum), type: 3, warning: 1640) }
                if let maximum = try property.date("maxDateTimeInterval") { add(time(), .double(maximum), type: 1, warning: 1630) }
            case let name where Self.numericTypes.contains(name):
                // Limits of Float attributes are doubles.
                let kind = name == "Float" ? "Double" : name
                if let minimum { add(.object(selfExpression), try number(minimum, typeName: kind), type: 3, warning: 1620) }
                if let maximum { add(.object(selfExpression), try number(maximum, typeName: kind), type: 1, warning: 1610) }
            default:
                break
            }
            return result
        }

        private func defaultValue(of property: CoreDataModel.Property, typeName: String) throws -> ArchiveValue {
            if typeName == "Date" {
                return try property.date("defaultDateTimeInterval").map {
                    .object(ArchiveObject("NSDate", [("NS.time", .inline(.real($0)))]))
                } ?? .null
            }
            guard let text = property.attributes["defaultValueString"] else { return .null }
            switch typeName {
            case "Integer 16", "Integer 32", "Integer 64", "Double", "Float", "Boolean":
                return .number(try number(text, typeName: typeName))
            case "Decimal":
                return .object(try decimal(text))
            case "String":
                return .string(text)
            default:
                // momc ignores default values of the other types (UUID, URI, Binary...).
                return .null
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
            var fields = commonFields(property, of: entityObject, transient: property.isTransient)
            fields += [
                ("NSDestinationEntity", .conditional(destinationObject)),
                ("NSDeleteRule", .inline(.integer(deleteRule))),
                ("NSInverseRelationship", .conditional(inverse)),
                ("_NSInverseRelationshipName", .string(inverseName)),
                ("NSMaxCount", .inline(.integer(maxCount))),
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
            var fields = commonFields(property, of: entity, readOnly: true, transient: true)
            fields.append(("_NSFetchRequestEntityName", .string(request.attributes["entity"])))
            fields.append(("NSFetchRequest", .object(try fetchRequest(request))))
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
                predicate = try self.predicate(text)
            }
            let options = FetchRequestOptions(element)
            return ArchiveObject("NSFetchRequest", [
                ("NSEntity", .conditional(entity)),
                ("NSPredicate", .object(predicate)),
                ("NSSortDescriptors", .null),
                ("NSValuesToFetch", .null),
                ("NSHasFetchRequestFlags", .inline(.bool(true))),
                ("NSFetchRequestFlags", .inline(.integer(options.flags))),
                ("NSResultType", .inline(int32(options.resultType))),
                ("NSValuesToGroupBy", .null),
                ("NSHavingPredicate", .null),
                ("NSFetchOffset", .inline(.integer(0))),
                ("NSFetchLimit", .inline(.integer(options.fetchLimit))),
                ("NSBatchSize", .inline(.integer(options.batchSize))),
                ("NSRelationshipKeyPathsForPrefetching", .null),
                ("NSAllocationType", .inline(int32(0))),
            ])
        }

        func userInfo(_ entries: [CoreDataModel.UserInfoEntry]) -> ArchiveObject? {
            entries.isEmpty ? nil : dictionary("NSDictionary", entries.sorted { $0.key < $1.key }.map { ($0.key, .string($0.value)) })
        }

        // MARK: Predicates

        func predicate(_ text: String) throws -> ArchiveObject {
            try PredicateParser(text: text, builder: self).parse()
        }

        func keyPath(_ path: String, operand: ArchiveValue? = nil, function: Bool = false) -> ArchiveValue {
            keyPath(value: .string(path), operand: operand, function: function)
        }

        func keyPath(value: ArchiveValue, operand: ArchiveValue? = nil, function: Bool = false) -> ArchiveValue {
            let specifier = ArchiveObject("NSKeyPathSpecifierExpression", [
                ("NSKeyPath", value),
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

        /// `nil` in a predicate.
        var nilConstant: ArchiveValue {
            .object(ArchiveObject("NSConstantValueExpression", [
                ("NSConstantValueClassName", .null),
                ("NSExpressionType", .inline(int32(0))),
            ]))
        }

        /// A call of one of `NSExpression`'s functions, such as `lowercase:(name)`.
        func function(_ selector: String, _ arguments: [ArchiveValue], array: String = "NSMutableArray") -> ArchiveValue {
            .object(ArchiveObject("NSFunctionExpression", [
                ("NSSelectorName", .string(selector)),
                ("NSOperand", .object(ArchiveObject("NSConstantValueExpression", [
                    ("NSConstantValueClassName", .string("_NSPredicateUtilities")),
                    ("NSExpressionType", .inline(int32(0))),
                ]))),
                ("NSArguments", .object(ArchiveObject(array, [("NS.objects", .references(arguments))]))),
                ("NSExpressionType", .inline(int32(4))),
            ]))
        }

        func matches(_ left: ArchiveValue, _ right: ArchiveValue) -> ArchiveObject {
            ArchiveObject("NSComparisonPredicate", [
                ("NSLeftExpression", left),
                ("NSRightExpression", right),
                ("NSPredicateOperator", .object(ArchiveObject("NSMatchingPredicateOperator", [
                    ("NSOperatorType", .inline(int32(6))),
                    ("NSModifier", .inline(int32(0))),
                    ("NSFlags", .inline(int32(0))),
                ]))),
            ])
        }

        /// A derived attribute's or an index's expression: `name`, `function:(name)`, `now()` or
        /// `items.@count`.
        func derivation(_ text: String) throws -> ArchiveValue {
            let text = text.trimmingCharacters(in: .whitespaces)
            func isKeyPath(_ path: Substring) -> Bool {
                !path.isEmpty && path.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
            }
            if text == "now()" { return function("now", []) }
            if text.hasSuffix(".@count"), isKeyPath(text.dropLast(7)) {
                // Foundation rewrites `@count` itself, with an immutable array.
                return function("count:", [keyPath(String(text.dropLast(7)))], array: "NSArray")
            }
            if text.hasSuffix(")"), let open = text.range(of: ":("), isKeyPath(text[..<open.lowerBound]),
               isKeyPath(text[open.upperBound...].dropLast()) {
                return function(text[..<open.lowerBound] + ":", [keyPath(String(text[open.upperBound...].dropLast()))])
            }
            guard isKeyPath(text[...]) else {
                throw ModelError(description: "xtool can't compile the expression '\(text)' yet")
            }
            return keyPath(text)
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
            "Transformable": (1800, nil), "ObjectID": (2000, "NSManagedObjectID"), "Composite": (2100, "NSDictionary"),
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
            case "NIL", "NULL": return builder.nilConstant
            case "YES", "TRUE": return builder.constant(.bool(true))
            case "NO", "FALSE": return builder.constant(.bool(false))
            default: break
            }
            if let integer = Int64(token) { return builder.constant(.longLong(integer)) }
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
}

func int32(_ value: Int64) -> PlistNode {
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
            // when there are several versions.
            let model = try bundle.model(bundle.currentVersion)
            try OptimizedModelWriter.data(for: model, compiler: self)?
                .write(to: output.appendingPathComponent("\(bundle.currentVersion).omo"))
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

/// Core Data's version hashes (`NSEntityDescription.versionHash`), as momc writes them to
/// `VersionInfo.plist`. Worked out from the bytes Core Data feeds to SHA-256 (logged with the
/// `.github/coredata-probe` lldb probe):
/// - property: SHA-256(name, [optional | transient << 1 | readOnly << 2, 0], versionHashModifier)
/// - attribute: SHA-256(property hash, Int32 type, [1 if external binary storage])
/// - derived attribute: SHA-256(derivation expression), without the rest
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
        var properties = entity.properties.map { (entity: entity.name, property: $0) }
        if let parentName = entity.parentEntity, let parent = model.entity(named: parentName) {
            sha.update(data: try hash(of: parent, in: model))
            properties += inheritedProperties(of: parent, in: model)
        }
        // Transient and fetched properties don't change the store, so they aren't hashed.
        let stored = properties
            .filter { $0.property.kind != .fetchedProperty && !$0.property.isTransient }
            .sorted { $0.property.name.utf8.lexicographicallyPrecedes($1.property.name.utf8) }
        for property in stored {
            sha.update(data: try hash(of: property.property, in: property.entity))
        }
        if let modifier = entity.attributes["versionHashModifier"], !modifier.isEmpty {
            sha.update(data: Data(modifier.utf8))
        }
        for constraint in entity.uniquenessConstraints.map({ $0.joined(separator: ".") }).sorted() {
            sha.update(data: Data(constraint.utf8))
        }
        return Data(sha.finalize())
    }

    private static func inheritedProperties(
        of entity: CoreDataModel.Entity, in model: CoreDataModel
    ) -> [(entity: String, property: CoreDataModel.Property)] {
        var properties = entity.properties.map { (entity: entity.name, property: $0) }
        if let parentName = entity.parentEntity, let parent = model.entity(named: parentName) {
            properties += inheritedProperties(of: parent, in: model)
        }
        return properties
    }

    /// How Foundation describes a derived attribute's expression.
    private static func description(ofDerivation expression: String) -> String {
        let expression = expression.trimmingCharacters(in: .whitespaces)
        return expression.hasSuffix(".@count") ? "count:(\(expression.dropLast(7)))" : expression
    }

    /// `entity` is the name of the property's entity.
    static func hash(of property: CoreDataModel.Property, in entity: String) throws -> Data {
        var sha = SHA256()
        sha.update(data: Data(property.name.utf8))
        let readOnly = property.kind == .fetchedProperty || property.derivationExpression != nil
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
            if let expression = property.derivationExpression {
                return Data(SHA256.hash(data: Data(description(ofDerivation: expression).utf8)))
            }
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
            // A relationship that is its own inverse doesn't count as having one.
            if let inverse = property.attributes["inverseName"], !inverse.isEmpty,
               !(property.destinationEntity == entity && inverse == property.name) {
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
