import Foundation
import Testing
@testable import PackLib

private let probe = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/AppIntentsProbe")

/// fixtures/AppIntentsProbe of xtool-android-port, built by Xcode 26.6 (17F113, iOS 26.5 SDK):
/// its .swiftconstvalues and the Metadata.appintents Xcode wrote from them.
@Test func appIntentsMetadataMatchesXcodeForParameterlessShortcut() throws {
    var entries: [JSONValue] = []
    for name in ["ProbeApp", "ProbeIntents"] {
        let data = try Data(contentsOf: probe.appendingPathComponent("\(name).swiftconstvalues"))
        entries += try JSONValue(parsing: data).array ?? []
    }
    let context = AppIntentsMetadata.Context(
        bundleIdentifier: "dev.xtool.probe.AppIntentsProbe",
        applicationName: "AppIntentsProbe",
        developmentLanguage: "en",
        toolsVersion: "17F113"
    )
    let result = try #require(AppIntentsMetadata(context: context).generate(entries: entries))
    #expect(result.unsupported.isEmpty)
    #expect(result.actions == ["SayHelloIntent"])

    let xcode = probe.appendingPathComponent("Xcode/Metadata.appintents")
    for name in ["extract.actionsdata", "version.json", "root.ssu.yaml"] {
        let expected = try String(contentsOf: xcode.appendingPathComponent(name), encoding: .utf8)
        let actual = result.files[name].flatMap { String(data: $0, encoding: .utf8) }
        #expect(actual == expected, "\(name) differs from Xcode's")
    }
}

@Test func appIntentsMetadataIsSkippedWithoutIntents() throws {
    let data = try Data(contentsOf: probe.appendingPathComponent("ProbeApp.swiftconstvalues"))
    let context = AppIntentsMetadata.Context(
        bundleIdentifier: "a.b", applicationName: "A", developmentLanguage: "en", toolsVersion: "17F113"
    )
    #expect(AppIntentsMetadata(context: context).generate(entries: try JSONValue(parsing: data).array ?? []) == nil)
}

@Test func appIntentsMetadataLeavesOutIntentsWithParameters() throws {
    let intent: JSONValue = [
        "typeName": "App.AddIntent",
        "mangledTypeName": "3App9AddIntentV",
        "conformances": ["AppIntents.AppIntent"],
        "properties": [
            ["label": "title", "valueKind": "RawLiteral", "value": "Add"],
            ["label": "amount", "valueKind": "Runtime"],
        ],
    ]
    let context = AppIntentsMetadata.Context(
        bundleIdentifier: "a.b", applicationName: "A", developmentLanguage: "en", toolsVersion: "17F113"
    )
    let result = try #require(AppIntentsMetadata(context: context).generate(entries: [intent]))
    #expect(result.actions.isEmpty)
    #expect(result.unsupported.count == 1)
}

@Test func appIntentsProtocolListMatchesXcode() {
    let expected = """
    ["AnyResolverProviding","AppEntity","AppEnum","AppExtension","AppIntent","AppIntentsPackage",\
    "AppShortcutProviding","AppShortcutsProvider","DynamicOptionsProvider","EntityQuery",\
    "ExtensionPointDefining","IntentValueQuery","Resolver","TransientEntity","_AssistantIntentsProvider",\
    "_GenerativeFunctionExtractable","_IntentValueRepresentable"]
    """
    #expect(String(data: AppIntentsMetadata.constValueProtocolsFile, encoding: .utf8) == expected)
}

