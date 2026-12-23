import Foundation

/// Compiles an iOS storyboard to a `.storyboardc` folder the way Xcode 26's `ibtool` does.
///
/// Each view controller gets a nib and its view another one, which is loaded when the view is needed.
/// The view controllers inside a container (navigation, tab bar, split view) are part of its nib. What
/// isn't supported throws `StoryboardError.unsupported`.
struct StoryboardCompiler {
    typealias Element = CoreDataModel.Element

    let document: InterfaceDocument
    private let scenes: [String: Scene]
    private let sceneOrder: [String]

    private struct Scene {
        var controller: Element
        /// Gesture recognizers, views and other objects next to the view controller.
        var extras: [Element] = []
        var firstResponderID: String?
        var connections = InterfaceConnections()

        var id: String { controller.attributes["id"] ?? "" }
        var isPlaceholder: Bool { controller.name == "viewControllerPlaceholder" }

        /// What the app instantiates the view controller by.
        var name: String {
            controller.attributes["storyboardIdentifier"]
                ?? "\(isPlaceholder ? "UIViewController" : InterfaceClasses.name(of: controller) ?? "")-\(id)"
        }

        /// The view controllers inside this container, by relationship.
        var children: [String] {
            connections.segues.filter { $0.kind == "relationship" }.map(\.destination)
        }

        /// The segues to other view controllers, which the app performs.
        var segues: [InterfaceConnections.Segue] { connections.segues.filter { $0.kind != "relationship" } }
    }

    init(contentsOf url: URL, module: String? = nil) throws {
        try self.init(document: InterfaceDocument(contentsOf: url, module: module))
    }

    init(document: InterfaceDocument) throws {
        self.document = document
        guard document.kind == .storyboard else { throw StoryboardError.invalid("not a storyboard") }
        var scenes: [String: Scene] = [:]
        var order: [String] = []
        for element in document.element.child("scenes")?.children ?? [] where element.name == "scene" {
            guard let scene = try Self.scene(element) else { continue }
            scenes[scene.id] = scene
            order.append(scene.id)
        }
        self.scenes = scenes
        sceneOrder = order
    }

    private static func scene(_ element: Element) throws -> Scene? {
        let objects = element.child("objects")?.children ?? []
        let controllers = objects.filter { InterfaceClasses.controllers[$0.name] != nil }
        guard let controller = controllers.first else {
            guard let object = objects.first(where: { !["placeholder", "exit"].contains($0.name) }) else { return nil }
            throw StoryboardError.unsupported("<\(object.name)> scenes")
        }
        guard controllers.count == 1 else { throw StoryboardError.invalid("a scene with several view controllers") }
        var scene = Scene(controller: controller)
        for object in objects where object != controller {
            switch object.name {
            case "placeholder" where object.attributes["placeholderIdentifier"] == "IBFirstResponder":
                scene.firstResponderID = object.attributes["id"]
            case "exit": continue
            default: scene.extras.append(object)
            }
        }
        scene.connections = try InterfaceConnections(in: scene.extras + [controller])
        return scene
    }

    // MARK: Which scenes are compiled

    /// The scenes with a nib of their own: those the app can get to, from the initial one or by an identifier.
    private func reachableScenes() throws -> [Scene] {
        let initial = document.element.attributes["initialViewController"]
        var queue = sceneOrder.filter { $0 == initial || scenes[$0]?.controller.attributes["storyboardIdentifier"] != nil }
        var ownNib = Set(queue)
        var seen = ownNib
        var next = 0
        while next < queue.count {
            guard let scene = scenes[queue[next]] else {
                throw StoryboardError.invalid("nothing in the document has the id \(queue[next])")
            }
            next += 1
            for child in scene.children where seen.insert(child).inserted { queue.append(child) }
            for segue in scene.segues where segue.kind != "unwind" {
                ownNib.insert(segue.destination)
                if seen.insert(segue.destination).inserted { queue.append(segue.destination) }
            }
        }
        return sceneOrder.filter(ownNib.contains).compactMap { scenes[$0] }
    }

    /// The size of the container view that shows a scene.
    private func embeddedSize(of id: String) -> CGSize? {
        for scene in scenes.values {
            for segue in scene.segues where segue.kind == "embed" && segue.destination == id {
                guard let rect = segue.source.child("rect", key: "frame")?.attributes,
                      let width = rect["width"].flatMap(Double.init), let height = rect["height"].flatMap(Double.init)
                else { continue }
                return CGSize(width: width, height: height)
            }
        }
        return nil
    }

