import Foundation

// Intents (`actions`), their parameters, summaries and results.
extension AppIntentsMetadata {
    struct Action: Sendable {
        var identifier: String
        var title: String
        /// Parameter names to the entity or enum they hold (`nil` for strings and numbers).
        var parameterTypes: [String: String?]
        var json: JSONValue
    }

    /// Conformances every intent has, which add nothing to the index.
    private static let plainIntentConformances: Set<String> = [
        "AppIntents.AppIntent", "AppIntents.PersistentlyIdentifiable", "AppIntents._SupportsAppDependencies",
    ]

    /// Values of `outputFlags` for the protocols of `perform()`'s result.
    private static let outputFlags = [
        "AppIntents.IntentResult": 0, "AppIntents.ProvidesDialog": 4, "AppIntents.ReturnsValue": 0,
    ]

    /// `primitive` type identifiers of the value types seen in Xcode's output.
    private static let primitiveTypes = ["Swift.String": 0, "Swift.Double": 7, "Foundation.URL": 11]

    /// Parameter types that can be typed in, as Xcode lists them. Xcode's own order changes
    /// from one build to the next; this is one that Xcode 26.6 wrote.
    private static let resolvableInputTypes: [String: JSONValue] = [
        "Swift.String": [primitive(0), primitive(2), ["kindValue": 0, "valueType": [
            "array": ["wrapper": ["capabilities": 3, "memberValueType": primitive(2)["valueType"] ?? .null]],
        ]]],
        "Swift.Double": [primitive(0), primitive(2), primitive(7)],
    ]

    private static func primitive(_ identifier: Int) -> JSONValue {
        ["kindValue": 0, "valueType": ["primitive": ["wrapper": ["typeIdentifier": .int(identifier)]]]]
    }

    /// Statics of an intent this understands; anything else is left out with its intent.
    private static let intentStatics: Set = ["title", "description", "openAppWhenRun", "isDiscoverable", "parameterSummary"]

    func action(_ entry: JSONValue, types: Types) throws -> Action { // swiftlint:disable:this cyclomatic_complexity
        guard let name = entry["typeName"]?.string else { throw Unsupported("an intent without a type name") }
        let identifier = try Self.identifier(of: name, "intent")
        guard let mangled = entry["mangledTypeName"] else { throw Unsupported("\(name): no mangled name") }
        let conformances = Set((entry["conformances"]?.array ?? []).compactMap(\.string))
        for conformance in conformances.sorted() where conformance.hasPrefix("AppIntents.")
            && !Self.plainIntentConformances.contains(conformance) {
            throw Unsupported("\(name) conforms to \(conformance)")
        }

        var outputFlags = 0
        var outputType: JSONValue?
        let aliases = entry["associatedTypeAliases"]?.array ?? []
        for alias in aliases where alias["typeAliasName"]?.string == "PerformResult" {
            for requirement in alias["opaqueTypeProtocolRequirements"]?.array ?? [] {
                let requirement = requirement.string ?? "?"
                guard let flag = Self.outputFlags[requirement] else {
                    throw Unsupported("\(name) returns \(requirement)")
                }
                outputFlags |= flag
            }
            for requirement in alias["opaqueTypeSameTypeRequirements"]?.array ?? [] {
                let type = requirement["substitutedTypeName"]?.string ?? "?"
                guard requirement["typeAliasName"]?.string == "AppIntents.IntentResult.Value",
                      let primitive = Self.primitiveTypes[type] else {
                    throw Unsupported("\(name) returns a \(type)")
                }
                outputType = ["primitive": ["wrapper": ["typeIdentifier": .int(primitive)]]]
            }
        }

        // Parameters are the `_name` storage of `@Parameter var name`, in declaration order.
        var parameters: [JSONValue] = []
        var parameterTypes: [String: String?] = [:]
        var statics: [String: JSONValue] = [:]
        for property in entry["properties"]?.array ?? [] {
            guard let label = property["label"]?.string else { continue }
            if property["isStatic"]?.string == "true" {
                guard Self.intentStatics.contains(label) else {
                    throw Unsupported("\(name) sets `\(label)`")
                }
                statics[label] = property
            } else if label.hasPrefix("_") {
                let (parameter, type) = try self.parameter(String(label.dropFirst()), property, intent: name, types: types)
                parameters.append(parameter)
                parameterTypes[String(label.dropFirst())] = type
            } else if label.hasPrefix("$") || property["propertyWrappers"] != nil {
                continue // the same parameter, seen through its wrapper
            } else {
                throw Unsupported("\(name) has `\(label)`, which isn't a parameter")
            }
        }

        guard let title = try literal(statics["title"], "\(name).title") else {
            throw Unsupported("\(name) has no title")
        }
        let description = try literal(statics["description"], "\(name).description")
        let openAppWhenRun = try literal(statics["openAppWhenRun"], "\(name).openAppWhenRun") == "true"
        let isDiscoverable = try literal(statics["isDiscoverable"], "\(name).isDiscoverable") != "false"

        var action: [String: JSONValue] = [
            "assistantDefinedSchemaTraits": [],
            "assistantDefinedSchemas": [],
            "authenticationPolicy": 0,
            "availabilityAnnotations": Self.anyPlatform,
            "effectiveBundleIdentifiers": [],
            "fullyQualifiedTypeName": .string(name),
            "identifier": .string(identifier),
            "isAuthPolExplicit": false,
            "isDiscoverable": .bool(isDiscoverable),
            "mangledTypeName": mangled,
            "mangledTypeNameByBundleIdentifier": [:],
            "mangledTypeNameByBundleIdentifierV2": [:],
            "mangledTypeNameV2": mangled,
            "openAppWhenRun": .bool(openAppWhenRun),
            "outputFlags": .int(outputFlags),
            "parameters": .array(parameters),
            "presentationStyle": 0,
            "requiredCapabilities": [],
            // 1 runs in the background, 2 opens the app first.
            "supportedModes": openAppWhenRun ? 2 : 1,
            "systemProtocolMetadata": [],
            "systemProtocolMetadataV2": [],
            "systemProtocols": [],
            "title": Self.localized(title),
            "typeSpecificMetadata": [],
            "visibilityMetadata": ["assistantOnly": false, "isDiscoverable": .bool(isDiscoverable)],
        ]
        if let description {
            action["descriptionMetadata"] = ["descriptionText": Self.localized(description), "searchKeywords": []]
        }
        if let outputType {
            action["outputType"] = outputType
        }
        if let summary = statics["parameterSummary"] {
            action["actionConfiguration"] = try self.summary(summary, intent: name, parameters: Set(parameterTypes.keys))
        }
        return Action(identifier: identifier, title: title, parameterTypes: parameterTypes, json: .object(action))
    }