/// One App Shortcut that can't be indexed (a phrase with a parameter, as in
/// `"Greet \(\.$name) in \(.applicationName)"`) leaves out only itself.
@Test func appIntentsMetadataKeepsOtherShortcutsWhenOneIsUnsupported() throws {
    var entries: [JSONValue] = []
    for name in ["ProbeApp", "ProbeIntents"] {
        let data = try Data(contentsOf: probe.appendingPathComponent("\(name).swiftconstvalues"))
        entries += try JSONValue(parsing: data).array ?? []
    }
    let parameterized: JSONValue = [
        "kind": "buildExpression",
        "element": [
            "valueKind": "InitCall",
            "value": [
                "type": "AppIntents.AppShortcut",
                "arguments": [
                    [
                        "label": "intent", "type": "AppIntentsProbe.SayHelloIntent", "valueKind": "InitCall",
                        "value": ["type": "AppIntentsProbe.SayHelloIntent", "arguments": []],
                    ],
                    [
                        "label": "phrases", "valueKind": "Array",
                        "value": [[
                            "valueKind": "InterpolatedStringLiteral",
                            "value": ["segments": [
                                ["valueKind": "RawLiteral", "value": "Greet "],
                                ["valueKind": "KeyPath", "value": ["path": "$name"]],
                                ["valueKind": "RawLiteral", "value": " in "],
                                ["valueKind": "Enum", "value": ["name": "applicationName"]],
                                ["valueKind": "RawLiteral", "value": ""],
                            ]],
                        ]],
                    ],
                    ["label": "shortTitle", "valueKind": "RawLiteral", "value": "Greet"],
                ],
            ],
        ],
    ]
    entries = entries.map { entry in
        guard entry["typeName"]?.string == "AppIntentsProbe.ProbeShortcuts" else { return entry }
        return appendingShortcut(parameterized, to: entry)
    }
    let context = AppIntentsMetadata.Context(
        bundleIdentifier: "dev.xtool.probe.AppIntentsProbe",
        applicationName: "AppIntentsProbe",
        developmentLanguage: "en",
        toolsVersion: "17F113"
    )
    let result = try #require(AppIntentsMetadata(context: context).generate(entries: entries))
    #expect(result.unsupported.count == 1)
    #expect(result.unsupported.first?.contains("interpolates something other than a parameter") == true)

    // Say Hello is still indexed exactly as Xcode indexes it alone.
    let xcode = probe.appendingPathComponent("Xcode/Metadata.appintents")
    for name in ["extract.actionsdata", "root.ssu.yaml"] {
        let expected = try String(contentsOf: xcode.appendingPathComponent(name), encoding: .utf8)
        let actual = result.files[name].flatMap { String(data: $0, encoding: .utf8) }
        #expect(actual == expected, "\(name) differs from Xcode's")
    }
}

private func appendingShortcut(_ member: JSONValue, to provider: JSONValue) -> JSONValue {
    guard case .object(var object) = provider, case .array(var properties)? = object["properties"] else {
        return provider
    }
    for index in properties.indices {
        guard case .object(var property) = properties[index], property["label"]?.string == "appShortcuts",
              case .object(var builder)? = property["value"],
              case .array(let members)? = builder["members"] else { continue }
        builder["members"] = .array(members + [member])
        property["value"] = .object(builder)
        properties[index] = .object(property)
    }
    object["properties"] = .array(properties)
    return .object(object)
}

/// A product with the probe's Info.plist, and a native build folder holding the probe's
/// `.swiftconstvalues` for its module.
private func makeProbeProduct() async throws -> (step: AppIntentsPackStep, app: URL, buildDir: URL) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("xtool-tests-\(UUID().uuidString)")
    let app = root.appendingPathComponent("AppIntentsProbe.app")
    let module = root.appendingPathComponent("build/AppIntentsProbe.build")
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: module, withIntermediateDirectories: true)
    try FileManager.default.copyItem(
        at: probe.appendingPathComponent("Xcode/Info.plist"), to: app.appendingPathComponent("Info.plist")
    )
    for name in ["ProbeApp", "ProbeIntents"] {
        try FileManager.default.copyItem(
            at: probe.appendingPathComponent("\(name).swiftconstvalues"),
            to: module.appendingPathComponent("\(name).swift.swiftconstvalues")
        )
    }
    let product = Plan.Product(
        type: .application,
        product: "AppIntentsProbe",
        deploymentTarget: "18.0",
        bundleID: "dev.xtool.probe.AppIntentsProbe",
        infoPlist: [:],
        resources: [],
        modules: ["AppIntentsProbe"]
    )
    let step = AppIntentsPackStep(product: product, buildSystem: .swiftPM, configuration: .debug, warn: { _ in })
    return (step, app, root.appendingPathComponent("build"))
}

