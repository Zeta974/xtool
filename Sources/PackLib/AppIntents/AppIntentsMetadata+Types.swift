import Foundation

// App entities, their queries and App enums.
extension AppIntentsMetadata {
    struct Entity: Sendable {
        var identifier: String
        var fullName: String
        var defaultQueryIdentifier: String
        /// `typeDisplayRepresentation`'s name, a localization key.
        var displayName: String
        var json: JSONValue
    }

    struct AppEnum: Sendable {
        var identifier: String
        /// Cases, in the order of `caseDisplayRepresentations`, and their titles (keys).
        var cases: [(name: String, title: String)]
        var json: JSONValue
    }

    /// The entities and enums of the module, by identifier.
    struct Types: Sendable {
        var entities: [String: Entity] = [:]
        var enums: [String: AppEnum] = [:]

        mutating func addEntity(_ entry: JSONValue, conformances: Set<String>) throws {
            let fullName = entry["typeName"]?.string ?? "?"
            let identifier = try AppIntentsMetadata.identifier(of: fullName, "entity")
            if conformances.contains("AppIntents.TransientEntity") {
                throw Unsupported("\(fullName): transient entities aren't indexed yet")
            }
            let properties = AppIntentsMetadata.properties(entry)
            if let property = entry["properties"]?.array?.first(where: { $0["propertyWrappers"] != nil }) {
                throw Unsupported("\(fullName).\(property["label"]?.string ?? "?"): entity properties aren't indexed yet")
            }
            let (name, numericFormat) = try AppIntentsMetadata.typeDisplayName(properties, fullName)
            guard let query = properties["defaultQuery"], query["valueKind"]?.string == "InitCall",
                  let queryType = query["value"]?["type"]?.string else {
                throw Unsupported("\(fullName).defaultQuery isn't an initializer call")
            }
            let json: JSONValue = [
                "assistantDefinedSchemas": [],
                "availabilityAnnotations": AppIntentsMetadata.anyPlatform,
                "defaultQueryIdentifier": .string(queryType),
                "displayTypeName": AppIntentsMetadata.localized(name),
                "effectiveBundleIdentifiers": [],
                "fullyQualifiedTypeName": .string(fullName),
                "mangledTypeName": entry["mangledTypeName"] ?? .null,
                "mangledTypeNameByBundleIdentifier": [:],
                "numericFormatTypeName": AppIntentsMetadata.localized(numericFormat),
                "properties": [],
                "requiredCapabilities": [],
                "systemProtocolMetadata": [],
                "systemProtocolMetadataV2": [],
                "transient": false,
                "typeName": .string(identifier),
                "visibilityMetadata": AppIntentsMetadata.visible,
            ]
            entities[identifier] = Entity(
                identifier: identifier, fullName: fullName, defaultQueryIdentifier: queryType,
                displayName: name, json: json
            )
        }

        mutating func addEnum(_ entry: JSONValue) throws {
            let fullName = entry["typeName"]?.string ?? "?"
            let identifier = try AppIntentsMetadata.identifier(of: fullName, "enum")
            let properties = AppIntentsMetadata.properties(entry)
            let (name, numericFormat) = try AppIntentsMetadata.typeDisplayName(properties, fullName)
            guard let representations = properties["caseDisplayRepresentations"],
                  representations["valueKind"]?.string == "Dictionary",
                  let pairs = representations["value"]?.array else {
                throw Unsupported("\(fullName).caseDisplayRepresentations isn't a dictionary literal")
            }
            var cases: [(name: String, title: String)] = []
            for pair in pairs {
                guard pair["key"]?["valueKind"]?.string == "Enum",
                      let caseName = pair["key"]?["value"]?["name"]?.string else {
                    throw Unsupported("\(fullName).caseDisplayRepresentations has a key that isn't a case")
                }
                cases.append((caseName, try AppIntentsMetadata.displayTitle(pair["value"], "\(fullName).\(caseName)")))
            }
            let json: JSONValue = [
                "assistantDefinedSchemas": [],
                "availabilityAnnotations": AppIntentsMetadata.anyPlatform,
                "cases": .array(cases.map { item in
                    [
                        "displayRepresentation": ["title": AppIntentsMetadata.localized(item.title)],
                        "identifier": .string(item.name),
                    ]
                }),
                "displayTypeName": AppIntentsMetadata.localized(name),
                "effectiveBundleIdentifiers": [],
                "fullyQualifiedTypeName": .string(fullName),
                "identifier": .string(identifier),
                "isSystem": false,
                "mangledTypeName": entry["mangledTypeName"] ?? .null,
                "mangledTypeNameByBundleIdentifier": [:],
                "numericFormatTypeName": AppIntentsMetadata.localized(numericFormat),
                "visibilityMetadata": AppIntentsMetadata.visible,
            ]
            enums[identifier] = AppEnum(identifier: identifier, cases: cases, json: json)
        }
    }

