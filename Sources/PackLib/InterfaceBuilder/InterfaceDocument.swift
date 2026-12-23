import Foundation

/// A storyboard or XIB, with what its elements refer to.
struct InterfaceDocument {
    typealias Element = CoreDataModel.Element

    enum Kind { case storyboard, xib }

    let element: Element
    let kind: Kind
    let resources: Resources
    /// The app's module (`ibtool --module`), for custom classes that belong to the target.
    let module: String?
    /// Whether this is the document in `Base.lproj`, whose texts the `.strings` of other languages translate.
    let isBase: Bool

    init(contentsOf url: URL, module: String? = nil) throws {
        try self.init(
            element: XMLTree.parse(Data(contentsOf: url)), module: module,
            isBase: url.deletingLastPathComponent().lastPathComponent == "Base.lproj"
        )
    }

    init(element: Element, module: String? = nil, isBase: Bool = false) throws {
        self.element = element
        self.isBase = isBase
        self.module = module
        switch element.attributes["type"] {
        case "com.apple.InterfaceBuilder3.CocoaTouch.Storyboard.XIB" where element.name == "document": kind = .storyboard
        case "com.apple.InterfaceBuilder3.CocoaTouch.XIB" where element.name == "document": kind = .xib
        default: throw StoryboardError.unsupported("not an iOS storyboard or XIB")
        }
        for (attribute, value) in element.attributes {
            switch attribute {
            case "type", "version", "toolsVersion", "targetRuntime", "propertyAccessControl", "launchScreen",
                 "useTraitCollections", "useSafeAreas", "colorMatched", "initialViewController":
                continue
            case "useAutolayout" where value == "YES":
                continue
            default:
                throw StoryboardError.unsupported("document attribute \(attribute)=\"\(value)\"")
            }
        }
        for child in element.children {
            // `customFonts` lists the fonts Interface Builder found; the font elements name them again.
            guard ["device", "dependencies", "scenes", "objects", "resources", "customFonts", "color",
                   "inferredMetricsTieBreakers", "simulatedMetricsContainer"].contains(child.name)
            else { throw StoryboardError.unsupported("<\(child.name)> in the document") }
        }
        resources = Resources(element.child("resources"))
    }

    /// The run-time name of the class an element's Custom Class field sets.
    func customClassName(of element: Element) throws -> String? {
        guard let name = element.attributes["customClass"] else { return nil }
        let isTargetModule = element.attributes["customModuleProvider"] == "target"
        guard let module = isTargetModule ? module ?? element.attributes["customModule"] : element.attributes["customModule"]
        else { return name }
        guard (module + name).allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else {
            throw StoryboardError.unsupported("the class name \(module).\(name)")
        }
        return "_TtC\(module.utf8.count)\(module)\(name.utf8.count)\(name)"
    }
}

extension InterfaceDocument {
    /// The compiled files of a `.storyboard` or `.xib`, by path next to it.
    @discardableResult
    static func compile(_ source: URL, module: String? = nil) throws -> [String: Data] {
        let document = try InterfaceDocument(contentsOf: source, module: module)
        let name = source.deletingPathExtension().lastPathComponent
        switch document.kind {
        case .storyboard:
            let files = try StoryboardCompiler(document: document).compile()
            return Dictionary(uniqueKeysWithValues: files.map { ("\(name).storyboardc/\($0.key)", $0.value) })
        case .xib:
            return ["\(name).nib": try XIBCompiler(document: document).compile()]
        }
    }

    /// Compiles `source` into `<Name>.storyboardc` or `<Name>.nib` inside `directory`.
    static func compile(_ source: URL, into directory: URL, module: String? = nil) throws {
        let files = try compile(source, module: module)
        // Scenes that are gone now.
        let name = source.deletingPathExtension().lastPathComponent
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(name).storyboardc"))
        try write(files, to: directory)
    }

    /// Writes files by their paths inside `directory`.
    static func write(_ files: [String: Data], to directory: URL) throws {
        for (path, data) in files {
            let url = directory.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
    }
}

/// Named colors defined in the document's `<resources>`.
struct Resources {
    var namedColors: [String: CoreDataModel.Element] = [:]

    init(_ element: CoreDataModel.Element?) {
        for child in element?.children ?? [] where child.name == "namedColor" {
            if let name = child.attributes["name"], let color = child.child("color") { namedColors[name] = color }
        }
    }
}

enum StoryboardError: Error, CustomStringConvertible {
    case unsupported(String)
    case invalid(String)