    /// Arguments of `@Parameter(...)` that may be there as long as they keep their default.
    private static let defaultedParameterArguments: Set = [
        "requestValueDialog", "requestDisambiguationDialog", "inputOptions", "inclusiveRange",
        // Defaults that the compiler can't show as literals.
        "controlStyle", "inputConnectionBehavior", "supportedValues",
    ]

    // swiftlint:disable:next cyclomatic_complexity
    private func parameter(
        _ name: String, _ property: JSONValue, intent: String, types: Types
    ) throws -> (JSONValue, String?) {
        let what = "\(intent).\(name)"
        guard property["valueKind"]?.string == "InitCall",
              let wrapper = property["value"]?["type"]?.string,
              wrapper.hasPrefix("AppIntents.IntentParameter<"), wrapper.hasSuffix(">") else {
            throw Unsupported("\(what) isn't an @Parameter")
        }
        var valueType = String(wrapper.dropFirst("AppIntents.IntentParameter<".count).dropLast())
        let isOptional = valueType.hasPrefix("Swift.Optional<")
        if isOptional { valueType = String(valueType.dropFirst("Swift.Optional<".count).dropLast()) }

        let arguments = Self.arguments(property)
        guard let title = try literal(arguments["title"], "\(what) title") else {
            throw Unsupported("\(what) has no title")
        }
        let description = try literal(arguments["description"], "\(what) description")
        for (label, argument) in arguments.sorted(by: { $0.key < $1.key })
        where !["title", "description", "default"].contains(label) {
            let isDefault = argument["valueKind"]?.string == "Runtime"
                || (argument["valueKind"]?.string == "RawLiteral" && argument["value"]?.string == "nil")
            guard Self.defaultedParameterArguments.contains(label), isDefault else {
                throw Unsupported("\(what) sets `\(label)`")
            }
        }

        var parameter: [String: JSONValue] = [
            "capabilities": 0,
            "dynamicOptionsSupport": 0,
            "inputConnectionBehavior": 0,
            "isInput": false,
            "isOptional": .bool(isOptional),
            "name": .string(name),
            "resolvableInputTypes": [],
            "title": Self.localized(title),
            "typeSpecificMetadata": [],
        ]
        if let description {
            parameter["parameterDescription"] = Self.localized(description)
        }

        var typeName: String?
        let defaultValue = arguments["default"]
        let hasDefault = !(defaultValue == nil
            || (defaultValue?["valueKind"]?.string == "RawLiteral" && defaultValue?["value"]?.string == "nil"))
        if let primitive = Self.primitiveTypes[valueType], let resolvable = Self.resolvableInputTypes[valueType] {
            if hasDefault { throw Unsupported("\(what) has a default value") }
            parameter["valueType"] = ["primitive": ["wrapper": ["typeIdentifier": .int(primitive)]]]
            parameter["resolvableInputTypes"] = resolvable
        } else if let entity = types.entities[(try? Self.identifier(of: valueType, "")) ?? ""],
                  entity.fullName == valueType {
            if hasDefault { throw Unsupported("\(what) has a default value") }
            parameter["valueType"] = ["entity": ["wrapper": ["typeName": .string(entity.identifier)]]]
            // Its values come from the entity's query.
            parameter["dynamicOptionsSupport"] = 2
            typeName = entity.identifier
        } else if let appEnum = types.enums[(try? Self.identifier(of: valueType, "")) ?? ""],
                  appEnum.json["fullyQualifiedTypeName"]?.string == valueType {
            parameter["valueType"] = ["linkEnumeration": ["wrapper": ["identifier": .string(appEnum.identifier)]]]
            parameter["capabilities"] = 1
            if hasDefault {
                guard defaultValue?["valueKind"]?.string == "Enum",
                      let caseName = defaultValue?["value"]?["name"]?.string else {
                    throw Unsupported("\(what) has a default value that isn't a case")
                }
                parameter["typeSpecificMetadata"] = [
                    "LNValueTypeSpecificMetadataKeyDefaultValue", ["string": ["wrapper": .string(caseName)]],
                ]
            }
            typeName = appEnum.identifier
        } else {
            throw Unsupported("\(what) is a \(valueType), which isn't indexed yet")
        }
        return (.object(parameter), typeName)
    }