@Test func appIntentsPackStepWritesXcodesIndexWhenNoneIsBundled() async throws {
    let (step, app, buildDir) = try await makeProbeProduct()
    try step.run(productDir: app, buildDir: buildDir)

    let xcode = probe.appendingPathComponent("Xcode/Metadata.appintents")
    for name in ["extract.actionsdata", "version.json", "root.ssu.yaml"] {
        let expected = try Data(contentsOf: xcode.appendingPathComponent(name))
        let actual = try Data(contentsOf: app.appendingPathComponent("Metadata.appintents/\(name)"))
        #expect(actual == expected, "\(name) differs from Xcode's")
    }
    let nlu = try FileManager.default.contentsOfDirectory(
        atPath: app.appendingPathComponent("Metadata.appintents/nlu").path
    )
    #expect(nlu.count == 2 && nlu.contains("nlu.lzfse"))
}

/// An index the project bundles (e.g. made by Xcode, with Siri's compiled phrases) is kept
/// as it is, even though the compiler's output could be indexed.
@Test func appIntentsPackStepKeepsABundledIndex() async throws {
    let (step, app, buildDir) = try await makeProbeProduct()
    let bundled = app.appendingPathComponent("Metadata.appintents")
    try FileManager.default.createDirectory(at: bundled.appendingPathComponent("nlu"), withIntermediateDirectories: true)
    let actions = Data(#"{"actions":{"BundledIntent":{}},"version":1}"#.utf8)
    let nlu = Data([0x62, 0x76, 0x78, 0x32, 0x00, 0xFF])
    try actions.write(to: bundled.appendingPathComponent("extract.actionsdata"))
    try nlu.write(to: bundled.appendingPathComponent("nlu/nlu.lzfse"))

    try step.run(productDir: app, buildDir: buildDir)

    #expect(try Data(contentsOf: bundled.appendingPathComponent("extract.actionsdata")) == actions)
    #expect(try Data(contentsOf: bundled.appendingPathComponent("nlu/nlu.lzfse")) == nlu)
    let contents = try FileManager.default.contentsOfDirectory(atPath: bundled.path).sorted()
    #expect(contents == ["extract.actionsdata", "nlu"])
}

private let library = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/LibraryIntentsProbe-Xcode")

/// Xcode lists `resolvableInputTypes` in a different order from one build to the next.
private func normalized(_ value: JSONValue) -> JSONValue {
    switch value {
    case .object(let object):
        var object = object.mapValues(normalized)
        if case .array(let types)? = object["resolvableInputTypes"] {
            object["resolvableInputTypes"] = .array(types.sorted { $0.serialized() < $1.serialized() })
        }
        return .object(object)
    case .array(let values):
        return .array(values.map(normalized))
    default:
        return value
    }
}

/// `root.ssu.yaml` with its languages in alphabetical order: Xcode lists them in a different
/// order from one build to the next.
private func normalizedPhrases(_ yaml: String) -> String {
    var output: [String] = []
    var blocks: [[String]] = []
    var indent = ""
    for line in yaml.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
        let spaces = String(line.prefix { $0 == " " })
        if !blocks.isEmpty, spaces.count > indent.count {
            blocks[blocks.count - 1].append(line)
            continue
        }
        let startsBlock = line.dropFirst(spaces.count).hasPrefix("- locale: ")
        if !startsBlock || spaces != indent {
            output += blocks.sorted { $0[0] < $1[0] }.joined()
            blocks = []
        }
        if startsBlock {
            indent = spaces
            blocks.append([line])
        } else {
            output.append(line)
        }
    }
    output += blocks.sorted { $0[0] < $1[0] }.joined()
    return output.joined(separator: "\n")
}

/// Xcode 26's `{"valueKind": "RawLiteral", "value": "nil"}` as Swift 6.4 writes it.
private func withNilLiterals(_ value: JSONValue) -> JSONValue {
    switch value {
    case .object(var object):
        object = object.mapValues(withNilLiterals)
        if object["valueKind"]?.string == "RawLiteral", object["value"]?.string == "nil" {
            object["valueKind"] = "NilLiteral"
            object["value"] = nil
        }
        return .object(object)
    case .array(let values):
        return .array(values.map(withNilLiterals))
    default:
        return value
    }
}