    var description: String {
        switch self {
        case .unsupported(let what): "not supported yet: \(what)"
        case .invalid(let what): "invalid document: \(what)"
        }
    }
}

extension CoreDataModel.Element {
    func child(_ name: String, key: String? = nil) -> Self? {
        children.first { $0.name == name && (key == nil || $0.attributes["key"] == key) }
    }

    /// Whether `matches` holds for the element or anything in it.
    func contains(where matches: (Self) -> Bool) -> Bool {
        matches(self) || children.contains { $0.contains(where: matches) }
    }
}

/// The attributes and children of an element. All of them have to be taken by the code that archives the
/// element, so that nothing Xcode would archive is dropped silently.
final class ElementReader {
    typealias Element = CoreDataModel.Element

    let element: Element
    private var remaining: Set<String>
    private var children: [Element]

    /// Attributes that only matter in Interface Builder.
    private static let editorAttributes: Set<String> = [
        "id", "key", "userLabel", "fixedFrame", "ambiguous", "misplaced", "verifyAmbiguity", "sceneMemberID", "colorLabel",
    ]

    init(_ element: Element, ignoring ignored: Set<String> = []) {
        self.element = element
        remaining = Set(element.attributes.keys).subtracting(Self.editorAttributes).subtracting(ignored)
        children = element.children
    }

    func string(_ name: String) -> String? {
        remaining.remove(name)
        return element.attributes[name]
    }

    /// A text: an attribute or, if it has line breaks, a `<string>` element. ibtool skips those with nothing but spaces.
    func text(_ name: String) -> String? {
        if let text = string(name) { return text }
        guard let text = child("string", key: name)?.text, text.contains(where: { !$0.isWhitespace }) else { return nil }
        return text
    }

    /// Whether ibtool puts the text of a `<string>` element together from pieces, which makes it a mutable string.
    func isInPieces(_ name: String) -> Bool {
        element.attributes[name] == nil && element.child("string", key: name)?.text.utf8.count ?? 0 > 300
    }

    func number(_ name: String) throws -> Double? {
        guard let text = string(name) else { return nil }
        guard let value = Double(text) else { throw invalid(name, text) }
        return value
    }

    func integer(_ name: String) throws -> Int64? {
        guard let text = string(name) else { return nil }
        guard let value = Int64(text) else { throw invalid(name, text) }
        return value
    }

    func bool(_ name: String, default fallback: Bool) throws -> Bool {
        switch string(name) {
        case nil: return fallback
        case "YES": return true
        case "NO": return false
        case let text?: throw invalid(name, text)
        }
    }

    /// The UIKit value of an enumeration's Interface Builder name.
    func value(_ name: String, in names: [String: Int], default fallback: Int) throws -> Int {
        guard let text = string(name) else { return fallback }
        guard let value = names[text] else {
            throw StoryboardError.unsupported("<\(element.name)> \(name)=\"\(text)\"")
        }
        return value
    }

    /// Takes the child element with this name (and key).
    func child(_ name: String, key: String? = nil) -> Element? {
        guard let index = children.firstIndex(where: { $0.name == name && (key == nil || $0.attributes["key"] == key) })
        else { return nil }
        return children.remove(at: index)
    }

    /// Takes all child elements with this name.
    @discardableResult
    func all(_ name: String) -> [Element] {
        defer { children.removeAll { $0.name == name } }
        return children.filter { $0.name == name }
    }

    func skip(keys: Set<String>) {
        children.removeAll { keys.contains($0.attributes["key"] ?? "") }
    }

    /// Sides or coordinates of a geometry element such as `<rect>` and `<inset>`.
    func geometry(_ name: String, key: String, _ fields: [String]) throws -> [Double]? {
        guard let child = child(name, key: key) else { return nil }
        return try fields.map { field in
            guard let text = child.attributes[field], let value = Double(text) else {
                throw StoryboardError.invalid("<\(name)> without \(field)")
            }
            return value
        }
    }

    func finish() throws {
        if let name = remaining.min() {
            throw StoryboardError.unsupported("<\(element.name)> attribute \(name)=\"\(element.attributes[name] ?? "")\"")
        }
        if let child = children.first {
            throw StoryboardError.unsupported("<\(child.name) key=\"\(child.attributes["key"] ?? "")\"> in <\(element.name)>")
        }
    }

    private func invalid(_ name: String, _ text: String) -> StoryboardError {
        .invalid("<\(element.name)> \(name)=\"\(text)\"")
    }
}