    /// The size set in Interface Builder for a scene of any size.
    private func freeformSize(of controller: Element) -> CGSize? {
        guard let size = controller.child("size", key: "freeformSize")?.attributes,
              let width = size["width"].flatMap(Double.init), let height = size["height"].flatMap(Double.init)
        else { return nil }
        return CGSize(width: width, height: height)
    }

    // MARK: Compiling

    /// The files of the compiled `.storyboardc`, by path inside it.
    func compile() throws -> [String: Data] {
        let reachable = try reachableScenes()
        var files: [String: Data] = [:]
        for scene in reachable {
            let nib = InterfaceNib(document: document)
            nib.firstResponderID = scene.firstResponderID
            let controller = try addController(scene, to: nib)
            for node in controllers(in: controller) {
                guard let context = node.controller, let viewNib = context.viewNib, let name = context.viewNibName else { continue }
                files["\(name).nib"] = try viewNib.archive().encode()
            }
            files["\(scene.name).nib"] = try nib.archive().encode()
        }
        files["Info.plist"] = info(reachable)
        return files
    }

    private func controllers(in node: InterfaceNode) -> [InterfaceNode] {
        [node] + (node.controller?.children ?? []).flatMap(controllers)
    }

    /// Builds the nib of a scene's view controller, with those of its view and the objects in it.
    private func addController(_ scene: Scene, to nib: InterfaceNib) throws -> InterfaceNode {
        for extra in scene.extras { try nib.add(topLevel: extra) }
        let extras = nib.topLevel
        let node = try controllerNode(scene, parent: nil, in: nib)
        node.controller?.keptAlive = extras
        nib.add(topLevel: node)

        let own = controllers(in: node)
        let placeholders = own.map { _ in InterfaceNib.Object("UIProxyObject") }
        nib.leadingProxies = placeholders.dropFirst().reversed().map { ($0, "UIStoryboardPlaceholder") }
        nib.trailingProxies = [(placeholders[0], "UIStoryboardPlaceholder")]
        if !scene.isPlaceholder {
            nib.ownConnections = zip(own, placeholders).map { ("storyboard", $0.object, $1) }
        }
        nib.extraOutlets.append(("sceneViewController", nib.filesOwner, node.object))
        return node
    }

    private func controllerNode(_ scene: Scene, parent: InterfaceNode?, in nib: InterfaceNib) throws -> InterfaceNode {
        var element = scene.controller
        var view = element.children.first { $0.attributes["key"] == "view" }
        element.children.removeAll { $0.attributes["key"] == "view" }
        if let refreshControl = element.children.first(where: { $0.attributes["key"] == "refreshControl" }) {
            // It belongs to the table.
            element.children.removeAll { $0.attributes["key"] == "refreshControl" }
            view?.children.append(refreshControl)
        }
        let isEntryPoint = parent == nil && scene.id == document.element.attributes["initialViewController"]
        let isCreatedByApp = scenes.values.contains { other in
            other.segues.contains { $0.destination == scene.id && $0.element.attributes["destinationCreationSelector"] != nil }
        }
        let node = try InterfaceTree(nib: nib).node(
            element, parent: nil,
            isSwapped: !scene.isPlaceholder
                && (isEntryPoint || isCreatedByApp || element.attributes["storyboardIdentifier"] != nil)
        )
        let context = InterfaceNode.Controller(name: scene.name)
        context.parent = parent
        node.controller = context
        context.templates = try scene.segues.filter { $0.kind != "unwind" }.map { segue in
            let template = try InterfaceTree(nib: nib).node(segue.element, parent: nil)
            template.destinationName = scenes[segue.destination]?.name
            nib.extraOutlets.append(("viewController", template.object, node.object))
            return template
        }
        guard !scene.segues.contains(where: { $0.kind == "unwind" }) else { throw StoryboardError.unsupported("unwind segues") }
        for id in scene.children {
            guard let child = scenes[id] else { throw StoryboardError.invalid("nothing in the document has the id \(id)") }
            context.children.append(try controllerNode(child, parent: node, in: nib))
        }
        sortLinks(of: node)

        if let view {
            let viewNib = InterfaceNib(document: document, enclosing: nib)
            viewNib.firstResponderID = scene.firstResponderID
            let root = try viewNib.add(topLevel: view)
            if let size = embeddedSize(of: scene.id) ?? freeformSize(of: element) { root.frame = CGRect(origin: root.documentFrame.origin, size: size) }
            for guide in element.child("layoutGuides")?.children ?? [] {
                guard let id = guide.attributes["id"], let kind = LayoutGuide.Kind(rawValue: guide.attributes["type"] ?? "") else {
                    throw StoryboardError.unsupported("the layout guide \(guide.attributes["type"] ?? "")")
                }
                root.guides.append(LayoutGuide(id: id, kind: kind, owner: root))
            }
            viewNib.register(root)
            viewNib.extraOutlets.append(("view", viewNib.filesOwner, root.object))
            context.viewNib = viewNib
            context.viewNibName = "\(scene.id)-view-\(root.id)"
            try viewNib.resolveConstraints()
        }
        let nibs = [nib] + (context.viewNib.map(\.withPrototypes) ?? [])
        for connection in scene.connections.connections { try connect(connection, in: nibs) }
        for segue in scene.segues {
            guard let id = segue.element.attributes["id"], let trigger = try segue.trigger(template: id) else { continue }
            try connect(trigger, in: nibs)
            if let anchor = segue.element.attributes["popoverAnchorView"] {
                try connect(.init(label: "anchorView", source: id, destination: anchor), in: nibs)
            }
        }
        return node
    }

