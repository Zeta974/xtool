import AssetKit
import Foundation
import Testing
@testable import PackLib

// MARK: - String catalogs

@Test func stringCatalogCompilesPlainPluralSubstitutionAndDeviceStrings() throws {
    let catalog = """
    {"sourceLanguage": "en", "version": "1.0", "strings": {
      "Hello": {"localizations": {"fr": {"stringUnit": {"state": "translated", "value": "Bonjour"}}}},
      "Untranslated": {},
      "%lld cars": {"localizations": {"fr": {"variations": {"plural": {
        "one": {"stringUnit": {"state": "translated", "value": "%lld voiture"}},
        "other": {"stringUnit": {"state": "translated", "value": "%lld voitures"}}
      }}}}},
      "%@ has %lld seats": {"localizations": {"fr": {
        "stringUnit": {"state": "translated", "value": "%1$@ a %#@seats@"},
        "substitutions": {"seats": {"argNum": 2, "formatSpecifier": "lld", "variations": {"plural": {
          "one": {"stringUnit": {"state": "translated", "value": "%arg place"}},
          "other": {"stringUnit": {"state": "translated", "value": "%arg places"}}
        }}}}
      }}},
      "Tap": {"localizations": {"fr": {"variations": {"device": {
        "ipad": {"stringUnit": {"state": "translated", "value": "Touchez l'iPad"}},
        "other": {"stringUnit": {"state": "translated", "value": "Touchez"}}
      }}}}}
    }}
    """
    let dir = try makeTempDir()
    let url = dir.appendingPathComponent("Localizable.xcstrings")
    try Data(catalog.utf8).write(to: url)

    let output = try StringCatalogCompiler().compile(catalog: url, into: dir)
    #expect(output.languages == ["en", "fr"])

    let strings = try readPlist(dir.appendingPathComponent("fr.lproj/Localizable.strings"))
    #expect(strings as? [String: String] == ["Hello": "Bonjour"])

    let dict = try #require(readPlist(dir.appendingPathComponent("fr.lproj/Localizable.stringsdict")) as? [String: Any])

    let cars = try #require(dict["%lld cars"] as? [String: Any])
    #expect(cars["NSStringLocalizedFormatKey"] as? String == "%#@xtool_plural@")
    let carsRule = try #require(cars["xtool_plural"] as? [String: String])
    #expect(carsRule["NSStringFormatSpecTypeKey"] == "NSStringPluralRuleType")
    #expect(carsRule["NSStringFormatValueTypeKey"] == "lld")
    #expect(carsRule["one"] == "%lld voiture")
    #expect(carsRule["other"] == "%lld voitures")

    let seats = try #require(dict["%@ has %lld seats"] as? [String: Any])
    #expect(seats["NSStringLocalizedFormatKey"] as? String == "%1$@ a %2$#@seats@")
    let seatsRule = try #require(seats["seats"] as? [String: String])
    #expect(seatsRule["one"] == "%2$lld place")
    #expect(seatsRule["other"] == "%2$lld places")

    let tap = try #require((dict["Tap"] as? [String: Any])?["NSStringDeviceSpecificRuleType"] as? [String: String])
    #expect(tap["ipad"] == "Touchez l'iPad")
    #expect(tap["iphone"] == "Touchez")

    // The source language gets a directory even when every string is its own key.
    #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("en.lproj").path))
}

@Test func firstFormatSpecifier() {
    #expect(StringCatalogCompiler.firstFormatSpecifier(in: "%lld items") == "lld")
    #expect(StringCatalogCompiler.firstFormatSpecifier(in: "100%% of %1$@") == "@")
    #expect(StringCatalogCompiler.firstFormatSpecifier(in: "%#@items@ in %d") == "d")
    #expect(StringCatalogCompiler.firstFormatSpecifier(in: "%.2f km") == "f")
    #expect(StringCatalogCompiler.firstFormatSpecifier(in: "no arguments") == nil)
}

// MARK: - Asset catalogs

