import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A Core Data model as Xcode's model editor saves it: the `contents` XML file inside a
/// `.xcdatamodel` folder. Several versions of a model live in one `.xcdatamodeld` folder,
/// whose `.xccurrentversion` names the current one.
///
/// Every element keeps all of its XML attributes, so attributes this reader doesn't know
/// about yet are still available to the compiler.
struct CoreDataModel: Sendable, Equatable {
    /// The `<model>` element's attributes (`sourceLanguage`, `userDefinedModelVersionIdentifier`, ...).
    var attributes: [String: String]
    var entities: [Entity]
    /// Fetch request templates (`<fetchRequest>` directly under `<model>`).
    var fetchRequests: [Element]
    var configurations: [Configuration]

    struct Entity: Sendable, Equatable {
        var attributes: [String: String]
        /// Attributes, relationships and fetched properties, in file order.
        var properties: [Property]
        var fetchIndexes: [Element]
        /// Each constraint is a list of property names that must be unique together.
        var uniquenessConstraints: [[String]]
        var userInfo: [UserInfoEntry]

        var name: String { attributes["name"] ?? "" }
        var representedClassName: String? { attributes["representedClassName"] }
        var parentEntity: String? { attributes["parentEntity"] }
        var isAbstract: Bool { attributes["isAbstract"] == "YES" }
        /// `class` (Class Definition), `category` (Category/Extension) or nil (Manual/None).
        var codeGenerationType: String? { attributes["codeGenerationType"] }
    }

    struct Property: Sendable, Equatable {
        enum Kind: String, Sendable, Equatable {
            case attribute
            case relationship
            case fetchedProperty
        }

        var kind: Kind
        var attributes: [String: String]
        var userInfo: [UserInfoEntry]
        /// The fetch request of a fetched property.
        var fetchRequest: Element?

        var name: String { attributes["name"] ?? "" }
        var isOptional: Bool { attributes["optional"] == "YES" }
        var isTransient: Bool { attributes["transient"] == "YES" }
        var attributeType: String? { attributes["attributeType"] }
        var usesScalarValueType: Bool? { attributes["usesScalarValueType"].map { $0 == "YES" } }
        var isToMany: Bool { attributes["toMany"] == "YES" }
        var isOrdered: Bool { attributes["ordered"] == "YES" }
        var destinationEntity: String? { attributes["destinationEntity"] }
    }

    struct Configuration: Sendable, Equatable {
        var attributes: [String: String]
        var memberEntities: [String]

        var name: String { attributes["name"] ?? "" }
    }

    /// Any other element: its attributes and child elements.
    struct Element: Sendable, Equatable {
        var name: String
        var attributes: [String: String]
        var children: [Element]
        /// The character data directly inside the element.
        var text = ""
    }

    struct UserInfoEntry: Sendable, Equatable {
        var key: String
        var value: String
    }

    func entity(named name: String) -> Entity? {
        entities.first { $0.name == name }
    }
}

struct CoreDataModelError: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

// MARK: - Reading

extension CoreDataModel {
    /// Reads a `.xcdatamodel` folder (or its `contents` file).
    init(contentsOf url: URL) throws {
        let file = url.pathExtension == "xcdatamodel" ? url.appendingPathComponent("contents") : url
        try self.init(data: Data(contentsOf: file))
    }

    init(data: Data) throws {
        let root = try XMLTree.parse(data)
        guard root.name == "model" else {
            throw CoreDataModelError("expected a <model> element, found <\(root.name)>")
        }
        attributes = root.attributes
        entities = root.children.filter { $0.name == "entity" }.map(Self.entity)
        fetchRequests = root.children.filter { $0.name == "fetchRequest" }
        configurations = root.children.filter { $0.name == "configuration" }.map {
            Configuration(
                attributes: $0.attributes,
                memberEntities: $0.children.filter { $0.name == "memberEntity" }.compactMap { $0.attributes["name"] }
            )
        }
    }

    private static func entity(_ element: Element) -> Entity {
        var properties: [Property] = []
        var fetchIndexes: [Element] = []
        var constraints: [[String]] = []
        for child in element.children {
            switch child.name {
            case "attribute", "relationship", "fetchedProperty":
                properties.append(Property(
                    kind: Property.Kind(rawValue: child.name)!,
                    attributes: child.attributes,
                    userInfo: userInfo(of: child),
                    fetchRequest: child.children.first { $0.name == "fetchRequest" }
                ))
            case "fetchIndex":
                fetchIndexes.append(child)
            case "uniquenessConstraints":
                for constraint in child.children where constraint.name == "uniquenessConstraint" {
                    constraints.append(constraint.children.compactMap { $0.attributes["value"] })
                }
            default:
                break
            }
        }
        return Entity(
            attributes: element.attributes,
            properties: properties,
            fetchIndexes: fetchIndexes,
            uniquenessConstraints: constraints,
            userInfo: userInfo(of: element)
        )
    }

    private static func userInfo(of element: Element) -> [UserInfoEntry] {
        element.children.filter { $0.name == "userInfo" }.flatMap(\.children).compactMap { entry in
            guard let key = entry.attributes["key"] else { return nil }
            return UserInfoEntry(key: key, value: entry.attributes["value"] ?? "")
        }
    }
}

/// A versioned model: a `.xcdatamodeld` folder holding one `.xcdatamodel` per version.
struct CoreDataModelBundle: Sendable {
    var url: URL
    /// Version names (without `.xcdatamodel`), sorted like Xcode lists them.
    var versions: [String]
    var currentVersion: String

    var name: String { url.deletingPathExtension().lastPathComponent }

    init(url: URL) throws {
        self.url = url
        let suffix = ".xcdatamodel"
        let versions = try FileManager.default.contentsOfDirectory(atPath: url.path)
            .filter { $0.hasSuffix(suffix) }
            .map { String($0.dropLast(suffix.count)) }
            .sorted()
        guard !versions.isEmpty else {
            throw CoreDataModelError("\(url.lastPathComponent) contains no .xcdatamodel")
        }
        self.versions = versions
        let modelName = url.deletingPathExtension().lastPathComponent
        let marker = url.appendingPathComponent(".xccurrentversion")
        let named = (try? Data(contentsOf: marker))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
            .flatMap { $0["_XCCurrentVersionName"] as? String }
            .map { $0.hasSuffix(suffix) ? String($0.dropLast(suffix.count)) : $0 }
        if let named, versions.contains(named) {
            currentVersion = named
        } else if versions.contains(modelName) {
            currentVersion = modelName
        } else {
            currentVersion = versions[0]
        }
    }

    func versionURL(_ version: String) -> URL {
        url.appendingPathComponent("\(version).xcdatamodel")
    }

    func model(_ version: String) throws -> CoreDataModel {
        try CoreDataModel(contentsOf: versionURL(version))
    }
}

/// A small DOM built with `XMLParser`.
enum XMLTree {
    static func parse(_ data: Data) throws -> CoreDataModel.Element {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), let root = delegate.root else {
            let reason = parser.parserError.map { "\($0)" } ?? "unknown error"
            throw CoreDataModelError("invalid model XML: \(reason)")
        }
        return root
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var stack: [CoreDataModel.Element] = []
        var root: CoreDataModel.Element?

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            stack.append(.init(name: elementName, attributes: attributeDict, children: []))
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard !stack.isEmpty else { return }
            stack[stack.count - 1].text += string
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            guard let element = stack.popLast() else { return }
            if stack.isEmpty {
                root = element
            } else {
                stack[stack.count - 1].children.append(element)
            }
        }
    }
}
