import Foundation

/// One compiled nib: a view controller, a view, a prototype cell or the contents of a XIB.
///
/// Xcode encodes nibs of plain views and view controllers itself (its "local nib encoder") and hands the
/// others to UIKit in a simulator. The two differ in how they number and share things; this reproduces both.
final class InterfaceNib {
    typealias Element = CoreDataModel.Element
    typealias Object = NibArchive.Object
    typealias Value = NibArchive.Value

    /// An outlet or action between two objects, by their ids in the document.
    struct Connection {
        enum Kind {
            case outlet
            case collection(className: String, appends: Bool)
            case action(events: Int64?)
        }

        var kind = Kind.outlet
        var label: String
        var source: String
        var destination: String

        var isCollection: Bool { if case .collection = kind { true } else { false } }
    }

    let document: InterfaceDocument
    /// The nib this one is loaded from, which provides the objects it refers to.
    let enclosing: InterfaceNib?
    private(set) var topLevel: [InterfaceNode] = []
    private(set) var nodes: [String: InterfaceNode] = [:]
    private(set) var guides: [String: LayoutGuide] = [:]
    /// Outlets can name constraints too.
    private var constraintObjects: [String: Object] = [:]
    private var connections: [Connection] = []

    let filesOwner = Object("UIProxyObject")
    let firstResponder = Object("UIProxyObject")
    /// The document's ids for File's Owner and First Responder.
    var ownerID: String?
    var firstResponderID: String?
    /// Objects outside the nib, in the order of their placeholders.
    private(set) var upstream: [(id: String, object: Object)] = []
    /// Proxies listed before File's Owner and after First Responder.
    var leadingProxies: [(object: Object, identifier: String)] = []
    var trailingProxies: [(object: Object, identifier: String)] = []
    /// Connections Xcode adds itself, listed first.
    var ownConnections: [(label: String, source: Object, destination: Object)] = []
    /// Its own outlets that are sorted among the others.
    var extraOutlets: [(label: String, source: Object, destination: Object)] = []

    init(document: InterfaceDocument, enclosing: InterfaceNib? = nil) {
        self.document = document
        self.enclosing = enclosing
    }

    // MARK: Objects

    /// Makes the nodes for an element and everything in it.
    @discardableResult
    func add(topLevel element: Element) throws -> InterfaceNode {
        let tree = InterfaceTree(nib: self)
        let node = try tree.node(element, parent: nil)
        topLevel += [node] + tree.companions
        return node
    }

    func add(topLevel node: InterfaceNode) {
        // Xcode goes by class, and has those of a class last to first.
        topLevel = (topLevel + [node]).enumerated().sorted {
            ($0.element.className, $1.offset) < ($1.element.className, $0.offset)
        }.map(\.element)
        register(node)
    }

    func register(_ node: InterfaceNode) {
        nodes[node.id] = node
        for guide in node.guides { guides[guide.id] = guide }
    }

    /// Whether the document's object with this id is in this nib.
    func owns(_ id: String) -> Bool { nodes[id] != nil || constraintObjects[id] != nil }

    func connect(_ connection: Connection) throws {
        connections.append(connection)
        _ = try object(connection.source)
        _ = try object(connection.destination)
    }

    /// The object with this id, or the placeholder for one outside the nib.
    func object(_ id: String) throws -> Object {
        if let object = nodes[id]?.object ?? constraintObjects[id] { return object }
        if id == ownerID { return filesOwner }
        if id == firstResponderID ?? enclosing?.inheritedFirstResponderID { return firstResponder }
        if let known = upstream.first(where: { $0.id == id }) { return known.object }
        guard let enclosing else { throw StoryboardError.invalid("nothing in the document has the id \(id)") }
        _ = try enclosing.object(id)
        let proxy = Object("UIProxyObject")
        upstream.append((id, proxy))
        return proxy
    }

    private var inheritedFirstResponderID: String? { firstResponderID ?? enclosing?.inheritedFirstResponderID }

    /// The dictionary that gives a nested nib the objects it needs from this one.
    func externalObjects(of nested: InterfaceNib?, factory: NibObjectFactory, mutable: Bool) throws -> Value {
        let objects = (nested?.upstream ?? []).enumerated().map { ("UpstreamPlaceholder-\($0 + 1)", $1.id) }
        return factory.dictionary(try objects.sorted { $0.0 < $1.0 }.flatMap { name, id in
            [factory.string(name), .object(try object(id))]
        }, mutable: mutable)
    }

    /// The nib and those of the prototypes in it, outermost first.
    var withPrototypes: [InterfaceNib] { [self] + allViews.flatMap(\.prototypes).flatMap(\.nib.withPrototypes) }