    /// `parameterSummary` written as `Summary("… \(\.$a) …") { \.$b }`.
    private func summary(_ property: JSONValue, intent: String, parameters: Set<String>) throws -> JSONValue {
        let what = "\(intent).parameterSummary"
        guard property["valueKind"]?.string == "InitCall",
              property["value"]?["type"]?.string?.hasPrefix("AppIntents.IntentParameterSummary<") == true else {
            throw Unsupported("\(what) isn't a plain Summary(...)")
        }
        var format = ""
        var used: [String] = []
        var others: [String] = []
        for argument in property["value"]?["arguments"]?.array ?? [] {
            switch (argument["label"]?.string, argument["valueKind"]?.string) {
            case ("", "InterpolatedStringLiteral"):
                for segment in argument["value"]?["segments"]?.array ?? [] {
                    if segment["valueKind"]?.string == "RawLiteral" {
                        format += segment["value"]?.string ?? ""
                    } else {
                        let name = try parameterName(segment, of: parameters, what)
                        format += "${\(name)}"
                        used.append(name)
                    }
                }
            case ("", "RawLiteral"):
                format += argument["value"]?.string ?? ""
            case ("table", _):
                if try literal(argument, "\(what) table") != nil {
                    throw Unsupported("\(what) uses a strings table")
                }
            case ("", "Builder"):
                for member in argument["value"]?["members"]?.array ?? [] {
                    guard member["kind"]?.string == "buildExpression", let element = member["element"] else {
                        throw Unsupported("\(what) has a block that isn't a list of parameters")
                    }
                    others.append(try parameterName(element, of: parameters, what))
                }
            default:
                throw Unsupported("\(what) has an argument that isn't indexed yet")
            }
        }
        return ["actionSummary": ["wrapper": [
            "otherParameterIdentifiers": .array(others.map(JSONValue.string)),
            "summaryString": [
                "formatString": .string(format),
                "parameterIdentifiers": .array(used.map(JSONValue.string)),
            ],
        ]]]
    }

    /// `\.$name` → `name`.
    func parameterName(_ value: JSONValue, of parameters: Set<String>, _ what: String) throws -> String {
        guard value["valueKind"]?.string == "KeyPath",
              let path = value["value"]?["path"]?.string, path.hasPrefix("$"),
              parameters.contains(String(path.dropFirst())) else {
            throw Unsupported("\(what) interpolates something other than a parameter")
        }
        return String(path.dropFirst())
    }
}