@Test func assetCatalogCompilesSupportedAssetsAndSkipsTheRest() async throws {
    let dir = try makeTempDir()
    let catalog = dir.appendingPathComponent("Assets.xcassets")
    try writeJSON(["info": ["author": "xcode", "version": 1]], to: catalog.appendingPathComponent("Contents.json"))

    // A namespaced image with a dark variant, like Image("Cars/red")
    try writeJSON(
        ["info": ["author": "xcode", "version": 1], "properties": ["provides-namespace": true]],
        to: catalog.appendingPathComponent("Cars/Contents.json")
    )
    let imageSet = catalog.appendingPathComponent("Cars/red.imageset")
    try writeJSON([
        "images": [
            ["idiom": "universal", "filename": "red.png"],
            ["idiom": "universal", "filename": "red-dark.png",
             "appearances": [["appearance": "luminosity", "value": "dark"]]],
            ["idiom": "mac", "filename": "red-mac.png"],
        ],
        "info": ["author": "xcode", "version": 1],
    ], to: imageSet.appendingPathComponent("Contents.json"))
    try semiTransparentRedPNG.write(to: imageSet.appendingPathComponent("red.png"))
    try opaqueBluePNG.write(to: imageSet.appendingPathComponent("red-dark.png"))

    try writeJSON([
        "colors": [["idiom": "universal", "color": [
            "color-space": "srgb",
            "components": ["red": "1.000", "green": "0.500", "blue": "0.000", "alpha": "1.000"],
        ]]],
        "info": ["author": "xcode", "version": 1],
    ], to: catalog.appendingPathComponent("AccentColor.colorset/Contents.json"))

    try writeJSON(
        ["data": [["idiom": "universal", "filename": "x.json"]], "info": ["author": "xcode", "version": 1]],
        to: catalog.appendingPathComponent("Config.dataset/Contents.json")
    )
    try Data("{}".utf8).write(to: catalog.appendingPathComponent("Config.dataset/x.json"))

    // Not supported: skipped with a warning instead of failing the build.
    try writeJSON(
        ["images": [["idiom": "universal", "filename": "logo.webp"]], "info": ["author": "xcode", "version": 1]],
        to: catalog.appendingPathComponent("Logo.imageset/Contents.json")
    )
    try writeJSON(
        ["symbols": [["idiom": "universal", "filename": "star.svg"]], "info": ["author": "xcode", "version": 1]],
        to: catalog.appendingPathComponent("Star.symbolset/Contents.json")
    )
    // Not a symbol template.
    try Data("<svg xmlns=\"http://www.w3.org/2000/svg\"/>".utf8)
        .write(to: catalog.appendingPathComponent("Star.symbolset/star.svg"))
    // Its file is missing.
    try writeJSON(
        ["symbols": [["idiom": "universal", "filename": "moon.svg"]], "info": ["author": "xcode", "version": 1]],
        to: catalog.appendingPathComponent("Moon.symbolset/Contents.json")
    )

    let warnings = WarningLog()
    let output = try await AssetCatalogBuilder(
        deploymentTarget: "17.0",
        appIcons: AppIconSelection(),
        warn: { warnings.append($0) }
    ).compile(catalogs: [catalog], into: dir)

    let car = dir.appendingPathComponent("Assets.car")
    #expect(FileManager.default.fileExists(atPath: car.path))
    #expect(output.infoPlistAdditions["NSAccentColorName"] as? String == "AccentColor")
    #expect(output.infoPlistAdditions["CFBundleIcons"] == nil)
    let messages = warnings.messages
    #expect(!messages.contains { $0.contains("Config.dataset") })
    #expect(messages.contains { $0.contains("Logo.imageset") })
    #expect(messages.contains { $0.contains("Star.symbolset") })
    #expect(messages.contains { $0.contains("moon.svg") && $0.contains("Moon.symbolset") })

    #if os(macOS)
    // Ask Apple's own tooling to read the catalog back.
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    process.arguments = ["assetutil", "--info", car.path]
    let pipe = Pipe()
    process.standardOutput = pipe
    try startSynchronously(process)
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
    let entries = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    let names = Set(entries.compactMap { $0["Name"] as? String })
    #expect(names.contains("Cars/red"))
    #expect(names.contains("AccentColor"))
    // Both the light and the dark rendition are there; assetutil names the dark appearance
    // differently across versions (e.g. "NSAppearanceNameDarkAqua", "UIAppearanceDark").
    let red = entries.filter { $0["Name"] as? String == "Cars/red" }
    let hasDark = red.contains { entry in
        entry.values.contains { ($0 as? String)?.localizedCaseInsensitiveContains("dark") == true }
    }
    #expect(red.count >= 2, "\(red)")
    #expect(hasDark, "\(red)")
    #endif
}

