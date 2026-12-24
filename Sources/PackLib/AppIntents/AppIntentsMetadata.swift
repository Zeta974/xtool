import Foundation

/// Writes an app's `Metadata.appintents`, the index iOS reads to list its App Intents and
/// App Shortcuts, as Xcode's `appintentsmetadataprocessor` and
/// `appintentsnltrainingprocessor` do after linking.
///
/// Xcode's processors are closed and only run on macOS, but their input is the compiler's
/// `.swiftconstvalues` (the compile-time values of types conforming to
/// ``constValueProtocols``), which any Swift compiler writes. This turns those into:
///
/// - `extract.actionsdata`: intents, their parameters and summaries, entities, queries,
///   enums and App Shortcuts, compact JSON with sorted keys;
/// - `version.json`: the format version and the Xcode build that wrote it;
/// - `root.ssu.yaml`: the App Shortcut phrases for Siri, in every language they're
///   translated to.
///
/// Checked against Xcode 26.3 and 26.6 with fixtures/AppIntentsProbe and
/// fixtures/ConvoyIntentsProbe of xtool-android-port. Where Xcode itself differs from one
/// build to the next (the order of `resolvableInputTypes`, of languages and of parameter
/// variables in `root.ssu.yaml`), a fixed order is used. Not written yet, so Siri has no
/// compiled phrases: `nlu/` (`<lang>.lproj/nlu.appintents` when localized), a compressed
/// FlatBuffer built from `root.ssu.yaml` and lists that ship with Xcode. Whatever isn't
/// understood is reported in ``Result/unsupported`` and left out of the index.
struct AppIntentsMetadata: Sendable {
    /// Protocols whose conformances the compiler records, as Xcode passes them
    /// (`SWIFT_EMIT_CONST_VALUE_PROTOCOLS`, App Intents and ExtensionKit).
    static let constValueProtocols = [
        "AnyResolverProviding", "AppEntity", "AppEnum", "AppExtension", "AppIntent", "AppIntentsPackage",
        "AppShortcutProviding", "AppShortcutsProvider", "DynamicOptionsProvider", "EntityQuery",
        "ExtensionPointDefining", "IntentValueQuery", "Resolver", "TransientEntity",
        "_AssistantIntentsProvider", "_GenerativeFunctionExtractable", "_IntentValueRepresentable",
    ]

    /// The protocol list file the compiler reads (`-const-gather-protocols-file`).
    static var constValueProtocolsFile: Data {
        Data(JSONValue.array(constValueProtocols.map(JSONValue.string)).serialized().utf8)
    }

    struct Context: Sendable {
        var bundleIdentifier: String
        /// The name Siri listens for (`CFBundleDisplayName`, else `CFBundleName`).
        var applicationName: String
        /// The language of the phrases in the code (`CFBundleDevelopmentRegion`).
        var developmentLanguage: String
        /// Build of the Xcode being matched (`DTXcodeBuild`, e.g. 17F113).
        var toolsVersion: String
        /// Translations of the phrases and names, by language.
        var localizations: [String: Localization] = [:]
    }

    /// One language's strings, as compiled into the bundle's `<lang>.lproj`.
    struct Localization: Sendable {
        /// `AppShortcuts.strings`: phrase templates (`Start ${trip} in ${applicationName}`).
        var shortcutPhrases: [String: String] = [:]
        /// `Localizable.strings`: titles and display names.
        var strings: [String: String] = [:]
        /// The app's name in that language (`InfoPlist.strings`), if it has its own.
        var applicationName: String?
    }

    struct Result: Sendable {
        /// Paths inside `Metadata.appintents` and their contents.
        var files: [String: Data]
        var actions: [String]
        /// What the index leaves out, one line each.
        var unsupported: [String]
    }

    var context: Context