    // MARK: Constraints

    /// Reads the constraints. Interface Builder moves one between a view and something inside it to that view.
    func resolveConstraints() throws {
        for prototype in allViews.flatMap(\.prototypes) { try prototype.nib.resolveConstraints() }
        func item(_ id: String?, default fallback: InterfaceNode) throws -> LayoutItem {
            guard let id else { return .view(fallback) }
            if let node = nodes[id] { return .view(node) }
            if let guide = guides[id] { return .guide(guide) }
            throw StoryboardError.invalid("constraint item \(id) is not a view of this scene")
        }
        for node in allViews {
            for element in node.element.child("constraints")?.children ?? [] {
                // Only there to size the view in Interface Builder.
                if element.attributes["placeholder"] == "YES" { continue }
                let constraint = try Constraint(element, item: { try item($0, default: node) })
                let first = constraint.first, second = constraint.second ?? first
                let owner = [(first, second), (second, first)].first { $0.isView && $1.view.isInside($0.view) }?.0.view
                (owner ?? node).constraints.append(constraint)
                constraintObjects[constraint.id] = constraint.object
            }
        }
        for node in allViews {
            node.constraints = node.constraints.map { (ConstraintOrder($0, owner: node), $0) }.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    /// Every node that may hold constraints.
    private var allViews: [InterfaceNode] {
        var seen: Set<ObjectIdentifier> = []
        func collect(_ node: InterfaceNode) -> [InterfaceNode] {
            guard seen.insert(ObjectIdentifier(node)).inserted else { return [] }
            return [node] + (node.subviews + node.links).flatMap(collect)
        }
        return topLevel.flatMap(collect)
    }

    /// Xcode archives the constraints where they are; UIKit first activates them, which moves each to the
    /// nearest view around both items.
    private func archiveConstraints(factory: NibObjectFactory) {
        let views = allViews
        for node in views where node.className == "UICollectionViewCell" && document.kind == .xib && enclosing == nil {
            // Xcode ties the content view of a XIB's cell to the cell.
            guard let content = node.named["contentView"] else { continue }
            content.usesAutoLayout = true
            node.archivedConstraints += [LayoutAttribute.leading, .trailing, .top, .bottom].map {
                let attribute = Value.integer(Int64($0.rawValue))
                return Object("NSLayoutConstraint", [
                    ("NSFirstItem", .object(node.object)), ("NSFirstAttributeV2", attribute), ("NSFirstAttribute", attribute),
                    ("NSSecondItem", .object(content.object)), ("NSSecondAttributeV2", attribute), ("NSSecondAttribute", attribute),
                    ("NSShouldBeArchived", .bool(true)), ("NSLayoutIdentifier", factory.string("UIIBSystemGenerated")),
                ])
            }
        }
        var listed: Set<ObjectIdentifier> = []
        for node in views {
            let uninstalled = node.uninstalled("constraints")
            for constraint in node.constraints {
                var holder = node
                if factory.usesUIKit, let second = constraint.second {
                    holder = constraint.first.view.ancestors.first { second.view.isInside($0) } ?? node
                }
                if !uninstalled.contains(constraint.id) { holder.archivedConstraints.append(constraint.object) }
                for item in [constraint.first, constraint.second].compactMap({ $0 }) {
                    if item.isView || factory.usesUIKit == false { item.view.usesAutoLayout = true }
                    // Xcode only lists the guides that a view's own constraints name, UIKit all that are in use.
                    if case .guide(let guide) = item, factory.usesUIKit || guide.owner === holder {
                        listed.insert(ObjectIdentifier(guide))
                    }
                }
                constraint.object.values = constraint.values(factory: factory)
            }
        }
        for node in views {
            node.archivedGuides = node.guides.filter { listed.contains(ObjectIdentifier($0)) && $0.kind == .safeArea }
            for guide in node.guides { guide.object.values = guide.values(factory: factory) }
            if node.className == "UIStackView" { node.subviews.forEach { $0.usesAutoLayout = true } }
        }
    }

    // MARK: Archive

    /// Whether UIKit archives the nib, because it holds something Xcode's own encoder can't.
    var usesUIKit: Bool {
        let isPlain = allViews.allSatisfy { node in
            ["UIView", "UIViewController"].contains(node.className)
                && node.element.attributes["restorationIdentifier"] == nil
                && !node.element.children.contains {
                    $0.name == "accessibility" || $0.attributes["key"] == "directionalLayoutMargins"
                        || $0.attributes["key"] == "contentSizeForViewInPopover"
                }
                && !node.guides.contains { $0.isView }
        }
        let hasKeyboardGuide = allViews.contains { $0.guides.contains { $0.kind == .keyboard } }
        let hasCollections = connections.contains { if case .collection = $0.kind { true } else { false } }
        // A view controller's nib with other objects next to it.
        let hasExtras = topLevel.count > 1 && topLevel.contains { $0.className == "UIViewController" }
        return !isPlain || hasKeyboardGuide || hasCollections || hasExtras
    }

    func archive() throws -> NibArchive {
        let factory = NibObjectFactory(usesUIKit: usesUIKit, isLocalizable: document.isBase)
        // Storyboards have them by class, by Interface Builder's names: proxies between AV or GLK and UI.
        let isSorted = document.kind == .storyboard && enclosing?.enclosing == nil
        let (early, late) = (topLevel.filter { isSorted && $0.className < "P" }, topLevel.filter { !isSorted || $0.className >= "P" })
        let proxies = leadingProxies + [(filesOwner, "IBFilesOwner"), (firstResponder, "IBFirstResponder")]
            + upstream.enumerated().map { ($1.object, "UpstreamPlaceholder-\($0 + 1)") } + trailingProxies
        for proxy in proxies { proxy.object.values = [("UIProxiedObjectIdentifier", factory.string(proxy.identifier))] }

        archiveConstraints(factory: factory)
        let archiver = InterfaceValues(nib: self, factory: factory)
        for node in allViews { node.object.values = try archiver.values(of: node) }

        let first = (early.map(\.object) + proxies.map(\.object)).map { Value.object($0) }
        let objects = first + objectList(factory: factory).dropFirst(early.count)
        let lists = try (connectionList(factory), accessibilityList(archiver), traitStorageList(archiver), keyValuePairs(archiver))
        let empty = factory.array([])
        func list(_ items: [Value]) -> Value { items.isEmpty ? empty : factory.array(items) }
        let windows = topLevel.filter { $0.element.attributes["visibleAtLaunch"] == "YES" }.map { Value.object($0.object) }
        return NibArchive(rootValues: [
            ("UINibTopLevelObjectsKey", factory.array(first + late.map { .object($0.object) })),
            ("UINibObjectsKey", factory.array(objects)),
            ("UINibConnectionsKey", list(lists.0)),
            ("UINibVisibleWindowsKey", list(windows)),
            ("UINibAccessibilityConfigurationsKey", list(lists.1)),
            ("UINibTraitStorageListsKey", list(lists.2)),
            ("UINibKeyValuePairsKey", list(lists.3)),
        ] + (factory.usesUIKit ? [] : [("IBUINibLNEVersionKey", .integer(1))]), localNibEncoding: !factory.usesUIKit)
    }

    /// Every object of the nib, in the order Xcode finds them: breadth first from the top-level ones, through
    /// guides, constraints and their items, and subviews.
    private func objectList(factory: NibObjectFactory) -> [Value] {
        var objects: [Value] = []
        var queue: [LayoutItem] = []
        var seen: Set<ObjectIdentifier> = []
        func visit(_ item: LayoutItem) {
            guard seen.insert(ObjectIdentifier(item.object)).inserted else { return }
            queue.append(item)
            if item.isView || item.object.className == "_UILayoutGuide" {
                objects.append(.object(item.object))
            } else {
                objects.append(.object(Object("UILayoutGuide", [
                    ("UILayoutGuideOwningView", .nil),
                    ("UILayoutGuideIdentifier", factory.string("")),
                    ("UILayoutGuideOwningViewIsLocked", .bool(false)),
                    ("UILayoutGuideShouldBeArchived", .bool(false)),
                    ("UILayoutGuideAllowsNegativeDimensions", .bool(false)),
                ])))
            }
        }
        topLevel.forEach { visit(.view($0)) }
        var next = 0
        while next < queue.count {
            let item = queue[next]
            next += 1
            guard case .view(let node) = item else { continue }
            let isCell = node.className == "UITableViewCell"
            if isCell { (node.subviews + node.links).forEach { visit(.view($0)) } }
            for guide in node.guides where !guide.isView { visit(.guide(guide)) }
            if hasImpliedGuide(node) { visit(.guide(LayoutGuide(id: "", kind: .safeArea, owner: node))) }
            // A table's cell brings the views in its content view along.
            if isCell { node.subviews.flatMap(\.subviews).forEach { visit(.view($0)) } }
            objects += node.constraints.map { .object($0.object) }
            for guide in node.guides where guide.isView { visit(.guide(guide)) }
            (node.subviews + node.links).forEach { visit(.view($0)) }
            for constraint in node.constraints {
                visit(constraint.first)
                if let second = constraint.second { visit(second) }
            }
        }
        return objects
    }

    /// Whether Xcode adds the safe area's guide to a view that lacks one in the document.
    private func hasImpliedGuide(_ node: InterfaceNode) -> Bool {
        guard !node.guides.contains(where: { $0.kind == .safeArea }), topLevel.contains(where: { $0 === node }) else { return false }
        switch node.className {
        case "UICollectionReusableView": return enclosing != nil
        case "UIView": return topLevel.contains { $0.controller != nil }
        default: return false
        }
    }

    /// All nodes in the order of the object list.
    private var listedNodes: [InterfaceNode] { listedNodes(from: topLevel) }

    private func listedNodes(from topLevel: [InterfaceNode]) -> [InterfaceNode] {
        var queue = topLevel
        var seen = Set(topLevel.map { ObjectIdentifier($0) })
        var next = 0
        while next < queue.count {
            for child in queue[next].subviews + queue[next].links where seen.insert(ObjectIdentifier(child)).inserted {
                queue.append(child)
            }
            next += 1
        }
        return queue
    }

    // MARK: Connections

    /// Collections and outlets by name, then actions by event and name.
    private func connectionList(_ factory: NibObjectFactory) throws -> [Value] {
        var outlets: [(label: String, value: Value)] = extraOutlets.map {
            ($0.label, factory.outlet($0.label, from: .object($0.source), to: .object($0.destination)))
        }
        // Those of view controllers come before the others.
        var controllerOutlets: [(label: String, value: Value)] = []
        var actions: [(label: String, value: Value, events: Int64)] = []
        var collectionList: [(label: String, value: Value)] = []
        var collections: [String: Object] = [:]
        for connection in connections {
            let source = Value.object(try object(connection.source))
            let destination = Value.object(try object(connection.destination))
            let label = connection.label
            switch connection.kind {
            case .outlet:
                let outlet = (label, factory.outlet(label, from: source, to: destination))
                if nodes[connection.source]?.controller != nil { controllerOutlets.append(outlet) } else { outlets.append(outlet) }
            case .action(let events):
                actions.append((label, .object(Object("UIRuntimeEventConnection", [
                    ("UILabel", factory.string(label)), ("UISource", source), ("UIDestination", destination),
                ] + (events.map { [("UIEventMask", .integer($0))] } ?? []))), events ?? 0))
            case .collection(let className, let appends):
                // One connection for all objects of a collection.
                if let items = collections["\(connection.source) \(label)"] {
                    items.values.append(("UINibEncoderEmptyKey", destination))
                    continue
                }
                let items = Object("NSMutableArray", [("NSInlinedValue", .bool(true)), ("UINibEncoderEmptyKey", destination)])
                collections["\(connection.source) \(label)"] = items
                collectionList.append((label, .object(Object("UIRuntimeOutletCollectionConnection", [
                    ("UILabel", factory.string(label)), ("UISource", source), ("UIDestination", .object(items)),
                    ("runtimeCollectionClassName", factory.string(className)),
                    ("addsContentToExistingCollection", .bool(appends)),
                ]))))
            }
        }
        func sorted(_ list: [(label: String, value: Value)]) -> [Value] {
            list.enumerated().sorted { ($0.element.label, $0.offset) < ($1.element.label, $1.offset) }.map(\.element.value)
        }
        return ownConnections.map { factory.outlet($0.label, from: .object($0.source), to: .object($0.destination)) }
            + sorted(controllerOutlets) + sorted(collectionList) + sorted(outlets)
            + Set(actions.map(\.events)).sorted().flatMap { events in
                sorted(actions.filter { $0.events == events }.map { ($0.label, $0.value) })
            }
    }

    // MARK: Lists by object

    private func accessibilityList(_ archiver: InterfaceValues) throws -> [Value] {
        try listedNodes.compactMap { node in
            try node.element.child("accessibility", key: "accessibilityConfiguration").map {
                try archiver.accessibility($0, of: node)
            }
        }
    }

    private func traitStorageList(_ archiver: InterfaceValues) throws -> [Value] {
        try topLevel.compactMap { try archiver.traitStorages(of: $0, nodes: listedNodes(from: [$0])) }
    }

    private func keyValuePairs(_ archiver: InterfaceValues) throws -> [Value] {
        let pairs = try listedNodes.map { try archiver.keyValuePairs(of: $0) }.filter { !$0.isEmpty }
        // Xcode's table of the objects grows at the sixth, and lists the first five last from then on.
        return (pairs.dropFirst(5) + pairs.prefix(5)).flatMap { $0 }
    }
}
