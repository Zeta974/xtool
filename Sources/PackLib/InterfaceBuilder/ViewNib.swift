import Foundation

/// The nib of a storyboard view controller's view, as Xcode writes it.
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
        let object: Object
        weak var parent: ViewNode?
        var subviews: [ViewNode] = []
        var safeAreaID: String?
        var safeArea: Object?
        var constraints: [Constraint] = []

        init(element: Element, id: String, parent: ViewNode?) {
            self.element = element
            self.id = id
            self.parent = parent
            object = Object(ViewNib.classNames[element.name] ?? "UIView")
        }

        func isInside(_ other: ViewNode) -> Bool { ancestors.contains { $0 === other } }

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

        var isView: Bool {
            if case .view = self { true } else { false }
        }

        var id: String {
            switch self {
            case .view(let node): node.id
            case .safeArea(let node): node.safeAreaID ?? ""
            }
        }

        static func == (lhs: Item, rhs: Item) -> Bool {
            lhs.view === rhs.view && lhs.isView == rhs.isView
        }
    }

    private struct Constraint {
        var id: String
        var first: Item
        var firstAttribute: LayoutAttribute
        var second: Item?
        var secondAttribute: LayoutAttribute?
        var relation: Int
        var multiplier: Double
        var constant: Double
        /// One of Interface Builder's standard distances, which UIKit works out at run time.
        var isSymbolic: Bool
        var priority: Int
        var identifier: String?
        let object = Object("NSLayoutConstraint")

        /// The constant for `NSConstant`, which knows no margins: those are 8 points inside the edge.
        var legacyConstant: Double {
            func offset(_ item: Item?, _ attribute: LayoutAttribute?) -> Double {
                // Stack views have no margins.
                item?.view.element.name == "stackView" ? 0 : attribute?.marginOffset ?? 0
            }
            return constant - offset(first, firstAttribute) + offset(second, secondAttribute)
        }
    }

    private static let classNames = [
        "view": "UIView", "label": "UILabel", "imageView": "UIImageView", "stackView": "UIStackView",
    ]

    /// The child elements (name and key) `ViewNibValues` archives, besides layout and subviews.
    private static let children: [String: Set<String>] = {
        let common: Set<String> = ["color backgroundColor", "color tintColor"]
        return [
            "view": common,
            "label": common.union([
                "string text", "fontDescription fontDescription", "color textColor", "nil textColor", "color highlightedColor",
                "nil highlightedColor", "color shadowColor", "nil shadowColor", "size shadowOffset",
            ]),
            "imageView": common.union([
                "imageReference image", "preferredSymbolConfiguration preferredSymbolConfiguration",
            ]),
            "stackView": common,
        ]
    }()

    // swiftlint:disable:next function_body_length
    func archive() throws -> NibArchive {
        var nodes: [String: ViewNode] = [:]
        var guides: [String: ViewNode] = [:]

        // 1. The view tree.
        func makeNode(_ element: Element, parent: ViewNode?) throws -> ViewNode {
            guard Self.classNames[element.name] != nil, let id = element.attributes["id"] else {
                throw StoryboardError.unsupported("<\(element.name)> views")
            }
            let allowed = Self.children[element.name] ?? []
            let node = ViewNode(element: element, id: id, parent: parent)
            nodes[id] = node
            for child in element.children {
                switch child.name {
                case "subviews":
                    node.subviews = try child.children.map { try makeNode($0, parent: node) }
                case "viewLayoutGuide" where child.attributes["key"] == "safeArea":
                    node.safeAreaID = child.attributes["id"]
                    if let guideID = node.safeAreaID { guides[guideID] = node }
                case "rect", "autoresizingMask", "constraints":
                    continue
                case _ where allowed.contains("\(child.name) \(child.attributes["key"] ?? "")"):
                    continue
                default:
                    throw StoryboardError.unsupported(
                        "<\(child.name) key=\"\(child.attributes["key"] ?? "")\"> in <\(element.name)>")
                }
            }
            return node
        }
        let root = try makeNode(rootView, parent: nil)
        // Xcode archives plain views itself, and has UIKit archive a nib with any other view.
        let usesUIKit = nodes.values.contains { $0.element.name != "view" }
        let factory = NibObjectFactory(usesUIKit: usesUIKit)

        // 2. Constraints. Interface Builder moves one between a view and something inside it to that view.
        func item(_ id: String?, default fallback: ViewNode) throws -> Item {
            guard let id else { return .view(fallback) }
            if let node = nodes[id] { return .view(node) }
            if let node = guides[id] { return .safeArea(node) }
            throw StoryboardError.invalid("constraint item \(id) is not a view of this scene")
        }
        func allNodes(_ node: ViewNode) -> [ViewNode] { [node] + node.subviews.flatMap(allNodes) }
        for node in allNodes(root) {
            for element in node.element.child("constraints")?.children ?? [] {
                // Only there to size the view in Interface Builder.
                if element.attributes["placeholder"] == "YES" { continue }
                let constraint = try makeConstraint(element, item: { try item($0, default: node) })
                let first = constraint.first, second = constraint.second ?? first
                let owner = [(first, second), (second, first)].first { $0.isView && $1.view.isInside($0.view) }?.0.view
                (owner ?? node).constraints.append(constraint)
            }
        }
        for node in allNodes(root) {
            node.constraints = node.constraints.map { (orderKey($0, owner: node), $0) }.sorted { $0.0 < $1.0 }.map(\.1)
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
        // Xcode archives the constraints where they are; UIKit first activates them, which moves each to the
        // nearest view around both items.
        var archived: [ObjectIdentifier: [Object]] = [:]
        var listsGuide: Set<ObjectIdentifier> = []
        for node in allNodes(root) {
            for constraint in node.constraints {
                var holder = node
                if usesUIKit, let second = constraint.second {
                    holder = constraint.first.view.ancestors.first { second.view.isInside($0) } ?? node
                }
                archived[ObjectIdentifier(holder), default: []].append(constraint.object)
                for case .safeArea(let view)? in [constraint.first, constraint.second] where usesUIKit || view === holder {
                    listsGuide.insert(ObjectIdentifier(view))
                }
                constraint.object.values = values(
                    of: constraint, first: object(for: constraint.first), second: constraint.second.map(object(for:)),
                    factory: factory
                )
            }
        }
        var constrained: Set<ObjectIdentifier> = []
        for node in allNodes(root) {
            for constraint in node.constraints {
                constrained.insert(ObjectIdentifier(constraint.first.view))
                if let second = constraint.second { constrained.insert(ObjectIdentifier(second.view)) }
            }
        }
        let archiver = ViewNibValues(factory: factory, resources: resources)
        for node in allNodes(root) {
            node.object.values = try archiver.view(node.element, ViewNibValues.Structure(
                subviews: node.subviews.map(\.object),
                constraints: archived[ObjectIdentifier(node)] ?? [],
                // Xcode only lists the guides that a view's own constraints name, UIKit all that are in use.
                safeArea: listsGuide.contains(ObjectIdentifier(node)) ? node.safeArea : nil,
                usesAutoLayout: constrained.contains(ObjectIdentifier(node)) || node.parent?.element.name == "stackView"
            ))
        }

        // 4. The nib.
        let filesOwner = factory.proxy("IBFilesOwner")
        let firstResponder = factory.proxy("IBFirstResponder")
        let objects = [filesOwner, firstResponder] + objectList(root: root, factory: factory)
        let empty = factory.array([])
        return NibArchive(rootValues: [
            ("UINibTopLevelObjectsKey", factory.array([filesOwner, firstResponder, .object(root.object)])),
            ("UINibObjectsKey", factory.array(objects)),
            ("UINibConnectionsKey", factory.array([factory.outlet("view", from: filesOwner, to: .object(root.object))])),
            ("UINibVisibleWindowsKey", empty),
            ("UINibAccessibilityConfigurationsKey", empty),
            ("UINibTraitStorageListsKey", empty),
            ("UINibKeyValuePairsKey", empty),
        ] + (usesUIKit ? [] : [("IBUINibLNEVersionKey", .integer(1))]), localNibEncoding: !usesUIKit)
    }

    /// Where Xcode lists a constraint among those of `owner`.
    ///
    /// Measured with storyboards that constrain every pair of items and attributes (the `N`, `O` and `G`
    /// probes in .github/ibtool-probe): first the item closest to the top left corner of the screen, then
    /// what the item is tied to, the attributes, and how long a line Interface Builder draws for it.
    private func orderKey(_ constraint: Constraint, owner: ViewNode) -> OrderKey {
        // The constraints of an item come together, those with the owner included.
        let ownerItem = Item.view(owner)
        var (item, other) = (constraint.first, constraint.second ?? ownerItem)
        if item == ownerItem, let second = constraint.second { (item, other) = (second, item) }
        let attribute = constraint.firstAttribute
        let secondAttribute = constraint.secondAttribute

        func depth(_ item: Item) -> Int { item.view.ancestors.count + (item.isView ? 0 : 1) }
        let (itemDepth, otherDepth) = (depth(item), depth(other))
        // Items deeper in the tree come first, then the owner, then the item's siblings.
        var relationship = [-Double(max(itemDepth, otherDepth))]
        let line: [CGFloat]
        if other == ownerItem {
            let center = min(attribute.centerRank, secondAttribute?.centerRank ?? 2)
            relationship += [1, Double(center)]
            line = ownerLineOrder(constraint, isOwnerFirst: constraint.first == ownerItem)
        } else {
            let sameSize = attribute == secondAttribute && [.width, .height].contains(attribute)
            relationship += itemDepth == otherDepth ? [2, sameSize ? 1 : 0] : [0, 0]
            line = lineOrder(constraint)
        }
        let relation = switch constraint.relation {
        case -1: 0.0
        case 1: 1.0
        default: 2.0
        }
        let origin = frame(of: item).origin
        return OrderKey(
            place: [(origin.x * origin.x + origin.y * origin.y).squareRoot(), origin.x],
            itemID: item.id,
            details: relationship + [
                Double(attribute.rank), Double(secondAttribute?.rank ?? -1), Double(constraint.priority), relation,
            ] + line.map(Double.init),
            id: constraint.id
        )
    }

    private struct OrderKey {
        var place: [CGFloat]
        var itemID: String
        var details: [Double]
        var id: String

        static func < (lhs: OrderKey, rhs: OrderKey) -> Bool {
            if lhs.place != rhs.place { return lhs.place.lexicographicallyPrecedes(rhs.place) }
            if lhs.itemID != rhs.itemID { return lhs.itemID < rhs.itemID }
            if lhs.details != rhs.details { return lhs.details.lexicographicallyPrecedes(rhs.details) }
            return lhs.id < rhs.id
        }
    }

    /// An item's frame on screen. Interface Builder hasn't laid out safe areas yet: they are empty, in the
    /// top left corner of their view.
    private func frame(of item: Item) -> CGRect {
        var frame = CGRect.zero
        for (index, view) in item.view.ancestors.enumerated() {
            let rect = view.element.child("rect", key: "frame")?.attributes ?? [:]
            func side(_ name: String) -> Double { rect[name].flatMap(Double.init) ?? 0 }
            frame.origin.x += side("x")
            frame.origin.y += side("y")
            if index == 0, item.isView { frame.size = CGSize(width: side("width"), height: side("height")) }
        }
        return frame
    }

    /// The same for constraints between an item and the view that holds them, which are drawn differently:
    /// longer gaps first, but the shorter way to a center.
    private func ownerLineOrder(_ constraint: Constraint, isOwnerFirst: Bool) -> [CGFloat] {
        guard let second = constraint.second, let secondAttribute = constraint.secondAttribute else { return [0, 0] }
        let attribute = constraint.firstAttribute
        let isSize = [.width, .height].contains(attribute)
        guard attribute != secondAttribute, !isSize else { return [0, 0] }
        let gap = abs(attribute.position(in: frame(of: constraint.first)) - secondAttribute.position(in: frame(of: second)))
        let isCentered = min(attribute.centerRank, secondAttribute.centerRank) < 2
        return isCentered ? [gap, 0] : [-gap, isOwnerFirst ? 1 : 0]
    }

    /// Longer lines first, then the ones further down or to the right.
    ///
    /// Items aligned with each other have a line along both of them; otherwise it spans the gap between
    /// the two attributes.
    private func lineOrder(_ constraint: Constraint) -> [CGFloat] {
        guard let second = constraint.second, let secondAttribute = constraint.secondAttribute else { return [0, 0] }
        let attribute = constraint.firstAttribute
        let (from, to) = (frame(of: constraint.first), frame(of: second))
        let both = from.union(to)
        let along = attribute.isHorizontal ? [-both.height, -both.minY] : [-both.width, -both.minX]
        let isSize = [.width, .height].contains(attribute)
        let isCentered = min(attribute.centerRank, secondAttribute.centerRank) < 2
        if !isSize, attribute == secondAttribute || isCentered, constraint.constant == 0, !constraint.isSymbolic {
            return along
        }
        let start = attribute.position(in: from)
        let end = (isSize ? attribute : secondAttribute).position(in: to)
        if start == end { return along }
        return [-abs(start - end), isSize ? 0 : -min(start, end)]
    }

    /// The keys of an `NSLayoutConstraint`, in the order it archives them.
    private func values(
        of constraint: Constraint, first: Object, second: Object?, factory: NibObjectFactory
    ) -> [(key: String, value: Value)] {
        var values: [(key: String, value: Value)] = [
            ("NSFirstItem", .object(first)),
            ("NSFirstAttributeV2", .integer(Int64(constraint.firstAttribute.rawValue))),
            ("NSFirstAttribute", .integer(Int64(constraint.firstAttribute.withoutMargin.rawValue))),
        ]
        if constraint.relation != 0 { values.append(("NSRelation", .integer(Int64(constraint.relation)))) }
        if constraint.multiplier != 1 { values.append(("NSMultiplier", .double(constraint.multiplier))) }
        if let second, let attribute = constraint.secondAttribute {
            values.append(("NSSecondItem", .object(second)))
            values.append(("NSSecondAttributeV2", .integer(Int64(attribute.rawValue))))
            values.append(("NSSecondAttribute", .integer(Int64(attribute.withoutMargin.rawValue))))
        }
        if constraint.isSymbolic {
            values.append(("NSSymbolicConstant", factory.string("NSSpace")))
        } else if constraint.constant != 0 {
            values.append(("NSConstantV2", .double(constraint.constant)))
        }
        values.append(("NSShouldBeArchived", .bool(true)))
        if constraint.priority != 1000 { values.append(("NSPriority", .integer(Int64(constraint.priority)))) }
        if let identifier = constraint.identifier {
            values.append(("NSLayoutIdentifier", factory.string(identifier)))
        }
        if !constraint.isSymbolic, constraint.legacyConstant != 0 {
            values.append(("NSConstant", .double(constraint.legacyConstant)))
        }
        return values
    }

    /// Every object of the nib, in the order Xcode finds them: breadth first from the root view, through
    /// guides, constraints and their items, and subviews.
    private func objectList(root: ViewNode, factory: NibObjectFactory) -> [Value] {
        var objects: [Value] = []
        var queue: [Item] = []
        var seen: Set<ObjectIdentifier> = []
        var seenGuides: Set<ObjectIdentifier> = []
        func visit(_ item: Item) {
            let id = ObjectIdentifier(item.view)
            if item.isView {
                guard seen.insert(id).inserted else { return }
                objects.append(.object(item.view.object))
            } else {
                guard seenGuides.insert(id).inserted else { return }
                objects.append(.object(Object("UILayoutGuide", [
                    ("UILayoutGuideOwningView", .nil),
                    ("UILayoutGuideIdentifier", factory.string("")),
                    ("UILayoutGuideOwningViewIsLocked", .bool(false)),
                    ("UILayoutGuideShouldBeArchived", .bool(false)),
                    ("UILayoutGuideAllowsNegativeDimensions", .bool(false)),
                ])))
            }
            queue.append(item)
        }
        visit(.view(root))
        var next = 0
        while next < queue.count {
            let item = queue[next]
            next += 1
            guard item.isView else { continue }
            let node = item.view
            if node.safeAreaID != nil { visit(.safeArea(node)) }
            objects += node.constraints.map { .object($0.object) }
            node.subviews.forEach { visit(.view($0)) }
            for constraint in node.constraints {
                visit(constraint.first)
                if let second = constraint.second { visit(second) }
            }
        }
        return objects
    }

    private func makeConstraint(_ element: Element, item: (String?) throws -> Item) throws -> Constraint {
        guard element.name == "constraint" else { throw StoryboardError.unsupported("<\(element.name)> constraints") }
        let attributes = element.attributes
        for name in attributes.keys {
            guard ["firstItem", "firstAttribute", "secondItem", "secondAttribute", "constant", "multiplier", "priority",
                   "relation", "id", "symbolic", "identifier"].contains(name)
            else { throw StoryboardError.unsupported("constraint attribute \(name)") }
        }
        func layoutAttribute(_ name: String?) throws -> LayoutAttribute {
            guard let name, let value = LayoutAttribute(name: name) else {
                throw StoryboardError.unsupported("layout attribute \(name ?? "none")")
            }
            return value
        }
        let first = try item(attributes["firstItem"])
        let firstAttribute = try layoutAttribute(attributes["firstAttribute"])
        var second: Item?
        var secondAttribute: LayoutAttribute?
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
            id: attributes["id"] ?? "", first: first, firstAttribute: firstAttribute, second: second, secondAttribute: secondAttribute,
            // Xcode keeps multipliers in single precision.
            relation: relation, multiplier: Double(Float(multiplier)), constant: Double(attributes["constant"] ?? "0") ?? 0,
            isSymbolic: attributes["symbolic"] == "YES", priority: Int(attributes["priority"] ?? "1000") ?? 1000,
            identifier: attributes["identifier"]
        )
    }
}