private let iconVariants = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Fixtures/IconVariantsProbe/Probe/Assets.xcassets")

@Test func assetCatalogCompilesTheNamedAppIcons() async throws {
    let dir = try makeTempDir()
    let warnings = WarningLog()
    let output = try await AssetCatalogBuilder(
        deploymentTarget: "18.0",
        appIcons: AppIconSelection(primary: "IconPlain", alternates: ["AppIcon", "Missing"]),
        warn: { warnings.append($0) }
    ).compile(catalogs: [iconVariants], into: dir)

    // IconStar is left out without a warning, as in Xcode.
    #expect(warnings.messages.isEmpty)
    #expect(output.outputFiles.map(\.lastPathComponent) == [
        "IconPlain60x60@2x.png", "IconPlain76x76@2x~ipad.png", "Assets.car",
    ])
    let icons = try #require(output.infoPlistAdditions["CFBundleIcons"] as? [String: any Sendable])
    #expect((icons["CFBundlePrimaryIcon"] as? [String: any Sendable])?["CFBundleIconName"] as? String == "IconPlain")
    #expect((icons["CFBundleAlternateIcons"] as? [String: any Sendable])?.keys.sorted() == ["AppIcon"])
    let car = try Data(contentsOf: dir.appendingPathComponent("Assets.car"))
    #expect(!car.contains(Data("IconStar".utf8)))
}

@Test func assetCatalogUsesOneAppIconWhenNoneIsNamed() async throws {
    let warnings = WarningLog()
    let output = try await AssetCatalogBuilder(
        deploymentTarget: "18.0",
        appIcons: AppIconSelection(standaloneIcons: .none),
        warn: { warnings.append($0) }
    ).compile(catalogs: [iconVariants], into: try makeTempDir())
    #expect(warnings.messages.count == 1)
    #expect(warnings.messages.first?.contains("using app icon 'AppIcon'") == true)
    let icons = try #require(output.infoPlistAdditions["CFBundleIcons"] as? [String: any Sendable])
    #expect(icons.keys.sorted() == ["CFBundlePrimaryIcon"])
}

@Test func resourceCompilerCompilesCatalogsIntoTheMainBundleAndResourceBundles() async throws {
    let app = try makeTempDir().appendingPathComponent("App.app")
    // A root resource catalog and a SwiftPM resource bundle of the app's own target.
    let rootStrings = app.appendingPathComponent("Localizable.xcstrings")
    let bundle = app.appendingPathComponent("Root_App.bundle")
    try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
    let bundleStrings = bundle.appendingPathComponent("Widgets.xcstrings")
    for url in [rootStrings, bundleStrings] {
        try Data("""
        {"sourceLanguage": "en", "version": "1.0", "strings": {
          "Hi": {"localizations": {"de": {"stringUnit": {"state": "translated", "value": "Hallo"}}}}
        }}
        """.utf8).write(to: url)
    }

    let product = Plan.Product(
        type: .application,
        product: "App",
        deploymentTarget: "17.0",
        bundleID: "com.example.App",
        infoPlist: [:],
        resources: [],
        mainResourceBundles: ["Root_App.bundle"]
    )
    let additions = try await ResourceCompiler(product: product, warn: { _ in }).compile(productDir: app)

    let fm = FileManager.default
    #expect(fm.fileExists(atPath: app.appendingPathComponent("de.lproj/Localizable.strings").path))
    // the app target's bundle is compiled in place and into the main bundle
    #expect(fm.fileExists(atPath: bundle.appendingPathComponent("de.lproj/Widgets.strings").path))
    #expect(fm.fileExists(atPath: app.appendingPathComponent("de.lproj/Widgets.strings").path))
    // sources are removed
    #expect(!fm.fileExists(atPath: rootStrings.path))
    #expect(!fm.fileExists(atPath: bundleStrings.path))
    #expect(additions["CFBundleLocalizations"] as? [String] == ["de", "en"])
}

