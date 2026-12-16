import Foundation

/// The nib of a storyboard view controller's view, as Xcode's local nib encoder writes it.
struct ViewNib {
    typealias Element = CoreDataModel.Element
    typealias Object = NibArchive.Object
    typealias Value = NibArchive.Value

    let rootView: Element
    let resources: Resources

    /// A view of the storyboard, with the objects built for it.
    private final class ViewNode {
        let element: Element
        let id: String
        let object = Object("UIView")
        weak var parent: ViewNode?
        var subviews: [ViewNode] = []
        var safeAreaID: String?
        var safeArea: Object?
        var constraints: [Constraint] = []

        init(element: Element, id: String, parent: ViewNode?) {
            self.element = element
            self.id = id
            self.parent = parent
        }

        var ancestors: [ViewNode] {
            var chain: [ViewNode] = [self]
            while let next = chain.last?.parent { chain.append(next) }
            return chain
        }
    }

    private enum Item {
        case view(ViewNode)
        case safeArea(ViewNode)

        var view: ViewNode {
            switch self {
            case .view(let node), .safeArea(let node): node
            }
        }

        var sortID: String {
            switch self {
            case .view(let node): node.id
            case .safeArea(let node): node.safeAreaID ?? ""
            }
        }
    }

    private struct Constraint {
        var first: Item
        var firstAttribute: Int
        var second: Item?
        var secondAttribute: Int
        var relation: Int
        var multiplier: Double
        var constant: Double
        var priority: Int
    }

    /// `NSLayoutAttribute` values of the attributes xtool supports.
    private static let attributes: [String: Int] = [
        "left": 1, "right": 2, "top": 3, "bottom": 4, "leading": 5, "trailing": 6, "width": 7, "height": 8,
        "centerX": 9, "centerY": 10,
    ]
    /// The order Xcode lists a view's constraints in, for constraints on the same item
    /// (measured with one storyboard per pair of attributes).
    private static let attributeRank: [Int: Int] = [9: 0, 10: 1, 2: 2, 1: 3, 6: 4, 5: 5, 7: 6, 4: 7, 3: 8, 8: 9]