/// Fixtures/LibraryIntentsProbe (intents, entity, query, enum and App Shortcuts with French
/// phrases), built by Xcode 26.6 (17F113, iOS 26.5 SDK);
/// also with `nil` written the way open source Swift 6.4 does, which xtool builds with.
@Test(arguments: [false, true])
func appIntentsMetadataMatchesXcodeForLibrary(swift64: Bool) throws {
    var entries: [JSONValue] = []
    for name in ["BookEntity", "LibraryIntents", "LibraryShortcuts", "ProbeApp"] {
        let data = try Data(contentsOf: library.appendingPathComponent("\(name).swiftconstvalues"))
        entries += try JSONValue(parsing: data).array ?? []
    }
    if swift64 {
        let original = entries
        entries = entries.map(withNilLiterals)
        #expect(entries != original)
    }
    let context = AppIntentsMetadata.Context(
        bundleIdentifier: "com.example.Hello",
        applicationName: "Library",
        developmentLanguage: "en",
        toolsVersion: "17F113",
        localizations: AppIntentsPackStep.localizations(in: library.appendingPathComponent("Xcode"))
    )
    let result = try #require(AppIntentsMetadata(context: context).generate(entries: entries))
    #expect(result.unsupported.isEmpty)
    #expect(result.actions.count == 8)

    let xcode = library.appendingPathComponent("Xcode/Metadata.appintents")
    let expected = try JSONValue(parsing: Data(contentsOf: xcode.appendingPathComponent("extract.actionsdata")))
    let actual = try JSONValue(parsing: try #require(result.files["extract.actionsdata"]))
    #expect(normalized(actual).serialized() == normalized(expected).serialized())
    for name in ["version.json", "root.ssu.yaml"] {
        let expected = try String(contentsOf: xcode.appendingPathComponent(name), encoding: .utf8)
        let actual = try #require(result.files[name].flatMap { String(data: $0, encoding: .utf8) })
        #expect(normalizedPhrases(actual) == normalizedPhrases(expected), "\(name) differs from Xcode's")
    }
}

/// The two tools as SwiftBuild runs them: the metadata first, then the phrases.
@Test func appIntentsProcessorsMatchXcodeForLibrary() throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent("AppIntents \(UUID().uuidString)")
    defer { try? fileManager.removeItem(at: root) }
    let app = root.appendingPathComponent("LibraryIntentsProbe.app")
    let objects = root.appendingPathComponent("LibraryIntentsProbe.build/Objects-normal/arm64")
    try fileManager.createDirectory(at: app, withIntermediateDirectories: true)
    try fileManager.createDirectory(at: objects, withIntermediateDirectories: true)
    let xcode = library.appendingPathComponent("Xcode")
    for name in ["Info.plist", "fr.lproj"] {
        try fileManager.copyItem(at: xcode.appendingPathComponent(name), to: app.appendingPathComponent(name))
    }
    let names = ["BookEntity", "LibraryIntents", "LibraryShortcuts", "ProbeApp"]
    var lines = ""
    for name in names.map({ "\($0).swiftconstvalues" }) {
        let copy = objects.appendingPathComponent(name)
        try fileManager.copyItem(at: library.appendingPathComponent(name), to: copy)
        lines += copy.path.replacingOccurrences(of: " ", with: "\\ ") + "\n"
    }
    let list = objects.appendingPathComponent("LibraryIntentsProbe.SwiftConstValuesFileList")
    try Data(lines.utf8).write(to: list)

    let metadata = try AppIntentsMetadataProcessor(arguments: [
        "--module-name", "LibraryIntentsProbe", "--xcode-version", "17F113",
        "--bundle-identifier", "com.example.Hello",
        "--output", app.path, "--swift-const-vals-list", list.path, "--compile-time-extraction",
    ], workingDirectory: root).run()
    #expect(metadata.warnings.isEmpty)
    #expect(metadata.written == ["extract.actionsdata", "version.json"])

    let training = try AppIntentsTrainingProcessor(arguments: [
        "--infoplist-path", app.appendingPathComponent("Info.plist").path,
        "--temp-dir-path", root.appendingPathComponent("LibraryIntentsProbe.build/ssu").path,
        "--bundle-id", "com.example.Hello", "--product-path", app.path, "--archive-ssu-assets",
    ], workingDirectory: root).run()
    #expect(training.warnings.isEmpty)
    #expect(training.written == ["root.ssu.yaml", "Metadata.appintents/nlu", "fr.lproj/nlu.appintents"])
    for folder in training.written.dropFirst() {
        let archive = app.appendingPathComponent("\(folder)/nlu.lzfse")
        #expect(fileManager.fileExists(atPath: archive.path), "\(folder) has no archive")
    }

    func read(_ bundle: URL, _ name: String) throws -> Data {
        try Data(contentsOf: bundle.appendingPathComponent("Metadata.appintents/\(name)"))
    }
    for name in ["version.json", "root.ssu.yaml"] {
        let actual = String(decoding: try read(app, name), as: UTF8.self)
        let expected = String(decoding: try read(xcode, name), as: UTF8.self)
        #expect(normalizedPhrases(actual) == normalizedPhrases(expected), "\(name) differs from Xcode's")
    }
    let actual = try JSONValue(parsing: read(app, "extract.actionsdata"))
    let expected = try JSONValue(parsing: read(xcode, "extract.actionsdata"))
    #expect(normalized(actual).serialized() == normalized(expected).serialized())

    // A later build without App Shortcuts leaves none of it behind.
    try fileManager.removeItem(at: list)
    let empty = try AppIntentsTrainingProcessor(arguments: [
        "--temp-dir-path", root.appendingPathComponent("LibraryIntentsProbe.build/ssu").path, "--product-path", app.path,
    ], workingDirectory: root).run()
    #expect(empty.written.isEmpty)
    for path in training.written.dropFirst() + ["Metadata.appintents/root.ssu.yaml"] {
        #expect(!fileManager.fileExists(atPath: app.appendingPathComponent(path).path), "\(path) is left over")
    }
}