    /// `typeDisplayRepresentation`'s name and numeric format (the name when not given).
    static func typeDisplayName(_ properties: [String: JSONValue], _ fullName: String) throws -> (String, String) {
        guard let representation = properties["typeDisplayRepresentation"] else {
            throw Unsupported("\(fullName) has no typeDisplayRepresentation")
        }
        if representation["valueKind"]?.string == "RawLiteral", let name = representation["value"]?.string {
            return (name, name)
        }
        let arguments = Self.arguments(representation)
        guard representation["valueKind"]?.string == "InitCall",
              arguments["name"]?["valueKind"]?.string == "RawLiteral",
              let name = arguments["name"]?["value"]?.string else {
            throw Unsupported("\(fullName).typeDisplayRepresentation isn't a literal name")
        }
        let numericFormat = arguments["numericFormat"]
        if let numericFormat, !(numericFormat["valueKind"]?.string == "RawLiteral" && numericFormat["value"]?.string == "nil") {
            throw Unsupported("\(fullName).typeDisplayRepresentation sets numericFormat")
        }
        return (name, name)
    }

    /// The title of a `DisplayRepresentation` given as a literal or with only a title.
    static func displayTitle(_ value: JSONValue?, _ what: String) throws -> String {
        if value?["valueKind"]?.string == "RawLiteral", let title = value?["value"]?.string {
            return title
        }
        let arguments = Self.arguments(value)
        guard value?["valueKind"]?.string == "InitCall",
              arguments["title"]?["valueKind"]?.string == "RawLiteral",
              let title = arguments["title"]?["value"]?.string else {
            throw Unsupported("\(what): display representation isn't a literal title")
        }
        for (label, argument) in arguments where label != "title"
            && !(argument["valueKind"]?.string == "RawLiteral" && argument["value"]?.string == "nil") {
            throw Unsupported("\(what): display representation sets \(label)")
        }
        return title
    }

    /// The `capabilities` bits of an `EntityStringQuery`: 6 up to Xcode 26.3, 70 in 26.6
    /// (where between the two the extra bit appeared isn't known: 26.4 and later get 70).
    var stringQueryCapabilities: Int {
        let digits = context.toolsVersion.prefix { $0.isNumber }
        let letter = context.toolsVersion.dropFirst(digits.count).first ?? "A"
        let major = Int(digits) ?? 0
        return major > 17 || (major == 17 && letter >= "D") ? 70 : 6
    }

    func query(_ entry: JSONValue, types: Types) throws -> (String, JSONValue) {
        let fullName = entry["typeName"]?.string ?? "?"
        let identifier = try Self.identifier(of: fullName, "query")
        let conformances = Set((entry["conformances"]?.array ?? []).compactMap(\.string))
        let known: Set = [
            "AppIntents.EntityStringQuery", "AppIntents.EntityQuery", "AppIntents.DynamicOptionsProvider",
            "AppIntents.PersistentlyIdentifiable", "AppIntents._SupportsAppDependencies",
        ]
        guard conformances.contains("AppIntents.EntityStringQuery") else {
            throw Unsupported("\(fullName): only EntityStringQuery is indexed yet")
        }
        if let other = conformances.filter({ $0.hasPrefix("AppIntents.") && !known.contains($0) }).min() {
            throw Unsupported("\(fullName) conforms to \(other)")
        }
        if let property = entry["properties"]?.array?.first {
            throw Unsupported("\(fullName) has `\(property["label"]?.string ?? "?")` (query parameters aren't indexed yet)")
        }
        let entityType = (entry["associatedTypeAliases"]?.array ?? [])
            .first { $0["typeAliasName"]?.string == "Entity" }?["substitutedTypeName"]?.string
        guard let entityType, let entity = types.entities[try Self.identifier(of: entityType, "entity")] else {
            throw Unsupported("\(fullName): its entity isn't indexed")
        }
        let json: JSONValue = [
            "availabilityAnnotations": Self.anyPlatform,
            "capabilities": .int(stringQueryCapabilities),
            "defaultQueryForEntity": .bool(entity.defaultQueryIdentifier == fullName),
            "effectiveBundleIdentifiers": [],
            "entityType": .string(entity.identifier),
            "fullyQualifiedIdentifier": .string(fullName),
            "identifier": .string(identifier),
            "mangledTypeName": entry["mangledTypeName"] ?? .null,
            "mangledTypeNameByBundleIdentifier": [:],
            "parameters": [],
            "queryType": .string(identifier),
            "resultValueType": ["entity": ["wrapper": ["typeName": .string(entity.identifier)]]],
            "sortingOptions": [],
            "visibilityMetadata": Self.visible,
        ]
        return (identifier, json)
    }
}
