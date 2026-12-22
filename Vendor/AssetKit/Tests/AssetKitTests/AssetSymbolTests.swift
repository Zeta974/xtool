import Foundation
import Testing
@testable import AssetKit

/// The expected files and names are actool's (Xcode 26.6), from the AssetNamesProbe reference.
@Suite struct AssetSymbolTests {
    @Test(arguments: [
        ("logo", "logo"), ("my-icon", "myIcon"), ("With Spaces", "withSpaces"), ("snake_case_name", "snakeCaseName"),
        ("HTTPLogo", "httpLogo"), ("iPhone", "iPhone"), ("IPhone-Pro", "iPhonePro"), ("iOS17", "iOS17"),
        ("AB12c", "ab12C"), ("ABc1D", "aBc1D"), ("IMG_1234_a", "img1234A"), ("v1.2.3", "v123"), ("icon@2x", "icon2X"),
        // Capitals and digits only.
        ("ABC", "ABC"), ("UPPER_CASE", "UPPER_CASE"), ("X1Y2", "X_1_Y_2"), ("1-2", "_1_2"), ("500", "_500"), ("3dots", "_3Dots"),
        // Suffixes.
        ("BackgroundImage", "background"), ("TabBarColor", "tabBar"), ("AImageColor", "A"), ("ImageImage", "image"),
        ("MY_IMAGE", "MY"), ("Images", "images"), ("Image1", "image1"),
        // Keywords and names that need an underscore.
        ("Class", "`class`"), ("_private", "`private`"), ("Type", "type"), ("async", "async"), ("nan", "_nan"),
        // Other letters and digits.
        ("Éa", "éa"), ("ÉCOLE", "ÉCOLE"), ("日本Logo", "日本Logo"), ("日本A", "日本a"), ("a日B", "a日b"), ("日本語1", "日本語1"),
        ("1日本", "_1日本"), ("Ⅷ", "ⅷ"), ("²two", "²Two"), ("٣a", "٣A"), ("🚀rocket", "rocket"), ("a🚀b", "aB"),
    ])
    func swiftNames(name: String, expected: String) {
        #expect(AssetSymbolName.value(name) == expected)
    }

    @Test(arguments: ["---", "_", "❤️", "👨‍👩‍👧"])
    func namesWithoutLetters(name: String) {
        #expect(AssetSymbolName.value(name) == nil)
        #expect(AssetSymbolName.objectiveC(name) == nil)
    }

    @Test(arguments: [
        ("lower space", "LowerSpace"), ("IMG_1234_a", "IMG1234A"), ("LogoColor", "Logo"), ("1ABC", "_1_ABC"),
        ("Type", "`Type`"), ("Class", "Class"), ("éB", "ÉB"),
    ])
    func namespaces(name: String, expected: String) {
        #expect(AssetSymbolName.namespace(name) == expected)
    }

    @Test(arguments: [
        ("Space/TintColor", "SpaceTintColor"), ("UPPER_CASE", "_UPPER_CASE"), ("ABC", "ABC"), ("2x", "2X"),
        ("été", "t"), ("ÉCOLE", "ÉCOLE"), ("日本", nil),
    ])
    func objectiveCNames(name: String, expected: String?) {
        #expect(AssetSymbolName.objectiveC(name) == expected)
    }

    @Test func assetsOfSomeDevicesAreOptional() throws {
        let idioms = [
            "iphone": ["iphone"], "ipad": ["ipad"], "both": ["iphone", "ipad"], "universal-ipad": ["universal", "ipad"],
            "mac": ["mac"], "iphone-mac": ["iphone", "mac"], "tv": ["tv"], "watch": ["watch"], "vision": ["vision"],
            "car": ["car"], "all-idioms": ["iphone", "ipad", "mac", "tv", "watch", "vision", "car"], "none": [],
        ]
        var images = ["logo": ["universal"], "Space/Class": ["universal"], "Pad/ipad-x": ["ipad"], "Pad/class-x": ["ipad"]]
        var colors = ["brand": ["universal"], "red": ["ipad"], "Pad/ipad-y": ["ipad"], "Pad/class-y": ["ipad"]]
        for (name, idioms) in idioms {
            images[name + "-x"] = idioms
            colors[name + "-y"] = idioms
        }
        let catalog = try makeCatalog(images: images, colors: colors, namespaces: ["Space", "Pad"])
        let symbols = try AssetSymbolGenerator(
            catalogs: [catalog], deploymentTarget: "16.0", bundleIdentifier: "com.example.Hello", generatesExtensions: true
        )
        #expect(try symbols.swiftSource() == reference("devices.swift"))
        // actool doesn't always write assets with one name in different folders in the same order.
        #expect(try blocks(symbols.objectiveCHeader()) == blocks(reference("devices.h")))

        // Without the extensions there are no optional names.
        let plain = try AssetSymbolGenerator(
            catalogs: [catalog], deploymentTarget: "16.0", bundleIdentifier: "com.example.Hello"
        ).swiftSource()
        #expect(plain.contains("static let bothX = ImageResource(name: \"both-x\", bundle: resourceBundle)"))
        #expect(!plain.contains("ipadX"))
        #expect(!plain.contains("thinnable"))

        // An asset for the iPhone is there on all devices of an iPhone app.
        let phone = try AssetSymbolGenerator(
            catalogs: [catalog], deploymentTarget: "16.0", targetDevices: [.iphone], bundleIdentifier: "com.example.Hello"
        ).swiftSource()
        #expect(phone.contains("static let iphoneX = "))
        #expect(!phone.contains("ipadX"))
    }