    /// A connection belongs to the innermost nib with one of its ends.
    private func connect(_ connection: InterfaceNib.Connection, in nibs: [InterfaceNib]) throws {
        let nib = nibs.last { $0.owns(connection.source) || $0.owns(connection.destination) }
        try (nib ?? nibs[0]).connect(connection)
    }

    /// Xcode goes through what belongs to a view controller by the names of the properties.
    private func sortLinks(of node: InterfaceNode) {
        var links = node.named.map { ($0.key, [$0.value]) }
        links.append(("storyboardSegueTemplates", node.controller?.templates ?? []))
        links.append(("toolbarItems", node.links.filter { $0.className == "UIBarButtonItem" }))
        let children = node.controller?.children ?? []
        // The detail view controller comes before the master.
        links.append(("viewControllers", node.className == "UISplitViewController" ? children.reversed() : children))
        node.links = links.sorted { $0.0 < $1.0 }.flatMap(\.1)
    }

    // MARK: Info.plist

    private func info(_ scenes: [Scene]) -> Data {
        // Each use of a name is its own string object in Xcode's file.
        var identity = 0
        func string(_ value: String) -> PlistNode {
            identity += 1
            return .string(value, identity: identity)
        }
        func dictionary(_ entries: [(key: String, value: () -> PlistNode)]) -> PlistNode {
            let values = Dictionary(uniqueKeysWithValues: entries.map { ($0.key, $0.value) })
            return .dictionary(CFHashOrder.order(entries.map(\.key)).map { key in (names[key] ?? string(key), values[key]!()) })
        }
        // A storyboard identifier is one object wherever it is used as an identifier.
        var names: [String: PlistNode] = [:]
        for case let name? in scenes.map({ $0.controller.attributes["storyboardIdentifier"] }) { names[name] = string(name) }
        var entries: [(key: String, value: () -> PlistNode)] = [
            ("UIStoryboardVersion", { .integer(1) }),
            ("UIViewControllerIdentifiersToNibNames", {
                dictionary(scenes.map { scene in (scene.name, { string(scene.name) }) })
            }),
        ]
        if let initial = scenes.first(where: { $0.id == document.element.attributes["initialViewController"] }) {
            entries.append(("UIStoryboardDesignatedEntryPointIdentifier", { names[initial.name] ?? string(initial.name) }))
        }
        let references = scenes.filter(\.isPlaceholder)
        if !references.isEmpty {
            entries.append(("UIViewControllerIdentifiersToExternalStoryboardReferences", {
                dictionary(references.map { scene in
                    (scene.name, {
                        dictionary([("referencedIdentifier", "UIReferencedControllerIdentifier"),
                                    ("storyboardName", "UIReferencedStoryboardName")].compactMap { attribute, key in
                            scene.controller.attributes[attribute].map { value in (key, { string(value) }) }
                        })
                    })
                })
            }))
        }
        return BinaryPlistWriter.data(dictionary(entries))
    }
}

extension StoryboardCompiler {
    /// Compiles `source` (`<Name>.storyboard`) into `<Name>.storyboardc` inside `directory`,
    /// like `ibtool --compile` followed by `ibtool --link`.
    @discardableResult
    static func compileStoryboard(at source: URL, into directory: URL, module: String? = nil) throws -> URL {
        let files = try StoryboardCompiler(contentsOf: source, module: module).compile()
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