/// Entity classes set to "Current Product Module" are in the module of the model's target.
@Test func resourceCompilerFindsTheModuleOfAModel() {
    var product = Plan.Product(
        type: .application, product: "My App", deploymentTarget: "17.0", bundleID: "com.example.Hello",
        infoPlist: [:], resources: []
    )
    let app = URL(fileURLWithPath: "/tmp/My App.app")
    let compiler = ResourceCompiler(product: product, warn: { _ in })
    #expect(compiler.module(ofResourcesIn: app) == "My_App")
    #expect(compiler.module(ofResourcesIn: app.appendingPathComponent("Root_Data-Store.bundle")) == "Data_Store")
    product.modules = ["MyApp", "Data_Store"]
    let planned = ResourceCompiler(product: product, warn: { _ in })
    #expect(planned.module(ofResourcesIn: app) == "MyApp")
    #expect(planned.module(ofResourcesIn: app.appendingPathComponent("My_Root_Data_Store.bundle")) == "Data_Store")
}

// MARK: - Helpers

private final class WarningLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _messages: [String] = []
    var messages: [String] { lock.withLock { _messages } }
    func append(_ message: String) { lock.withLock { _messages.append(message) } }
}

// 3x3 PNGs
private let semiTransparentRedPNG = Data(base64Encoded:
    "iVBORw0KGgoAAAANSUhEUgAAAAMAAAADCAYAAABWKLW/AAAAEUlEQVR4nGP4z8DQAMMMODkADXkNeK6k+GYAAAAASUVORK5CYII="
)!
private let opaqueBluePNG = Data(base64Encoded:
    "iVBORw0KGgoAAAANSUhEUgAAAAMAAAADCAYAAABWKLW/AAAAEElEQVR4nGNgYPj/H4FxcQBL6RHvAs1oSAAAAABJRU5ErkJggg=="
)!

private func makeTempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("xtool-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func writeJSON(_ object: [String: Any], to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: object).write(to: url)
}

private func readPlist(_ url: URL) throws -> Any {
    try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
}

// MARK: - Info.plist build settings

@Test func infoPlistExpandsXcodeBuildSettings() throws {
    let settings = ["PRODUCT_BUNDLE_IDENTIFIER": "com.example.My App", "PRODUCT_MODULE_NAME": "MyApp"]
    let expanded = InfoPlistVariables.expand([
        "CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)",
        "Group": "group.${PRODUCT_BUNDLE_IDENTIFIER:rfc1034identifier}",
        "NSExtension": ["NSExtensionPrincipalClass": "$(PRODUCT_MODULE_NAME).ShareViewController"],
        "Unknown": "$(SOMETHING_ELSE) costs $5",
        "Number": 3,
    ], settings: settings)
    #expect(expanded["CFBundleIdentifier"] as? String == "com.example.My App")
    #expect(expanded["Group"] as? String == "group.com.example.My-App")
    #expect((expanded["NSExtension"] as? [String: Any])?["NSExtensionPrincipalClass"] as? String == "MyApp.ShareViewController")
    #expect(expanded["Unknown"] as? String == "$(SOMETHING_ELSE) costs $5")
    #expect(expanded["Number"] as? Int == 3)
}

#if os(macOS)
/// `Process.run()` from a synchronous context: SwiftBuild (linked into XToolSupport) adds an
/// async `run()` that async tests would otherwise pick, which waits for exit before we read.
private func startSynchronously(_ process: Process) throws {
    try process.run()
}
#endif