/// Xcode's archives hold their build time and a version that isn't reproducible; with those
/// taken from Xcode's file, the generated archive must be the same byte for byte.
@Test(arguments: [
    (probe, "Metadata.appintents/nlu", "en", 1_796_552_358),
    (library, "Metadata.appintents/nlu", "en", 1_798_134_042),
    (library, "fr.lproj/nlu.appintents", "fr", 1_798_134_042),
] as [(URL, String, String, UInt64)])
func siriPhrasesMatchXcode(fixture: URL, folder: String, language: String, timestamp: UInt64) throws {
    let xcode = fixture.appendingPathComponent("Xcode")
    let phrases = try SiriPhrases(
        ssuYAML: Data(contentsOf: xcode.appendingPathComponent("Metadata.appintents/root.ssu.yaml"))
    )
    #expect(phrases.unsupportedLanguages.isEmpty)
    let archive = try #require(phrases.archives.first { $0.language == language })
    let versionFile = try #require(
        try FileManager.default.contentsOfDirectory(atPath: xcode.appendingPathComponent(folder).path)
            .first { $0.hasSuffix(".version") }
    )
    let actual = archive.compressed(version: String(versionFile.dropLast(8)), timestamp: timestamp)
    let expected = try Data(contentsOf: xcode.appendingPathComponent("\(folder)/nlu.lzfse"))
    #expect(actual == expected)
}

@Test func siriPhrasesGoWhereXcodePutsThem() throws {
    let bundle = FileManager.default.temporaryDirectory.appendingPathComponent("SiriPhrases-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: bundle) }
    let stale = bundle.appendingPathComponent("fr.lproj/nlu.appintents/old.version")
    try FileManager.default.createDirectory(at: stale.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data([0]).write(to: stale)
    let yaml = try String(
        contentsOf: library.appendingPathComponent("Xcode/Metadata.appintents/root.ssu.yaml"), encoding: .utf8
    )

    let phrases = try SiriPhrases(ssuYAML: Data(yaml.utf8))
    #expect(try phrases.write(to: bundle) == ["Metadata.appintents/nlu", "fr.lproj/nlu.appintents"])
    for archive in phrases.archives {
        let folder = archive.language == "fr" ? "fr.lproj/nlu.appintents" : "Metadata.appintents/nlu"
        let files = try FileManager.default.contentsOfDirectory(atPath: bundle.appendingPathComponent(folder).path)
        #expect(Set(files) == ["nlu.lzfse", "\(archive.version).version"])
        #expect(archive.version.count == 32)
    }

    let german = try SiriPhrases(ssuYAML: Data(yaml.replacingOccurrences(of: "locale: fr", with: "locale: de").utf8))
    #expect(german.unsupportedLanguages == ["de"])
    #expect(german.archives.map(\.language) == ["en"])
}