    @Test func usesTheSystemsResourceTypesFromIOS17() throws {
        let universal = ["universal"]
        let catalog = try makeCatalog(
            images: ["logo": universal, "Space/x": universal, "red": universal],
            colors: ["brand": universal, "red": universal, "Space/tint": universal],
            namespaces: ["Space", "Empty"]
        )
        var symbols = try AssetSymbolGenerator(
            catalogs: [catalog], deploymentTarget: "17.0", bundleIdentifier: "com.example.Hello", generatesExtensions: true
        )
        #expect(try symbols.swiftSource() == reference("ios17.swift"))

        symbols.resourceBundle = .containingBundle
        #expect(!symbols.swiftSource().contains("SWIFT_PACKAGE"))
        symbols.generatesWarnings = false
        #expect(!symbols.swiftSource().contains("#warning"))
        symbols.frameworks = [.swiftUI]
        #expect(!symbols.swiftSource().contains("UIKit"))
    }

    @Test func warnsAboutNamesThatClash() throws {
        let universal = ["universal"]
        let first = try makeCatalog(
            images: ["my-icon": universal, "myIcon": universal, "all": universal, "A b/x": universal, "a-B/y": universal,
                     "ABC": universal, "ABC/z": universal],
            colors: [:],
            namespaces: ["A b", "a-B", "ABC"]
        )
        let second = try makeCatalog(images: ["my-icon": universal], colors: [:], namespaces: [])
        let source = try AssetSymbolGenerator(
            catalogs: [first, second], deploymentTarget: "17.0", bundleIdentifier: "com.example.Hello"
        ).swiftSource()
        let warnings = source.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("#warning") }
        #expect(warnings == [
            #"#warning("The \"a-B\" namespace resolves to the symbol \"AB\" which already exists. Try renaming the namespace.")"#,
            #"#warning("The \"all\" image asset name resolves to a disallowed symbol \"all\". Try renaming the asset.")"#,
            #"#warning("The \"myIcon\" image asset name resolves to the symbol \"myIcon\" which already exists. "#
                + #"Try renaming the asset.")"#,
        ])
        // A namespace hides an image with its name.
        #expect(source.contains("enum ABC {"))
        #expect(!source.contains("static let ABC"))
    }

    // MARK: - Helpers

    private func blocks(_ header: String) -> [String] {
        header.components(separatedBy: "\n\n").sorted()
    }

    private func reference(_ name: String) throws -> String {
        let url = try #require(Bundle.module.url(
            forResource: name, withExtension: "txt", subdirectory: "Fixtures/AssetSymbols"
        ))
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// A catalog of images and colors with entries for these idioms.
    private func makeCatalog(
        images: [String: [String]], colors: [String: [String]], namespaces: [String]
    ) throws -> URL {
        let catalog = FileManager.default.temporaryDirectory
            .appendingPathComponent("AssetSymbolTests-\(UUID().uuidString)/Assets.xcassets")
        func write(_ json: String, to folder: String) throws {
            let url = catalog.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data(json.utf8).write(to: url.appendingPathComponent("Contents.json"))
        }
        for name in namespaces {
            try write(#"{"properties": {"provides-namespace": true}}"#, to: name)
        }
        for (name, idioms) in images {
            let entries = idioms.map { #"{"idiom": "\#($0)", "filename": "image.png"}"# }.joined(separator: ", ")
            try write(#"{"images": [\#(entries)]}"#, to: name + ".imageset")
        }
        for (name, idioms) in colors {
            let entries = idioms.map { #"{"idiom": "\#($0)", "color": {"platform": "ios", "reference": "labelColor"}}"# }
                .joined(separator: ", ")
            try write(#"{"colors": [\#(entries)]}"#, to: name + ".colorset")
        }
        return catalog
    }
}
