import Foundation
import Testing
@testable import PackLib
@testable import XcodeProjects

private let testsDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
private let repository = testsDirectory.deletingLastPathComponent().deletingLastPathComponent()
private let probeStoryboards = repository.appendingPathComponent(".github/ibtool-probe/storyboards")
private let probeReference = testsDirectory.appendingPathComponent("Fixtures/IBToolProbe-Xcode")
private let launchScreenProbe = testsDirectory.appendingPathComponent("Fixtures/LaunchScreenProbe/Probe")
private let launchScreenReference = testsDirectory.appendingPathComponent("Fixtures/LaunchScreenProbe-Xcode")

/// Every probe storyboard Xcode compiled, with its source and Xcode's output.
private let referenceCases: [String] = {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: probeReference.path)) ?? []
    return names.filter { $0.hasSuffix(".storyboardc") }.map { String($0.dropLast(".storyboardc".count)) }.sorted()
        + ["Brand", "LaunchScreen", "Splash"]
}()

private func paths(_ name: String) -> (source: URL, reference: URL) {
    if ["Brand", "LaunchScreen", "Splash"].contains(name) {
        return (launchScreenProbe.appendingPathComponent("\(name).storyboard"),
                launchScreenReference.appendingPathComponent("\(name).storyboardc"))
    }
    return (probeStoryboards.appendingPathComponent("\(name).storyboard"),
            probeReference.appendingPathComponent("\(name).storyboardc"))
}

/// Storyboards xtool refuses rather than write something else than Xcode, and why.
private let refused: [String: String] = [
    "FT-allFonts": "fonts that aren't part of iOS",
    "IC05": "rendering modes of symbol configurations",
    "IC10-style": "symbol configurations with a font",
    "LC09-MyBrand-Regular": "fonts of the app",
    "LC10-MyBrand-Bold": "fonts of the app",
    "X04-adobeRGB": "Adobe RGB colors",
]

/// Storyboards whose colors ColorSync rounds differently in the last bits (see `RGBSpace`).
private let roundedColors: Set<String> = [
    "E18-customColors", "LB08-p3", "M10-customColors", "P13CustomColors", "X00-p3", "X01-calibratedRGB",
    "X02-calibratedWhite", "X03-deviceRGB", "X06-calibratedLabel",
]

/// Storyboards with several constraints between the same items, or tying on everything but their
/// lines, that Xcode lists in an order we haven't worked out completely.
private let reorderedConstraints: Set<String> = ["O00-everyPair", "O01-everyPairShuffled", "O06-treeLabel"]