    // swiftlint:disable:next function_body_length
    func archive() throws -> NibArchive {
        let factory = NibObjectFactory()
        var nodes: [String: ViewNode] = [:]
        var guides: [String: ViewNode] = [:]

        // 1. The view tree.
        func makeNode(_ element: Element, parent: ViewNode?) throws -> ViewNode {
            guard element.name == "view", let id = element.attributes["id"] else {
                throw StoryboardError.unsupported("<\(element.name)> views")
            }
            let node = ViewNode(element: element, id: id, parent: parent)
            nodes[id] = node
            for child in element.children {
                switch child.name {
                case "subviews":
                    node.subviews = try child.children.map { try makeNode($0, parent: node) }
                case "viewLayoutGuide" where child.attributes["key"] == "safeArea":
                    node.safeAreaID = child.attributes["id"]
                    if let guideID = node.safeAreaID { guides[guideID] = node }
                case "rect", "autoresizingMask", "color", "constraints":
                    continue
                default:
                    throw StoryboardError.unsupported("<\(child.name)> in a view")
                }
            }
            return node
        }
        let root = try makeNode(rootView, parent: nil)

        // 2. Constraints, each on the nearest common ancestor of its items (as Xcode does).
        func item(_ id: String?, default fallback: ViewNode) throws -> Item {
            guard let id else { return .view(fallback) }
            if let node = nodes[id] { return .view(node) }
            if let node = guides[id] { return .safeArea(node) }
            throw StoryboardError.invalid("constraint item \(id) is not a view of this scene")
        }
        func allNodes(_ node: ViewNode) -> [ViewNode] { [node] + node.subviews.flatMap(allNodes) }
        for node in allNodes(root) {
            for element in node.element.child("constraints")?.children ?? [] {
                let constraint = try makeConstraint(element, item: { try item($0, default: node) })
                let firstChain = constraint.first.view.ancestors
                let secondChain = constraint.second?.view.ancestors ?? firstChain
                guard let owner = firstChain.first(where: { candidate in secondChain.contains { $0 === candidate } })
                else { throw StoryboardError.invalid("constraint \(element.attributes["id"] ?? "") has no common view") }
                owner.constraints.append(constraint)
            }
        }
        for node in allNodes(root) {
            node.constraints.sort {
                ($0.first.sortID, Self.attributeRank[$0.firstAttribute]!)
                    < ($1.first.sortID, Self.attributeRank[$1.firstAttribute]!)
            }
        }

        // 3. Objects.
        func safeArea(of node: ViewNode) -> Object {
            if let existing = node.safeArea { return existing }
            let guide = Object("UILayoutGuide")
            node.safeArea = guide
            func system(_ first: Object, _ attribute: Int, _ second: Object, _ name: String) -> Value {
                .object(Object("NSLayoutConstraint", [
                    ("NSFirstItem", .object(first)),
                    ("NSFirstAttributeV2", .integer(Int64(attribute))),
                    ("NSFirstAttribute", .integer(Int64(attribute))),
                    ("NSSecondItem", .object(second)),
                    ("NSSecondAttributeV2", .integer(Int64(attribute))),
                    ("NSSecondAttribute", .integer(Int64(attribute))),
                    ("NSShouldBeArchived", .bool(false)),
                    ("NSLayoutIdentifier", factory.string("UIViewSafeAreaLayoutGuide-\(name)")),
                ]))
            }
            let view = node.object
            guide.values = [
                ("UILayoutGuideOwningView", .object(view)),
                ("UILayoutGuideIdentifier", factory.string("UIViewSafeAreaLayoutGuide")),
                ("UILayoutGuideOwningViewIsLocked", .bool(true)),
                ("UILayoutGuideShouldBeArchived", .bool(true)),
                ("UILayoutGuideAllowsNegativeDimensions", .bool(true)),
                ("UILayoutGuideSystemConstraints", factory.array([
                    system(guide, 3, view, "top"), system(guide, 1, view, "left"),
                    system(view, 4, guide, "bottom"), system(view, 2, guide, "right"),
                ])),
            ]
            return guide
        }
        func object(for item: Item) -> Object {
            switch item {
            case .view(let node): node.object
            case .safeArea(let node): safeArea(of: node)
            }
        }
        var constraintObjects: [ObjectIdentifier: [Object]] = [:]
        for node in allNodes(root) {
            constraintObjects[ObjectIdentifier(node)] = node.constraints.map { constraint in
                var values: [(key: String, value: Value)] = [
                    ("NSFirstItem", .object(object(for: constraint.first))),
                    ("NSFirstAttributeV2", .integer(Int64(constraint.firstAttribute))),
                    ("NSFirstAttribute", .integer(Int64(constraint.firstAttribute))),
                ]
                if constraint.relation != 0 { values.append(("NSRelation", .integer(Int64(constraint.relation)))) }
                if constraint.multiplier != 1 { values.append(("NSMultiplier", .double(constraint.multiplier))) }
                if let second = constraint.second {
                    values.append(("NSSecondItem", .object(object(for: second))))
                    values.append(("NSSecondAttributeV2", .integer(Int64(constraint.secondAttribute))))
                    values.append(("NSSecondAttribute", .integer(Int64(constraint.secondAttribute))))
                }
                if constraint.constant != 0 { values.append(("NSConstantV2", .double(constraint.constant))) }
                values.append(("NSShouldBeArchived", .bool(true)))
                if constraint.constant != 0 { values.append(("NSConstant", .double(constraint.constant))) }
                if constraint.priority != 1000 { values.append(("NSPriority", .integer(Int64(constraint.priority)))) }
                return Object("NSLayoutConstraint", values)
            }
        }
        for node in allNodes(root) {
            node.object.values = try viewValues(node, factory: factory, constraints: constraintObjects[ObjectIdentifier(node)]!)
        }

        // 4. The nib.
        let filesOwner = factory.proxy("IBFilesOwner")
        let firstResponder = factory.proxy("IBFirstResponder")
        var objects: [Value] = [filesOwner, firstResponder]
        func list(_ node: ViewNode) {
            objects.append(.object(node.object))
            if node.safeAreaID != nil {
                objects.append(.object(Object("UILayoutGuide", [
                    ("UILayoutGuideOwningView", .nil),
                    ("UILayoutGuideIdentifier", factory.string("")),
                    ("UILayoutGuideOwningViewIsLocked", .bool(false)),
                    ("UILayoutGuideShouldBeArchived", .bool(false)),
                    ("UILayoutGuideAllowsNegativeDimensions", .bool(false)),
                ])))
            }
            objects += constraintObjects[ObjectIdentifier(node)]!.map { .object($0) }
            node.subviews.forEach(list)
        }
        list(root)
        let empty = factory.array([])
        return NibArchive(rootValues: [
            ("UINibTopLevelObjectsKey", factory.array([filesOwner, firstResponder, .object(root.object)])),
            ("UINibObjectsKey", factory.array(objects)),
            ("UINibConnectionsKey", factory.array([factory.outlet("view", from: filesOwner, to: .object(root.object))])),
            ("UINibVisibleWindowsKey", empty),
            ("UINibAccessibilityConfigurationsKey", empty),
            ("UINibTraitStorageListsKey", empty),
            ("UINibKeyValuePairsKey", empty),
            ("IBUINibLNEVersionKey", .integer(1)),
        ], localNibEncoding: true)
    }

