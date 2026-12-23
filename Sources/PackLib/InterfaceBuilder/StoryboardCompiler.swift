import Foundation

/// Compiles an iOS storyboard to a `.storyboardc` folder the way Xcode 26's `ibtool` does.
///
/// Covers one view controller whose views are plain views, labels, image views and stack views,
/// with colors, Auto Layout constraints and the safe area. Xcode encodes nibs of plain views
/// itself (its "local nib encoder") and hands the others to UIKit in a simulator; `ViewNib`
/// reproduces both. Anything else throws `StoryboardError.unsupported`.
struct StoryboardCompiler {
    typealias Element = CoreDataModel.Element

    let document: Element

    init(contentsOf url: URL) throws {
        document = try XMLTree.parse(Data(contentsOf: url))
    }

    init(document: Element) {
        self.document = document
    }

    /// The files of the compiled `.storyboardc`, by path inside it.
    func compile() throws -> [String: Data] { // swiftlint:disable:this cyclomatic_complexity
        guard document.name == "document",
              document.attributes["type"] == "com.apple.InterfaceBuilder3.CocoaTouch.Storyboard.XIB"
        else { throw StoryboardError.unsupported("not an iOS storyboard") }
        for (attribute, value) in document.attributes {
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
        let scenes = document.child("scenes")?.children.filter { $0.name == "scene" } ?? []
        guard let initialID = document.attributes["initialViewController"] else {
            throw StoryboardError.unsupported("a storyboard without an initial view controller")
        }
        guard scenes.count == 1 else { throw StoryboardError.unsupported("\(scenes.count) scenes") }
        let objects = scenes[0].child("objects")?.children ?? []
        var controller: Element?
        for object in objects {
            switch object.name {
            case "viewController": controller = object
            case "placeholder" where object.attributes["placeholderIdentifier"] == "IBFirstResponder": continue
            default: throw StoryboardError.unsupported("scene object <\(object.name)>")
            }
        }
        guard let controller, controller.attributes["id"] == initialID else {
            throw StoryboardError.unsupported("the initial view controller isn't a plain view controller")
        }
        for (attribute, value) in controller.attributes where !["id", "sceneMemberID"].contains(attribute) {
            throw StoryboardError.unsupported("view controller attribute \(attribute)=\"\(value)\"")
        }
        let viewControllerChildren = controller.children.filter { $0.name != "extendedEdge" }
        guard viewControllerChildren.count == 1, let rootView = viewControllerChildren.first,
              rootView.name == "view", rootView.attributes["key"] == "view", let viewID = rootView.attributes["id"]
        else { throw StoryboardError.unsupported("view controller content other than its view") }

        let resources = Resources(document.child("resources"))
        let controllerName = "UIViewController-\(initialID)"
        let viewNibName = "\(initialID)-view-\(viewID)"
        let controllerNib = ViewControllerNib(nibName: viewNibName).archive()
        let viewNib = try ViewNib(rootView: rootView, resources: resources).archive()

        // Each use of the controller's name is its own string object in Xcode's file.
        let info = PlistNode.dictionary(CFHashOrder.order([
            "UIStoryboardVersion", "UIViewControllerIdentifiersToNibNames", "UIStoryboardDesignatedEntryPointIdentifier",
        ]).map { key -> (PlistNode, PlistNode) in
            switch key {
            case "UIStoryboardVersion": (.string(key), .integer(1))
            case "UIViewControllerIdentifiersToNibNames":
                (.string(key), .dictionary([
                    (.string(controllerName, identity: 1), .string(controllerName, identity: 2)),
                ]))
            default: (.string(key), .string(controllerName, identity: 3))
            }
        })
        return [
            "Info.plist": BinaryPlistWriter.data(info),
            "\(controllerName).nib": controllerNib.encode(),
            "\(viewNibName).nib": viewNib.encode(),
        ]
    }
}

extension StoryboardCompiler {
    /// Compiles `source` (`<Name>.storyboard`) into `<Name>.storyboardc` inside `directory`,
    /// like `ibtool --compile` followed by `ibtool --link`.
    @discardableResult
    static func compileStoryboard(at source: URL, into directory: URL) throws -> URL {
        let files = try StoryboardCompiler(contentsOf: source).compile()
        let output = directory.appendingPathComponent(source.deletingPathExtension().lastPathComponent + ".storyboardc")
        try write(files, to: output)
        return output
    }

    static func write(_ files: [String: Data], to output: URL) throws {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: output)
        try fileManager.createDirectory(at: output, withIntermediateDirectories: true)
        for (name, data) in files {
            try data.write(to: output.appendingPathComponent(name))
        }
    }
}