/// xtool's files match Xcode's byte for byte, both for nibs Xcode encodes itself (its "local nib
/// encoder") and for those it hands to UIKit in a simulator.
@Test(arguments: referenceCases)
func storyboardCompilesLikeXcode(name: String) throws {
    let (source, reference) = paths(name)
    if let reason = refused[name] {
        withKnownIssue("\(reason)") { _ = try InterfaceDocument.compile(source) }
        return
    }
    let files = try StoryboardCompiler(document: InterfaceDocument(contentsOf: source)).compile()
    #expect(try files.keys.sorted() == FileManager.default.contentsOfDirectory(atPath: reference.path).sorted())
    let differing = try files.filter { path, data in
        let xcode = try Data(contentsOf: reference.appendingPathComponent(path))
        if let dump = ProcessInfo.processInfo.environment["XTL_STORYBOARD_DUMP"], data != xcode {
            try data.write(to: URL(fileURLWithPath: dump).appendingPathComponent("\(name)-\(path)"))
        }
        return data != xcode
    }.keys.sorted()
    if roundedColors.contains(name) || reorderedConstraints.contains(name) {
        withKnownIssue { #expect(differing.isEmpty) }
    } else {
        #expect(differing.isEmpty, "\(name).storyboardc differs from Xcode's")
    }
}

/// Documents of the ibtool probe, and Xcode's output for them: `controls` has storyboards and XIBs with
/// one feature each, `screens` has combined options and whole screens as apps have them, `rest` and `last` have the rest.
private struct InterfaceProbe {
    let name: String
    let outputs: [String]

    init(_ name: String) {
        self.name = name
        func contents(_ folder: String) -> [String] {
            let path = Self.reference(name).appendingPathComponent(folder).path
            return ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted().map { folder + $0 }
        }
        self.outputs = contents("").filter { $0 != "Base.lproj" } + contents("Base.lproj/")
    }

    static func reference(_ name: String) -> URL {
        testsDirectory.appendingPathComponent("Fixtures/IBTool\(name.capitalized)-Xcode")
    }

    /// The files of an output that aren't like Xcode's.
    func differences(_ output: String, from folder: URL? = nil) throws -> [String] {
        let parts = output.split(separator: "/").map(String.init)
        let subfolder = parts.count > 1 ? "\(parts[0])/" : ""
        let output = parts.last ?? ""
        let reference = Self.reference(name).appendingPathComponent(subfolder)
        let document = URL(fileURLWithPath: output).deletingPathExtension().lastPathComponent
        let isXIB = output.hasSuffix(".nib")
        let source = (folder ?? repository.appendingPathComponent(".github/ibtool-probe/\(name)"))
            .appendingPathComponent("\(subfolder)\(document).\(isXIB ? "xib" : "storyboard")")
        let files = try InterfaceDocument.compile(source, module: "Probe")
        let expected = isXIB ? [output]
            : try FileManager.default.contentsOfDirectory(atPath: reference.appendingPathComponent(output).path)
                .map { "\(output)/\($0)" }
        #expect(files.keys.sorted() == expected.sorted())
        return try files.filter { try $1 != Data(contentsOf: reference.appendingPathComponent($0)) }.keys.sorted()
    }
}

private let controls = InterfaceProbe("controls")
private let screens = InterfaceProbe("screens")
private let rest = InterfaceProbe("rest")
private let last = InterfaceProbe("last")

@Test(arguments: controls.outputs)
func interfaceCompilesLikeXcode(output: String) throws {
    #expect(try controls.differences(output).isEmpty)
}

@Test(arguments: screens.outputs)
func screenCompilesLikeXcode(output: String) throws {
    let differences = try screens.differences(output)
    switch output {
    case "AL-textField.storyboardc", "AT-paragraph.storyboardc", "EN-textView.storyboardc":
        // The reference was made on an Intel Mac, where ibtool swaps the numbers of centered and right-aligned.
        withKnownIssue { #expect(differences.isEmpty) }
    default:
        #expect(differences.isEmpty)
    }
}

/// Styled texts, variations, long texts and rare options.
@Test(arguments: rest.outputs)
func rareOptionsCompileLikeXcode(output: String) throws {
    let differences = try rest.differences(output)
    switch output {
    case "RT-label-paragraph.storyboardc", "RT-side-center.storyboardc", "RT-side-right.storyboardc",
         "RT-view-paragraph.storyboardc":
        // The numbers of an Intel Mac, see above.
        withKnownIssue { #expect(differences.isEmpty) }
    default:
        #expect(differences.isEmpty)
    }
}

/// Styled texts with several parts, nested containers, sizes that UIKit decides, and other fonts.
@Test(arguments: last.outputs)
func remainingOptionsCompileLikeXcode(output: String) throws {
    let differences = try last.differences(output)
    switch output {
    case "ST-sides.storyboardc":
        // The numbers of an Intel Mac, see above.
        withKnownIssue { #expect(differences.isEmpty) }
    case "VA-masksOrder.storyboardc":
        // The order of a set, which Xcode has another way in VA-masks.
        withKnownIssue { #expect(differences.isEmpty) }
    default:
        #expect(differences.isEmpty)
    }
}

/// ibtool stops at these, too.
@Test(arguments: ["SZ-countDownTimer-compact-narrow", "SZ-countDownTimer-inline-wide", "VA-traits-accessibilityContrast-high"])
func documentsThatXcodeRefusesFail(name: String) throws {
    let source = repository.appendingPathComponent(".github/ibtool-probe/last/\(name).storyboard")
    #expect(throws: (any Error).self) { try InterfaceDocument.compile(source) }
}

/// The same documents in `Base.lproj`, where their texts can be translated.
@Test func translatableScreensCompileLikeXcode() throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent("ibtool \(UUID().uuidString)")
    let base = root.appendingPathComponent("Base.lproj")
    try fileManager.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: root) }
    for folder in ["controls", "screens", "localized/Base.lproj"] {
        let documents = repository.appendingPathComponent(".github/ibtool-probe/\(folder)")
        for name in try fileManager.contentsOfDirectory(atPath: documents.path) {
            try fileManager.copyItem(at: documents.appendingPathComponent(name), to: base.appendingPathComponent(name))
        }
    }
    let probe = InterfaceProbe("base")
    #expect(!probe.outputs.isEmpty)
    // These have the numbers of an Intel Mac, see above.
    let known: Set = ["AL-textField.storyboardc", "AT-paragraph.storyboardc", "EN-textView.storyboardc"]
    for output in probe.outputs where !known.contains(output) {
        #expect(try probe.differences(output, from: base).isEmpty, "\(output) differs from Xcode's")
    }
}

private let localizedDocuments = repository.appendingPathComponent(".github/ibtool-probe/localized")
private let localizedReference = testsDirectory.appendingPathComponent("Fixtures/IBToolLocalized-Xcode")

/// SwiftBuild's `ibtool` steps for documents in `Base.lproj`, with French translations, and in `en.lproj`,
/// without any: the texts of the first can be translated.
@Test(arguments: ["Base", "en"])
func localizedInterfacesCompileLikeXcode(language: String) throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent("ibtool \(UUID().uuidString)")
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: root) }
    let reference = localizedReference.appendingPathComponent("\(language).lproj")
    let compiled = root.appendingPathComponent("compiled/\(language).lproj")
    let product = root.appendingPathComponent("Hello.app")
    func ibtool(_ arguments: [String]) throws {
        #expect(try InterfaceBuilderTool(arguments: arguments, workingDirectory: root).run().warnings.isEmpty)
    }
    for output in try fileManager.contentsOfDirectory(atPath: reference.path) {
        let name = URL(fileURLWithPath: output).deletingPathExtension().lastPathComponent
        let french = localizedDocuments.appendingPathComponent("fr.lproj/\(name).strings")
        let translations = language == "Base" ? ["--companion-strings-file", "fr:\(french.path)"] : []
        let isXIB = output.hasSuffix(".nib")
        let source = localizedDocuments.appendingPathComponent("\(language).lproj/\(name).\(isXIB ? "xib" : "storyboard")")
        if isXIB {
            try ibtool(["--module", "Probe"] + translations + [
                "--compile", product.appendingPathComponent("\(language).lproj/\(output)").path, source.path,
            ])
        } else {
            try ibtool(["--module", "Probe"] + translations + ["--compilation-directory", compiled.path, source.path])
            try ibtool(["--link", product.path, compiled.appendingPathComponent(output).path])
        }
        let copy = product.appendingPathComponent("fr.lproj/\(name).strings")
        if language == "Base" {
            #expect(try Data(contentsOf: copy) == Data(contentsOf: french))
        } else {
            #expect(!fileManager.fileExists(atPath: copy.path))
        }
    }
    let files = { (folder: URL) in try fileManager.subpathsOfDirectory(atPath: folder.path).sorted() }
    let result = product.appendingPathComponent("\(language).lproj")
    #expect(try files(result) == files(reference))
    for path in try files(reference) where path.contains(".nib") || path.hasSuffix(".plist") {
        #expect(
            try Data(contentsOf: result.appendingPathComponent(path)) == Data(contentsOf: reference.appendingPathComponent(path)),
            "\(path) differs from Xcode's"
        )
    }
}

