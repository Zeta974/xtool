import Foundation
import Yams

/// Writes an app's `Metadata.appintents`, the index iOS reads to list its App Intents and
/// App Shortcuts, as Xcode's `appintentsmetadataprocessor` and
/// `appintentsnltrainingprocessor` do after linking.
///
/// Xcode's processors are closed and only run on macOS, but their input is the compiler's
/// `.swiftconstvalues` (the compile-time values of types conforming to
/// ``constValueProtocols``), which any Swift compiler writes. This turns those into:
///
/// - `extract.actionsdata`: intents and App Shortcuts, compact JSON with sorted keys;
/// - `version.json`: the format version and the Xcode build that wrote it;
/// - `root.ssu.yaml`: the App Shortcut phrases for Siri.
///
/// Matched byte for byte against Xcode 26.6 for intents without parameters. Not written yet,
/// so Siri has no compiled phrases: `nlu/` (`<lang>.lproj/nlu.appintents` when
/// localized), a compressed FlatBuffer built from `root.ssu.yaml` and lists that ship
/// with Xcode. Anything else (parameters, entities, queries, enums, system protocols,
/// localized phrases) is reported in ``Result/unsupported`` and left out of the index.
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
    }

    struct Result: Sendable {
        /// Paths inside `Metadata.appintents` and their contents.
        var files: [String: Data]
        var actions: [String]
        /// What the index leaves out, one line each.
        var unsupported: [String]
    }

    var context: Context

    /// Conformances every intent has, which add nothing to the index.
    private static let plainIntentConformances: Set<String> = [
        "AppIntents.AppIntent", "AppIntents.PersistentlyIdentifiable", "AppIntents._SupportsAppDependencies",
    ]

    /// Values of `outputFlags` for the protocols of `perform()`'s result.
    private static let outputFlags = ["AppIntents.IntentResult": 0, "AppIntents.ProvidesDialog": 4]

    /// Builds the index from the entries of the module's `.swiftconstvalues` files; `nil`
    /// when the module has no App Intents, as Xcode then writes no `Metadata.appintents`.
    func generate(entries: [JSONValue]) -> Result? { // swiftlint:disable:this cyclomatic_complexity
        let relevant = entries.filter { entry in
            (entry["conformances"]?.array ?? []).contains { $0.string?.hasPrefix("AppIntents.") == true }
        }
        guard !relevant.isEmpty else { return nil }

        var unsupported: [String] = []
        var actions: [String: JSONValue] = [:]
        var titles: [String: String] = [:]
        var providers: [JSONValue] = []
        for entry in relevant {
            let name = entry["typeName"]?.string ?? "?"
            let conformances = Set((entry["conformances"]?.array ?? []).compactMap(\.string))
            do {
                if conformances.contains("AppIntents.AppIntent") {
                    let (identifier, action, title) = try self.action(entry, conformances: conformances)
                    actions[identifier] = action
                    titles[identifier] = title
                } else if conformances.contains("AppIntents.AppShortcutsProvider") {
                    providers.append(entry)
                } else {
                    let kinds = conformances.filter { $0.hasPrefix("AppIntents.") }.sorted()
                    throw Unsupported("\(name) (\(kinds.joined(separator: ", ")))")
                }
            } catch let error as Unsupported {
                unsupported.append(error.message)
            } catch {
                unsupported.append("\(name): \(error)")
            }
        }

        var shortcuts: [Shortcut] = []
        if providers.count > 1 {
            unsupported.append("more than one AppShortcutsProvider, using the first")
        }
        if let provider = providers.first {
            do {
                // One unsupported App Shortcut leaves out only itself, not the others.
                let (parsed, skipped) = try self.shortcuts(provider)
                unsupported += skipped
                for shortcut in parsed {
                    if actions[shortcut.action] == nil {
                        unsupported.append("App Shortcut for \(shortcut.action), whose intent is left out")
                    } else {
                        shortcuts.append(shortcut)
                    }
                }
            } catch let error as Unsupported {
                unsupported.append(error.message)
            } catch {
                unsupported.append("\(provider["typeName"]?.string ?? "?"): \(error)")
            }
        }

        var root: [String: JSONValue] = [
            "actions": .object(actions),
            "assistantEntities": [],
            "assistantIntentNegativePhrases": [],
            "assistantIntents": [],
            "autoShortcuts": .array(shortcuts.map(\.json)),
            "entities": [:],
            "enums": [],
            "generator": ["name": "xcode-tools", "version": .string(context.toolsVersion)],
            "negativePhrases": [],
            "queries": [:],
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
                files["root.ssu.yaml"] = Data(try ssuYAML(shortcuts: shortcuts, titles: titles).utf8)
            } catch {
                unsupported.append("root.ssu.yaml: \(error)")
            }
        }
        return Result(files: files, actions: actions.keys.sorted(), unsupported: unsupported)
    }

    // MARK: - Intents

    private func action( // swiftlint:disable:this cyclomatic_complexity
        _ entry: JSONValue,
        conformances: Set<String>
    ) throws -> (identifier: String, action: JSONValue, title: String) {
        guard let name = entry["typeName"]?.string else { throw Unsupported("an intent without a type name") }
        let parts = name.split(separator: ".")
        guard parts.count == 2 else { throw Unsupported("\(name): nested intent types") }
        let identifier = String(parts[1])
        guard let mangled = entry["mangledTypeName"] else { throw Unsupported("\(name): no mangled name") }

        for conformance in conformances.sorted() where conformance.hasPrefix("AppIntents.")
            && !Self.plainIntentConformances.contains(conformance) {
            throw Unsupported("\(name) conforms to \(conformance)")
        }
        var outputFlags = 0
        let aliases = entry["associatedTypeAliases"]?.array ?? []
        for alias in aliases where alias["typeAliasName"]?.string == "PerformResult" {
            for requirement in alias["opaqueTypeProtocolRequirements"]?.array ?? [] {
                let requirement = requirement.string ?? "?"
                guard let flag = Self.outputFlags[requirement] else {
                    throw Unsupported("\(name) returns \(requirement)")
                }
                outputFlags |= flag
            }
            if alias["opaqueTypeSameTypeRequirements"]?.array?.isEmpty == false {
                throw Unsupported("\(name) returns a value")
            }
        }

        var properties: [String: JSONValue] = [:]
        for property in entry["properties"]?.array ?? [] {
            guard let label = property["label"]?.string else { continue }
            properties[label] = property
        }
        let known: Set = ["title", "description", "openAppWhenRun", "isDiscoverable"]
        if let other = properties.keys.sorted().first(where: { !known.contains($0) }) {
            throw Unsupported("\(name) has `\(other)` (parameters and other options aren't indexed yet)")
        }

        guard let title = try literal(properties["title"], "\(name).title") else {
            throw Unsupported("\(name) has no title")
        }
        let description = try literal(properties["description"], "\(name).description")
        let openAppWhenRun = try literal(properties["openAppWhenRun"], "\(name).openAppWhenRun")
        let isDiscoverable = try literal(properties["isDiscoverable"], "\(name).isDiscoverable") != "false"
        if openAppWhenRun == "true" {
            // Seen only in MicYou's index so far (supportedModes 2); not checked against Xcode.
            throw Unsupported("\(name) sets openAppWhenRun")
        }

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
            "openAppWhenRun": false,
            "outputFlags": .int(outputFlags),
            "parameters": [],
            "presentationStyle": 0,
            "requiredCapabilities": [],
            "supportedModes": 1,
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
        return (identifier, .object(action), title)
    }

    /// The string of a property set to a literal (`"Say Hello"`, `true`), `nil` when unset.
    private func literal(_ property: JSONValue?, _ what: String) throws -> String? {
        guard let property else { return nil }
        guard property["valueKind"]?.string == "RawLiteral", let value = property["value"]?.string else {
            throw Unsupported("\(what) isn't a literal (\(property["valueKind"]?.string ?? "?"))")
        }
        return value
    }

    private static let anyPlatform: JSONValue = ["LNPlatformNameWildcard": ["introducedVersion": "*"]]

    private static func localized(_ key: String) -> JSONValue {
        ["alternatives": [], "key": .string(key)]
    }

    // MARK: - App Shortcuts

    private struct Shortcut {
        var action: String
        /// Phrases with `${applicationName}` where the code has `\(.applicationName)`.
        var phrases: [String]
        var shortTitle: String?
        var systemImageName: String?

        var json: JSONValue {
            var json: [String: JSONValue] = [
                "actionIdentifier": .string(action),
                "availabilityAnnotations": AppIntentsMetadata.anyPlatform,
                "phraseTemplates": .array(phrases.map(AppIntentsMetadata.localized)),
            ]
            if let shortTitle { json["shortTitle"] = AppIntentsMetadata.localized(shortTitle) }
            if let systemImageName { json["systemImageName"] = .string(systemImageName) }
            return .object(json)
        }
    }

    /// The provider's App Shortcuts, and why each one that can't be indexed was left out.
    /// Throws only when the provider itself can't be read.
    private func shortcuts(_ provider: JSONValue) throws -> (shortcuts: [Shortcut], unsupported: [String]) {
        let name = provider["typeName"]?.string ?? "?"
        let properties = provider["properties"]?.array ?? []
        guard let builder = properties.first(where: { $0["label"]?.string == "appShortcuts" }),
              builder["valueKind"]?.string == "Builder" else {
            throw Unsupported("\(name).appShortcuts isn't a result builder")
        }
        if let other = properties.compactMap({ $0["label"]?.string }).first(where: { $0 != "appShortcuts" }) {
            throw Unsupported("\(name) sets `\(other)`")
        }
        var shortcuts: [Shortcut] = []
        var unsupported: [String] = []
        for member in builder["value"]?["members"]?.array ?? [] {
            do {
                shortcuts.append(try shortcut(member, provider: name))
            } catch let error as Unsupported {
                unsupported.append(error.message)
            }
        }
        return (shortcuts, unsupported)
    }

    private func shortcut(_ member: JSONValue, provider name: String) throws -> Shortcut {
        guard member["kind"]?.string == "buildExpression",
              let element = member["element"], element["valueKind"]?.string == "InitCall",
              element["value"]?["type"]?.string == "AppIntents.AppShortcut" else {
            throw Unsupported("\(name).appShortcuts has something other than AppShortcut(...)")
        }
        var arguments: [String: JSONValue] = [:]
        for argument in element["value"]?["arguments"]?.array ?? [] {
            arguments[argument["label"]?.string ?? ""] = argument
        }
        guard let intentType = arguments["intent"]?["type"]?.string else {
            throw Unsupported("\(name): an App Shortcut without an intent")
        }
        let action = String(intentType.split(separator: ".").last ?? "")
        let known: Set = ["intent", "phrases", "shortTitle", "systemImageName"]
        if let other = arguments.keys.sorted().first(where: { !known.contains($0) }) {
            throw Unsupported("App Shortcut for \(action) sets `\(other)`")
        }
        guard let phrases = arguments["phrases"]?["value"]?.array else {
            throw Unsupported("App Shortcut for \(action): phrases aren't an array literal")
        }
        return Shortcut(
            action: action,
            phrases: try phrases.map { try phrase($0, action: action) },
            shortTitle: try literal(arguments["shortTitle"], "shortTitle of \(action)"),
            systemImageName: try literal(arguments["systemImageName"], "systemImageName of \(action)")
        )
    }

    private func phrase(_ value: JSONValue, action: String) throws -> String {
        switch value["valueKind"]?.string {
        case "RawLiteral":
            return value["value"]?.string ?? ""
        case "InterpolatedStringLiteral":
            return try (value["value"]?["segments"]?.array ?? []).map { segment in
                switch segment["valueKind"]?.string {
                case "RawLiteral":
                    return segment["value"]?.string ?? ""
                case "Enum" where segment["value"]?["name"]?.string == "applicationName":
                    return "${applicationName}"
                default:
                    throw Unsupported("a phrase of \(action) interpolates a parameter")
                }
            }.joined()
        default:
            throw Unsupported("a phrase of \(action) isn't a string literal")
        }
    }

    // MARK: - Siri phrases (root.ssu.yaml)

    /// The Siri phrases in the layout of Xcode's `appintentsnltrainingprocessor`, which
    /// writes them with libyaml's emitter (block style, indentless sequences, quoting only
    /// what needs it), as Yams does here. Keys keep Xcode's order, typo included.
    private func ssuYAML(shortcuts: [Shortcut], titles: [String: String]) throws -> String {
        let locale = Node(context.developmentLanguage)
        func map(_ pairs: [(String, Node)]) -> Node {
            .mapping(Node.Mapping(pairs.map { (Node($0.0), $0.1) }))
        }
        func training(_ utterances: [String]) -> Node {
            map([("training", [map([("locale", locale), ("utterances", Node(utterances.map { Node($0) }))])])])
        }
        func expansion(_ name: String, _ synonyms: Node) -> Node {
            map([
                ("name", Node(name)),
                ("type", "ssu/expansion"),
                ("definitions", [map([("locale", locale), ("synomyms", synonyms)])]),
            ])
        }

        var intents: [Node] = shortcuts.enumerated().map { index, shortcut in
            map([
                ("metadata", map([
                    ("name", Node("\(shortcut.action)_\(index)")),
                    ("title", Node(titles[shortcut.action] ?? shortcut.action)),
                ])),
                ("corpuses", training(shortcut.phrases.map {
                    "{${+prefix} }" + $0.replacingOccurrences(of: "${applicationName}", with: "${+applicationName}")
                })),
            ])
        }
        intents.append(map([
            ("metadata", map([("name", "+negative")])),
            ("corpuses", training(["{${+prefix} }${+standardAppShortcutNegatives}"])),
        ]))
        let reference = { (name: String) in
            map([("$ref", Node("ssu://Resources/\(name)/\(self.context.developmentLanguage).yaml"))])
        }
        let root = map([
            ("apiVersion", "ssu/v1"),
            ("nlu", map([("shortcuts", map([
                ("bundleIdentifier", Node(context.bundleIdentifier)),
                ("intents", Node(intents)),
            ]))])),
            ("variables", [
                expansion("+applicationName", [Node(context.applicationName)]),
                expansion("+prefix", reference("prefix")),
                expansion("+standardAppShortcutNegatives", reference("standardAppShortcutNegatives")),
            ]),
        ])
        return try Yams.serialize(node: root)
    }
}

private struct Unsupported: Error {
    var message: String
    init(_ message: String) { self.message = message }
}