enum StoryboardError: Error, CustomStringConvertible {
    case unsupported(String)
    case invalid(String)

    var description: String {
        switch self {
        case .unsupported(let what): "not supported yet: \(what)"
        case .invalid(let what): "invalid storyboard: \(what)"
        }
    }
}

extension CoreDataModel.Element {
    func child(_ name: String, key: String? = nil) -> Self? {
        children.first { $0.name == name && (key == nil || $0.attributes["key"] == key) }
    }
}

// MARK: - Archiving helpers

/// Builds nib objects the way Xcode's encoders do: equal strings, numbers, colors, fonts and
/// images are shared.
final class NibObjectFactory {
    typealias Object = NibArchive.Object
    typealias Value = NibArchive.Value

    /// Whether UIKit archives the nib in a simulator, rather than Xcode's local nib encoder.
    private let usesUIKit: Bool
    private var sharedObjects: [String: Object] = [:]

    init(usesUIKit: Bool = false) {
        self.usesUIKit = usesUIKit
    }

    func shared(_ key: String, _ make: () -> Object) -> Value {
        if let existing = sharedObjects[key] { return .object(existing) }
        let object = make()
        sharedObjects[key] = object
        return .object(object)
    }

    func string(_ value: String) -> Value {
        shared("string \(value)") { Object("NSString", [("NS.bytes", .data(Data(value.utf8)))]) }
    }

    func number(_ value: Double) -> Value {
        shared("double \(value)") { Object("NSNumber", [("NS.dblval", .double(value))]) }
    }

    func number(integer value: Int64) -> Value {
        shared("integer \(value)") { Object("NSNumber", [("NS.intval", .integer(value))]) }
    }

    /// `entries`: keys and values, alternating.
    func dictionary(_ entries: [Value], mutable: Bool = false) -> Value {
        .object(Object(mutable ? "NSMutableDictionary" : "NSDictionary",
                       [("NSInlinedValue", .bool(true))] + entries.map { ("UINibEncoderEmptyKey", $0) }))
    }

    func array(_ items: [Value], mutable: Bool = false) -> Value {
        .object(Object(mutable ? "NSMutableArray" : "NSArray",
                       [("NSInlinedValue", .bool(true))] + items.map { ("UINibEncoderEmptyKey", $0) }))
    }

    func proxy(_ identifier: String) -> Value {
        .object(Object("UIProxyObject", [("UIProxiedObjectIdentifier", string(identifier))]))
    }

    func outlet(_ label: String, from source: Value, to destination: Value) -> Value {
        .object(Object("UIRuntimeOutletConnection", [
            ("UILabel", string(label)), ("UISource", source), ("UIDestination", destination),
        ]))
    }

    func color(_ color: ColorValue) -> Value {
        shared("color \(color)") {
            Object("UIColor", (usesUIKit ? color.uiKitValue : color).nibValues(string: string))
        }
    }

    /// `CGRect`, `CGPoint` and `CGSize` values: a 7 (double) tag byte, then the fields.
    static func geometry(_ values: Double...) -> Value {
        var data = Data([7])
        for value in values { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        return .data(data)
    }
}

/// The nib for a storyboard view controller: a class swapper that loads the view nib.
struct ViewControllerNib {
    var nibName: String
    var className = "UIViewController"

    func archive() -> NibArchive {
        let factory = NibObjectFactory()
        let filesOwner = factory.proxy("IBFilesOwner")
        let firstResponder = factory.proxy("IBFirstResponder")
        let placeholder = factory.proxy("UIStoryboardPlaceholder")
        let controller = NibArchive.Value.object(NibArchive.Object("UIClassSwapper", [
            ("UIExternalObjectsTableForViewLoading", factory.dictionary([])),
            ("UINibName", factory.string(nibName)),
            ("UIClassName", factory.string(className)),
            ("UIOriginalClassName", factory.string(className)),
        ]))
        let topLevel = [filesOwner, firstResponder, placeholder, controller]
        let empty = factory.array([])
        return NibArchive(rootValues: [
            ("UINibTopLevelObjectsKey", factory.array(topLevel)),
            ("UINibObjectsKey", factory.array(topLevel)),
            ("UINibConnectionsKey", factory.array([
                factory.outlet("storyboard", from: controller, to: placeholder),
                factory.outlet("sceneViewController", from: filesOwner, to: controller),
            ])),
            ("UINibVisibleWindowsKey", empty),
            ("UINibAccessibilityConfigurationsKey", empty),
            ("UINibTraitStorageListsKey", empty),
            ("UINibKeyValuePairsKey", empty),
            ("IBUINibLNEVersionKey", .integer(1)),
        ], localNibEncoding: true)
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
