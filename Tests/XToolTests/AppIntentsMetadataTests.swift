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
