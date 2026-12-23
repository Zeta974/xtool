import Foundation

/// Xcode's `ibtool` command line, as SwiftBuild runs it: `--compile` compiles a XIB,
/// `--compilation-directory` a storyboard, and `--link` copies compiled storyboards into the
/// product, with the same compiler as the converter path (``InterfaceDocument``).
package struct InterfaceBuilderTool: Sendable {
    package struct Result: Sendable {
        package var output = Data()
        package var warnings: [String] = []
    }

    private var arguments: [String]
    private var workingDirectory: URL

    package init(arguments: [String], workingDirectory: URL) {
        self.arguments = arguments
        self.workingDirectory = workingDirectory
    }

    package func run() throws -> Result {
        if arguments.contains("--version") { return Result(output: try Self.version()) }
        if let product = value(of: "--link") {
            try link(inputs(["storyboardc"]), into: product)
            return Result()
        }
        let module = option("--module")
        var warnings: [String] = []
        let translations = translations()
        if let directory = value(of: "--compilation-directory") {
            for storyboard in inputs(["storyboard"]) {
                if let warning = try Self.compile(storyboard, into: directory, module: module) { warnings.append(warning) }
                // `--link` puts them into the product.
                if !translations.isEmpty {
                    let name = storyboard.deletingPathExtension().lastPathComponent
                    try PropertyListSerialization.data(
                        fromPropertyList: translations.mapValues(\.path), format: .binary, options: 0
                    ).write(to: directory.appendingPathComponent("\(name).storyboardc/\(Self.translationsFile)"))
                }
            }
        } else if let output = value(of: "--compile"), let xib = inputs(["xib"]).first {
            do {
                try InterfaceDocument.compile(xib, into: output.deletingLastPathComponent(), module: module)
            } catch {
                throw ToolError("\(xib.lastPathComponent): \(error)")
            }
            try Self.copy(
                translations, named: xib.deletingPathExtension().lastPathComponent, nextTo: output.deletingLastPathComponent()
            )
        } else {
            throw ToolError("xtool's ibtool only compiles storyboards and XIBs, and links compiled storyboards")
        }
        if let info = value(of: "--output-partial-info-plist") {
            try FileManager.default.createDirectory(
                at: info.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try PropertyListSerialization.data(fromPropertyList: [String: String](), format: .xml, options: 0)
                .write(to: info)
        }
        return Result(warnings: warnings)
    }

    private func url(_ path: String) -> URL {
        URL(fileURLWithPath: path, relativeTo: workingDirectory).standardizedFileURL
    }

    private func option(_ name: String) -> String? {
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.endIndex else { return nil }
        return arguments[index + 1]
    }

    private func value(of name: String) -> URL? { option(name).map(url) }

    /// The document's `.strings` files by language: `--companion-strings-file fr:<path>`, once for each.
    private func translations() -> [String: URL] {
        var translations: [String: URL] = [:]
        for (option, value) in zip(arguments, arguments.dropFirst()) where option == "--companion-strings-file" {
            guard let colon = value.firstIndex(of: ":") else { continue }
            translations[String(value[..<colon])] = url(String(value[value.index(after: colon)...]))
        }
        return translations
    }

    /// Where a compiled storyboard says which translations it has, until it's linked.
    private static let translationsFile = "StringsFiles.plist"

    /// Copies translations as they are to `<lang>.lproj/<name>.strings`, beside the `Base.lproj` at `folder`.
    private static func copy(_ translations: [String: URL], named name: String, nextTo folder: URL) throws {
        let root = folder.pathExtension == "lproj" ? folder.deletingLastPathComponent() : folder
        for (language, strings) in translations {
            let directory = root.appendingPathComponent("\(language).lproj", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(contentsOf: strings).write(to: directory.appendingPathComponent("\(name).strings"))
        }
    }

    /// The files to compile or link; option values never have these extensions.
    private func inputs(_ extensions: Set<String>) -> [URL] {
        arguments.filter { !$0.hasPrefix("-") }.map(url).filter { extensions.contains($0.pathExtension) }
    }

    /// Compiles one storyboard. A launch screen that uses more than xtool can compile becomes
    /// a plain one in the same background color, and the returned warning says so: without
    /// any launch screen iOS would letterbox the app.
    private static func compile(_ storyboard: URL, into directory: URL, module: String?) throws -> String? {
        do {
            try InterfaceDocument.compile(storyboard, into: directory, module: module)
            return nil
        } catch let error as StoryboardError {
            let document = try InterfaceDocument(contentsOf: storyboard)
            guard document.element.attributes["launchScreen"] == "YES" else {
                throw ToolError("\(storyboard.lastPathComponent): \(error)")
            }
            let name = storyboard.deletingPathExtension().lastPathComponent
            for keepsColor in [true, false] {
                guard let files = try? StoryboardCompiler(document: document.plainLaunchScreen(keepsColor: keepsColor)).compile()
                else { continue }
                try InterfaceDocument.write(files, to: directory.appendingPathComponent("\(name).storyboardc"))
                return "\(storyboard.lastPathComponent): shown without its content, only the background (\(error))"
            }
            throw ToolError("\(storyboard.lastPathComponent): \(error)")
        }
    }

    /// Copies `[<lang>.lproj/]<Name>.storyboardc` into the product, as `ibtool --link` does.
    private func link(_ storyboards: [URL], into product: URL) throws {
        let fileManager = FileManager.default
        for storyboard in storyboards {
            let folder = storyboard.deletingLastPathComponent().lastPathComponent
            let destination = folder.hasSuffix(".lproj")
                ? product.appendingPathComponent(folder, isDirectory: true) : product
            try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
            let output = destination.appendingPathComponent(storyboard.lastPathComponent)
            if fileManager.fileExists(atPath: output.path) { try fileManager.removeItem(at: output) }
            try fileManager.copyItem(at: storyboard, to: output)
            let translationsFile = output.appendingPathComponent(Self.translationsFile)
            guard let data = try? Data(contentsOf: translationsFile) else { continue }
            let paths = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String] ?? [:]
            try Self.copy(
                paths.mapValues { URL(fileURLWithPath: $0) },
                named: storyboard.deletingPathExtension().lastPathComponent, nextTo: destination
            )
            try fileManager.removeItem(at: translationsFile)
        }
    }

    /// `ibtool --version --output-format xml1`, which SwiftBuild asks first.
    private static func version() throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: ["com.apple.ibtool.version": [
                "bundle-version": "24506", "short-bundle-version": "26.3",
            ]],
            format: .xml, options: 0
        )
    }

    package struct ToolError: Error, CustomStringConvertible {
        package var description: String
        init(_ description: String) { self.description = description }
    }
}