/// `NSLayoutConstraint.Attribute`.
private enum LayoutAttribute: Int {
    case left = 1, right, top, bottom, leading, trailing, width, height, centerX, centerY, lastBaseline, firstBaseline
    case leftMargin, rightMargin, topMargin, bottomMargin, leadingMargin, trailingMargin
    case centerXWithinMargins, centerYWithinMargins

    private static let names: [String: LayoutAttribute] = [
        "left": .left, "right": .right, "top": .top, "bottom": .bottom, "leading": .leading, "trailing": .trailing,
        "width": .width, "height": .height, "centerX": .centerX, "centerY": .centerY, "baseline": .lastBaseline,
        "lastBaseline": .lastBaseline, "firstBaseline": .firstBaseline, "leftMargin": .leftMargin,
        "rightMargin": .rightMargin, "topMargin": .topMargin, "bottomMargin": .bottomMargin,
        "leadingMargin": .leadingMargin, "trailingMargin": .trailingMargin,
        "centerXWithinMargins": .centerXWithinMargins, "centerYWithinMargins": .centerYWithinMargins,
    ]

    /// The order Xcode lists an item's constraints in.
    private static let order: [LayoutAttribute] = [
        .centerXWithinMargins, .centerX, .rightMargin, .leftMargin, .right, .left, .trailingMargin, .leadingMargin,
        .trailing, .leading, .width, .centerYWithinMargins, .centerY, .topMargin, .bottomMargin, .bottom, .top,
        .firstBaseline, .lastBaseline, .height,
    ]

