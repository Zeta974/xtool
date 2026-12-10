import Foundation
import Yams

// App Shortcuts (`autoShortcuts`) and Siri's phrases (root.ssu.yaml).
extension AppIntentsMetadata {
    struct Shortcut: Sendable {
        var action: String
        /// Phrase templates: `${applicationName}` and `${parameter}` where the code has
        /// `\(.applicationName)` and `\(\.$parameter)`; also the keys of AppShortcuts.strings.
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
    func shortcuts(
        _ provider: JSONValue, actions: [String: Action]
    ) throws -> (shortcuts: [Shortcut], unsupported: [String]) {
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
                shortcuts.append(try shortcut(member, provider: name, actions: actions))
            } catch let error as Unsupported {
                unsupported.append(error.message)
            }
        }
        return (shortcuts, unsupported)
    }

    private func shortcut(_ member: JSONValue, provider name: String, actions: [String: Action]) throws -> Shortcut {
        guard member["kind"]?.string == "buildExpression",
              let element = member["element"], element["valueKind"]?.string == "InitCall",
              element["value"]?["type"]?.string == "AppIntents.AppShortcut" else {
            throw Unsupported("\(name).appShortcuts has something other than AppShortcut(...)")
        }
        let arguments = Self.arguments(element)
        guard let intentType = arguments["intent"]?["type"]?.string else {
            throw Unsupported("\(name): an App Shortcut without an intent")
        }
        let actionName = String(intentType.split(separator: ".").last ?? "")
        guard let action = actions[actionName] else {
            throw Unsupported("App Shortcut for \(actionName), whose intent is left out")
        }
        let known: Set = ["intent", "phrases", "shortTitle", "systemImageName"]
        if let other = arguments.keys.sorted().first(where: { !known.contains($0) }) {
            throw Unsupported("App Shortcut for \(actionName) sets `\(other)`")
        }
        guard let phrases = arguments["phrases"]?["value"]?.array else {
            throw Unsupported("App Shortcut for \(actionName): phrases aren't an array literal")
        }
        return Shortcut(
            action: actionName,
            phrases: try phrases.map { try phrase($0, action: action) },
            shortTitle: try literal(arguments["shortTitle"], "shortTitle of \(actionName)"),
            systemImageName: try literal(arguments["systemImageName"], "systemImageName of \(actionName)")
        )
    }

    private func phrase(_ value: JSONValue, action: Action) throws -> String {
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
                    let what = "a phrase of \(action.identifier)"
                    let name = try parameterName(segment, of: Set(action.parameterTypes.keys), what)
                    // Siri can only fill in parameters whose values it can list.
                    guard action.parameterTypes[name] ?? nil != nil else {
                        throw Unsupported("\(what) interpolates \(name), which isn't an entity or enum")
                    }
                    return "${\(name)}"
                }
            }.joined()
        default:
            throw Unsupported("a phrase of \(action.identifier) isn't a string literal")
        }
    }

    // MARK: - Siri phrases (root.ssu.yaml)

    /// The Siri phrases in the layout of Xcode's `appintentsnltrainingprocessor`, which
    /// writes them with libyaml's emitter (block style, indentless sequences, quoting only
    /// what needs it), as Yams does here. Keys keep Xcode's order, typo included. Xcode
    /// orders languages and parameter variables differently from one build to the next;
    /// here the development language comes first, then the others, sorted, and
    /// parameters are sorted by name.
    func ssuYAML(shortcuts: [Shortcut], actions: [String: Action], types: Types) throws -> String {
        let development = context.developmentLanguage
        let translated = context.localizations
            .filter { $0.key != development && !$0.value.shortcutPhrases.isEmpty }
            .keys.sorted()
        let locales = [development] + translated

        func map(_ pairs: [(String, Node)]) -> Node {
            .mapping(Node.Mapping(pairs.map { (Node($0.0), $0.1) }))
        }
        func string(_ key: String, _ locale: String) -> String {
            locale == development ? key : context.localizations[locale]?.strings[key] ?? key
        }
        func definitions(_ synonyms: (String) -> Node) -> Node {
            Node(locales.map { map([("locale", Node($0)), ("synomyms", synonyms($0))]) })
        }

        var used: Set<String> = []
        var intents: [Node] = shortcuts.enumerated().map { index, shortcut in
            let types = actions[shortcut.action]?.parameterTypes ?? [:]
            let training = locales.map { locale in
                map([("locale", Node(locale)), ("utterances", Node(shortcut.phrases.map { template in
                    var phrase = locale == development
                        ? template
                        : context.localizations[locale]?.shortcutPhrases[template] ?? template
                    phrase = phrase.replacingOccurrences(of: "${applicationName}", with: "${+applicationName}")
                    for case let (parameter, type?) in types where phrase.contains("${\(parameter)}") {
                        phrase = phrase.replacingOccurrences(of: "${\(parameter)}", with: "${\(type)}")
                        used.insert(type)
                    }
                    return Node("{${+prefix} }" + phrase)
                }))])
            }
            return map([
                ("metadata", map([
                    ("name", Node("\(shortcut.action)_\(index)")),
                    ("title", Node(actions[shortcut.action]?.title ?? shortcut.action)),
                ])),
                ("corpuses", map([("training", Node(training))])),
            ])
        }
        intents.append(map([
            ("metadata", map([("name", "+negative")])),
            ("corpuses", map([("training", Node(locales.map { locale in
                map([("locale", Node(locale)), ("utterances", ["{${+prefix} }${+standardAppShortcutNegatives}"])])
            }))])),
        ]))

        func variable(_ name: String, _ type: String, _ synonyms: (String) -> Node) -> Node {
            map([("name", Node(name)), ("type", Node(type)), ("definitions", definitions(synonyms))])
        }
        var variables = [variable("+applicationName", "ssu/expansion") { locale in
            [Node(context.localizations[locale]?.applicationName ?? context.applicationName)]
        }]
        for type in used.sorted() {
            if let entity = types.entities[type] {
                variables.append(variable(type, "ssu/parameter") { [Node(string(entity.displayName, $0))] })
            } else if let appEnum = types.enums[type] {
                variables.append(variable(type, "ssu/parameter") { locale in
                    Node(appEnum.cases.map { Node(string($0.title, locale)) })
                })
            }
        }
        for name in ["prefix", "standardAppShortcutNegatives"] {
            variables.append(variable("+\(name)", "ssu/expansion") {
                map([("$ref", Node("ssu://Resources/\(name)/\($0).yaml"))])
            })
        }

        let root = map([
            ("apiVersion", "ssu/v1"),
            ("nlu", map([("shortcuts", map([
                ("bundleIdentifier", Node(context.bundleIdentifier)),
                ("intents", Node(intents)),
            ]))])),
            ("variables", Node(variables)),
        ])
        return try Yams.serialize(node: root, allowUnicode: true)
    }
}