    /// Builds the index from the entries of the module's `.swiftconstvalues` files; `nil`
    /// when the module has no App Intents, as Xcode then writes no `Metadata.appintents`.
    func generate(entries: [JSONValue]) -> Result? { // swiftlint:disable:this cyclomatic_complexity function_body_length
        let relevant = entries.filter { entry in
            (entry["conformances"]?.array ?? []).contains { $0.string?.hasPrefix("AppIntents.") == true }
        }.map(Self.uniformNils)
        guard !relevant.isEmpty else { return nil }

        var unsupported: [String] = []
        func attempt(_ name: String, _ body: () throws -> Void) {
            do {
                try body()
            } catch let error as Unsupported {
                unsupported.append(error.message)
            } catch {
                unsupported.append("\(name): \(error)")
            }
        }

        // Entities and enums first: intents' parameters refer to them.
        var types = Types()
        var intents: [JSONValue] = []
        var queries: [JSONValue] = []
        var providers: [JSONValue] = []
        for entry in relevant {
            let name = entry["typeName"]?.string ?? "?"
            let conformances = Set((entry["conformances"]?.array ?? []).compactMap(\.string))
            attempt(name) {
                if conformances.contains("AppIntents.AppIntent") {
                    intents.append(entry)
                } else if conformances.contains("AppIntents.AppShortcutsProvider") {
                    providers.append(entry)
                } else if conformances.contains("AppIntents.AppEntity") {
                    try types.addEntity(entry, conformances: conformances)
                } else if conformances.contains("AppIntents.AppEnum") {
                    try types.addEnum(entry)
                } else if conformances.contains("AppIntents.EntityQuery") {
                    queries.append(entry)
                } else {
                    let kinds = conformances.filter { $0.hasPrefix("AppIntents.") }.sorted()
                    throw Unsupported("\(name) (\(kinds.joined(separator: ", ")))")
                }
            }
        }

        var queryIndex: [String: JSONValue] = [:]
        var indexedQueries: Set<String> = []
        for entry in queries {
            attempt(entry["typeName"]?.string ?? "?") {
                let (identifier, query) = try self.query(entry, types: types)
                queryIndex[identifier] = query
                indexedQueries.insert(entry["typeName"]?.string ?? "?")
            }
        }
        for (name, entity) in types.entities.sorted(by: { $0.key < $1.key })
        where !indexedQueries.contains(entity.defaultQueryIdentifier) {
            // Shortcuts can't pick an entity without a query it can run.
            unsupported.append("\(entity.fullName): its default query isn't indexed")
            types.entities[name] = nil
        }

        var actions: [String: Action] = [:]
        for entry in intents {
            attempt(entry["typeName"]?.string ?? "?") {
                let action = try self.action(entry, types: types)
                actions[action.identifier] = action
            }
        }

        var shortcuts: [Shortcut] = []
        if providers.count > 1 {
            unsupported.append("more than one AppShortcutsProvider, using the first")
        }
        if let provider = providers.first {
            attempt(provider["typeName"]?.string ?? "?") {
                // One unsupported App Shortcut leaves out only itself, not the others.
                let (parsed, skipped) = try self.shortcuts(provider, actions: actions)
                unsupported += skipped
                shortcuts = parsed
            }
        }

        var root: [String: JSONValue] = [
            "actions": .object(actions.mapValues(\.json)),
            "assistantEntities": [],
            "assistantIntentNegativePhrases": [],
            "assistantIntents": [],
            "autoShortcuts": .array(shortcuts.map(\.json)),
            "entities": .object(types.entities.mapValues(\.json)),
            "enums": .array(types.enums.keys.sorted().compactMap { types.enums[$0]?.json }),
            "generator": ["name": "xcode-tools", "version": .string(context.toolsVersion)],
            "negativePhrases": [],
            "queries": .object(queryIndex),
            "shortcutTileColor": 14,
            "version": 1,
        ]
        if let provider = providers.first, let mangled = provider["mangledTypeName"] {
            root["autoShortcutProviderMangledName"] = mangled
        }

        var files: [String: Data] = [
            "extract.actionsdata": Data(JSONValue.object(root).serialized().utf8),
            // Written by Foundation's pretty printer on macOS: sorted, " : ", no final newline.
            "version.json": Data(
                "{\n  \"toolsVersion\" : \"\(context.toolsVersion)\",\n  \"version\" : \"3.0\"\n}".utf8
            ),
        ]
        if !shortcuts.isEmpty {
            do {
                files["root.ssu.yaml"] = Data(try ssuYAML(shortcuts: shortcuts, actions: actions, types: types).utf8)
            } catch {
                unsupported.append("root.ssu.yaml: \(error)")
            }
        }
        return Result(files: files, actions: actions.keys.sorted(), unsupported: unsupported)
    }

    // MARK: - Helpers

    /// Swift 6.4 writes `nil` as `"valueKind": "NilLiteral"`, without a value; Xcode 26's
    /// compiler writes a `RawLiteral` with the value `nil`. Turns the first into the second.
    private static func uniformNils(_ value: JSONValue) -> JSONValue {
        switch value {
        case .object(var object):
            object = object.mapValues(uniformNils)
            if object["valueKind"]?.string == "NilLiteral" {
                object["valueKind"] = "RawLiteral"
                object["value"] = "nil"
            }
            return .object(object)
        case .array(let values):
            return .array(values.map(uniformNils))
        default:
            return value
        }
    }

    /// The string of a property or argument set to a literal (`"Say Hello"`, `true`); `nil`
    /// when unset or set to `nil`.
    func literal(_ value: JSONValue?, _ what: String) throws -> String? {
        guard let value else { return nil }
        guard value["valueKind"]?.string == "RawLiteral", let string = value["value"]?.string else {
            throw Unsupported("\(what) isn't a literal (\(value["valueKind"]?.string ?? "?"))")
        }
        // An optional argument left out, or set to nil.
        if string == "nil", value["type"]?.string?.hasPrefix("Swift.Optional<") == true { return nil }
        return string
    }

    static let anyPlatform: JSONValue = ["LNPlatformNameWildcard": ["introducedVersion": "*"]]

    static let visible: JSONValue = ["assistantOnly": false, "isDiscoverable": true]

    static func localized(_ key: String) -> JSONValue {
        ["alternatives": [], "key": .string(key)]
    }

    /// `Module.Name` → `Name`. Nested types aren't handled.
    static func identifier(of typeName: String, _ what: String) throws -> String {
        let parts = typeName.split(separator: ".")
        guard parts.count == 2 else { throw Unsupported("\(what) \(typeName): nested types aren't indexed") }
        return String(parts[1])
    }

    /// The properties of an entry, by label.
    static func properties(_ entry: JSONValue) -> [String: JSONValue] {
        var properties: [String: JSONValue] = [:]
        for property in entry["properties"]?.array ?? [] {
            if let label = property["label"]?.string { properties[label] = property }
        }
        return properties
    }

    /// The arguments of an initializer call, by label.
    static func arguments(_ call: JSONValue?) -> [String: JSONValue] {
        var arguments: [String: JSONValue] = [:]
        for argument in call?["value"]?["arguments"]?.array ?? [] {
            arguments[argument["label"]?.string ?? ""] = argument
        }
        return arguments
    }
}

struct Unsupported: Error {
    var message: String
    init(_ message: String) { self.message = message }
}