/// The launch screen probe app, planned and built like an Xcode project: LaunchScreen.storyboard
/// (Xcode's template), Splash.storyboard (a label and a symbol) and Brand.storyboard (a logo and a
/// color from the asset catalog) are compiled like Xcode, and the first stays the launch screen.
@Test func launchScreenStoryboardIsBuiltLikeXcode() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("xtool-storyboard-tests-\(UUID().uuidString)")
        .resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let project = root.appendingPathComponent("LaunchScreenProbe")
    try FileManager.default.copyItem(at: launchScreenProbe.deletingLastPathComponent(), to: project)
    let graph = try XcodeBuildGraph(contentsOf: project.appendingPathComponent("project.yml"), configuration: "Debug")
    let selected = try XcodeProjectPlanner.selectAppTarget(in: graph, scheme: nil, target: nil)
    let warnings = WarningLog()
    let result = try XcodeProjectPlanner(
        graph: graph,
        outputDirectory: project.appendingPathComponent("xtool/.xtool-xcode"),
        warn: { warnings.append($0) }
    ).generate(appTarget: selected)

    let storyboards = (result.schema.resources ?? []).filter { $0.hasSuffix(".storyboard") }
    let names = storyboards.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }.sorted()
    #expect(names == ["Brand", "LaunchScreen", "Splash"])
    #expect(!warnings.messages.contains { $0.contains("storyboard") })
    let infoData = try Data(contentsOf: URL(fileURLWithPath: try #require(result.schema.infoPath)))
    let info = try #require(try PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any])
    #expect(info["UILaunchStoryboardName"] as? String == "LaunchScreen")
    #expect(info["UILaunchScreen"] == nil)

    let app = root.appendingPathComponent("LaunchScreenProbe.app")
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    for resource in storyboards {
        let url = URL(fileURLWithPath: resource)
        try FileManager.default.copyItem(at: url, to: app.appendingPathComponent(url.lastPathComponent))
    }
    let product = Plan.Product(
        type: .application,
        product: "LaunchScreenProbe",
        deploymentTarget: "18.0",
        bundleID: "dev.xtool.probe.LaunchScreenProbe",
        infoPlist: [:],
        resources: [],
        mainResourceBundles: []
    )
    _ = try await ResourceCompiler(product: product, warn: { _ in }).compile(productDir: app)
    for name in names {
        let compiled = app.appendingPathComponent("\(name).storyboardc")
        let reference = launchScreenReference.appendingPathComponent("\(name).storyboardc")
        let files = try FileManager.default.contentsOfDirectory(atPath: compiled.path).sorted()
        #expect(files == (try FileManager.default.contentsOfDirectory(atPath: reference.path).sorted()))
        for file in files {
            #expect(try Data(contentsOf: compiled.appendingPathComponent(file))
                == Data(contentsOf: reference.appendingPathComponent(file)), "\(name).storyboardc/\(file)")
        }
        #expect(!FileManager.default.fileExists(atPath: app.appendingPathComponent("\(name).storyboard").path))
    }
}