    init?(name: String) {
        guard let attribute = Self.names[name] else { return nil }
        self = attribute
    }

    var rank: Int { Self.order.firstIndex(of: self)! }

    /// Constraints with the owner list the centered ones first.
    var centerRank: Int {
        switch self {
        case .centerX, .centerXWithinMargins: 0
        case .centerY, .centerYWithinMargins: 1
        default: 2
        }
    }

    var isHorizontal: Bool {
        switch withoutMargin {
        case .left, .right, .leading, .trailing, .width, .centerX: true
        default: false
        }
    }

    /// Where a line for the attribute starts; for sizes, that is the view's origin.
    func position(in frame: CGRect) -> CGFloat {
        switch withoutMargin {
        case .left, .leading, .width: frame.minX
        case .right, .trailing: frame.maxX
        case .centerX: frame.midX
        case .bottom, .lastBaseline: frame.maxY
        case .centerY: frame.midY
        default: frame.minY
        }
    }

    /// The attribute as iOS 7, which had no margins, knows it.
    var withoutMargin: LayoutAttribute {
        switch self {
        case .leftMargin: .left
        case .rightMargin: .right
        case .topMargin: .top
        case .bottomMargin: .bottom
        case .leadingMargin: .leading
        case .trailingMargin: .trailing
        case .centerXWithinMargins: .centerX
        case .centerYWithinMargins: .centerY
        default: self
        }
    }

    /// How far the margin lies from `withoutMargin`.
    var marginOffset: Double {
        switch self {
        case .leftMargin, .topMargin, .leadingMargin: 8
        case .rightMargin, .bottomMargin, .trailingMargin: -8
        default: 0
        }
    }
}