    private func makeConstraint(_ element: Element, item: (String?) throws -> Item) throws -> Constraint {
        guard element.name == "constraint" else { throw StoryboardError.unsupported("<\(element.name)> constraints") }
        let attributes = element.attributes
        for name in attributes.keys {
            guard ["firstItem", "firstAttribute", "secondItem", "secondAttribute", "constant", "multiplier", "priority",
                   "relation", "id"].contains(name)
            else { throw StoryboardError.unsupported("constraint attribute \(name)") }
        }
        func layoutAttribute(_ name: String?) throws -> Int {
            guard let name, let value = Self.attributes[name] else {
                throw StoryboardError.unsupported("layout attribute \(name ?? "none")")
            }
            return value
        }
        let first = try item(attributes["firstItem"])
        let firstAttribute = try layoutAttribute(attributes["firstAttribute"])
        var second: Item?
        var secondAttribute = 0
        if attributes["secondItem"] != nil || attributes["secondAttribute"] != nil {
            second = try item(attributes["secondItem"])
            secondAttribute = try layoutAttribute(attributes["secondAttribute"])
        }
        let relation: Int
        switch attributes["relation"] {
        case nil: relation = 0
        case "lessThanOrEqual": relation = -1
        case "greaterThanOrEqual": relation = 1
        case let other?: throw StoryboardError.invalid("relation \(other)")
        }
        var multiplier = 1.0
        if let text = attributes["multiplier"] {
            let parts = text.split(separator: ":").compactMap { Double($0) }
            if parts.count == 2, parts[1] != 0 {
                multiplier = parts[0] / parts[1]
            } else if parts.count == 1 {
                multiplier = parts[0]
            } else {
                throw StoryboardError.invalid("multiplier \(text)")
            }
        }
        return Constraint(
            first: first, firstAttribute: firstAttribute, second: second, secondAttribute: secondAttribute,
            relation: relation, multiplier: multiplier, constant: Double(attributes["constant"] ?? "0") ?? 0,
            priority: Int(attributes["priority"] ?? "1000") ?? 1000
        )
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func viewValues(
        _ node: ViewNode, factory: NibObjectFactory, constraints: [Object]
    ) throws -> [(key: String, value: Value)] {
        let element = node.element
        var translates = true
        var opaque = true
        for (name, value) in element.attributes {
            switch (name, value) {
            case ("id", _), ("key", "view"), ("userLabel", _), ("contentMode", "scaleToFill"), ("opaque", "YES"):
                continue
            case ("opaque", "NO"):
                opaque = false
            case ("translatesAutoresizingMaskIntoConstraints", "NO"):
                translates = false
            case ("translatesAutoresizingMaskIntoConstraints", "YES"):
                continue
            default:
                throw StoryboardError.unsupported("view attribute \(name)=\"\(value)\"")
            }
        }
        guard let frame = element.child("rect", key: "frame"),
              let x = frame.attributes["x"].flatMap(Double.init), let y = frame.attributes["y"].flatMap(Double.init),
              let width = frame.attributes["width"].flatMap(Double.init),
              let height = frame.attributes["height"].flatMap(Double.init)
        else { throw StoryboardError.invalid("view \(node.id) has no frame") }

        var values: [(key: String, value: Value)] = [
            ("UIBounds", NibObjectFactory.geometry(0, 0, width, height)),
            ("UICenter", NibObjectFactory.geometry(x + width / 2, y + height / 2)),
        ]
        if !node.subviews.isEmpty {
            values.append(("UISubviews", factory.array(node.subviews.map { .object($0.object) }, mutable: true)))
        }
        for color in element.children where color.name == "color" {
            guard color.attributes["key"] == "backgroundColor" else {
                throw StoryboardError.unsupported("view color \(color.attributes["key"] ?? "")")
            }
            values.append(("UIBackgroundColor", factory.color(try ColorValue(color, resources: resources))))
        }
        values.append(("UIDeepDrawRect", .bool(true)))
        if opaque { values.append(("UIOpaque", .bool(true))) }
        values.append(("UIAutoresizeSubviews", .bool(true)))
        values.append(("UIAutoresizingMask", .integer(Int64(try autoresizingMask(element)))))
        if !translates { values.append(("UIViewDoesNotTranslateAutoresizingMaskIntoConstraints", .bool(true))) }
        if !constraints.isEmpty {
            values.append(("UIViewAutolayoutConstraints", factory.array(constraints.map { .object($0) }, mutable: true)))
        }
        if let guide = node.safeArea {
            values.append(("UIViewLayoutGuides", factory.array([.object(guide)], mutable: true)))
        }
        values.append(("UIViewSemanticContentAttribute", .integer(0)))
        values.append(("UIViewLargeContentStoredProperties", .nil))
        return values
    }

    private func autoresizingMask(_ element: Element) throws -> Int {
        // Views without an <autoresizingMask> keep their left and top margins fixed.
        guard let mask = element.child("autoresizingMask", key: "autoresizingMask") else { return 36 }
        let bits = [
            "flexibleMinX": 1, "widthSizable": 2, "flexibleMaxX": 4, "flexibleMinY": 8, "heightSizable": 16,
            "flexibleMaxY": 32,
        ]
        var value = 0
        for (name, setting) in mask.attributes where name != "key" {
            guard let bit = bits[name] else { throw StoryboardError.unsupported("autoresizing mask \(name)") }
            if setting == "YES" { value |= bit }
        }
        return value
    }
}