private final class WarningLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    var messages: [String] { lock.withLock { stored } }
    func append(_ message: String) { lock.withLock { stored.append(message) } }
}

/// SwiftBuild's two `ibtool` steps: compile next to the intermediates, then link into the app.
@Test func ibtoolCommandsCompileAndLinkStoryboards() throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent("ibtool \(UUID().uuidString)")
    defer { try? fileManager.removeItem(at: root) }
    let compiled = root.appendingPathComponent("Build/Base.lproj")
    let app = root.appendingPathComponent("App.app")
    let info = root.appendingPathComponent("Build/LaunchScreen-SBPartialInfo.plist")

    let version = try InterfaceBuilderTool(
        arguments: ["--version", "--output-format", "xml1"], workingDirectory: root
    ).run().output
    let versions = try PropertyListSerialization.propertyList(from: version, format: nil) as? [String: [String: String]]
    #expect(versions?["com.apple.ibtool.version"]?["bundle-version"] != nil)

    for (name, isComplete) in [("LaunchScreen", true), ("Splash", true), ("IC05", false)] {
        let result = try InterfaceBuilderTool(arguments: [
            "--errors", "--warnings", "--notices", "--module", "Probe", "--output-partial-info-plist", info.path,
            "--target-device", "iphone", "--minimum-deployment-target", "17.0",
            "--output-format", "human-readable-text", paths(name).source.path,
            "--compilation-directory", compiled.path,
        ], workingDirectory: root).run()
        // IC05 has a symbol rendering mode we refuse: it becomes a plain launch screen.
        #expect(result.warnings.isEmpty == isComplete)
        #expect(fileManager.fileExists(atPath: info.path))
        _ = try InterfaceBuilderTool(arguments: [
            "--module", "Probe", "--output-format", "human-readable-text", "--link", app.path,
            compiled.appendingPathComponent("\(name).storyboardc").path,
        ], workingDirectory: root).run()
        let output = app.appendingPathComponent("Base.lproj/\(name).storyboardc")
        let expected = paths(name).reference
        for file in try fileManager.contentsOfDirectory(atPath: expected.path) {
            let actual = try Data(contentsOf: output.appendingPathComponent(file))
            if isComplete {
                #expect(try actual == Data(contentsOf: expected.appendingPathComponent(file)), "\(file) differs from Xcode's")
            }
        }
    }
    let xib = "XB-gesture"
    _ = try InterfaceBuilderTool(arguments: [
        "--errors", "--module", "Probe", "--output-format", "human-readable-text",
        "--compile", app.appendingPathComponent("\(xib).nib").path,
        repository.appendingPathComponent(".github/ibtool-probe/controls/\(xib).xib").path,
    ], workingDirectory: root).run()
    #expect(try Data(contentsOf: app.appendingPathComponent("\(xib).nib"))
        == Data(contentsOf: InterfaceProbe.reference("controls").appendingPathComponent("\(xib).nib")))
}