extension InterfaceDocument {
    /// This storyboard's initial view controller with an empty view.
    func plainLaunchScreen(keepsColor: Bool) throws -> InterfaceDocument {
        let document = element
        func find(_ element: Element, _ matches: (Element) -> Bool) -> Element? {
            if matches(element) { return element }
            for child in element.children {
                if let found = find(child, matches) { return found }
            }
            return nil
        }
        let initial = document.attributes["initialViewController"]
        let controller = find(document) { initial != nil && $0.attributes["id"] == initial }
        let view = controller?.child("view", key: "view")
        let controllerID = initial ?? "xtool-lp-vc"
        let color = (keepsColor ? view?.child("color", key: "backgroundColor") : nil) ?? Element(
            name: "color",
            attributes: [
                "key": "backgroundColor", "xcode11CocoaTouchSystemColor": "systemBackgroundColor",
                "cocoaTouchSystemColor": "whiteColor",
            ],
            children: []
        )
        let plainView = Element(
            name: "view",
            attributes: ["key": "view", "contentMode": "scaleToFill", "id": view?.attributes["id"] ?? "xtool-lp-vw"],
            children: [
                view?.child("rect", key: "frame") ?? Element(
                    name: "rect", attributes: ["key": "frame", "x": "0.0", "y": "0.0", "width": "393", "height": "852"],
                    children: []
                ),
                Element(
                    name: "autoresizingMask",
                    attributes: ["key": "autoresizingMask", "widthSizable": "YES", "heightSizable": "YES"], children: []
                ),
                color,
            ]
        )
        let object = Element(
            name: "viewController", attributes: ["id": controllerID, "sceneMemberID": "viewController"],
            children: [plainView]
        )
        let scene = Element(name: "scene", attributes: [:], children: [
            Element(name: "objects", attributes: [:], children: [object]),
        ])
        return try InterfaceDocument(element: Element(
            name: "document",
            attributes: [
                "type": "com.apple.InterfaceBuilder3.CocoaTouch.Storyboard.XIB", "version": "3.0",
                "useAutolayout": "YES", "launchScreen": "YES", "useSafeAreas": "YES",
                "initialViewController": controllerID,
            ],
            children: [Element(name: "scenes", attributes: [:], children: [scene])]
                + document.children.filter { $0.name == "resources" }
        ), isBase: isBase)
    }
}
