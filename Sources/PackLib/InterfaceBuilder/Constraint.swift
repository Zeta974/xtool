import Foundation

/// What a constraint can name: a view or a layout guide.
enum LayoutItem {
    case view(InterfaceNode)
    case guide(LayoutGuide)

    var view: InterfaceNode {
        switch self {
        case .view(let node): node
        case .guide(let guide): guide.owner
        }
    }

    var isView: Bool {
        if case .view = self { true } else { false }
    }

    var id: String {
        switch self {
        case .view(let node): node.id
        case .guide(let guide): guide.id
        }
    }

    var object: NibArchive.Object {
        switch self {
        case .view(let node): node.object
        case .guide(let guide): guide.object
        }
    }

    static func == (lhs: LayoutItem, rhs: LayoutItem) -> Bool { lhs.object === rhs.object }
}

/// A `<constraint>` between items of the document.
struct Constraint {
    typealias Element = CoreDataModel.Element
    typealias Item = LayoutItem

    let element: Element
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
    let object = NibArchive.Object("NSLayoutConstraint")

    /// The constant for `NSConstant`, which knows no margins: those are 8 points inside the edge.
    private var legacyConstant: Double {
        func offset(_ item: Item?, _ attribute: LayoutAttribute?) -> Double {
            // Stack views have no margins.
            item?.view.element.name == "stackView" ? 0 : attribute?.marginOffset ?? 0
        }
        return constant - offset(first, firstAttribute) + offset(second, secondAttribute)
    }

    /// `item`: the view or guide with an id, or the view that holds the constraint for nil.
    init(_ element: Element, item: (String?) throws -> Item) throws {
        guard element.name == "constraint" else { throw StoryboardError.unsupported("<\(element.name)> constraints") }
        let attributes = try InterfaceVariation.merged(element).attributes
        for name in attributes.keys {
            guard ["firstItem", "firstAttribute", "secondItem", "secondAttribute", "constant", "multiplier", "priority",
                   "relation", "id", "symbolic", "identifier", "installed"].contains(name)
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
        self.element = element
        id = attributes["id"] ?? ""
        self.first = first
        self.firstAttribute = firstAttribute
        self.second = second
        self.secondAttribute = secondAttribute
        self.relation = relation
        // Xcode keeps multipliers in single precision.
        self.multiplier = Double(Float(multiplier))
        constant = Double(attributes["constant"] ?? "0") ?? 0
        isSymbolic = attributes["symbolic"] == "YES"
        priority = Int(attributes["priority"] ?? "1000") ?? 1000
        identifier = attributes["identifier"]
    }

    /// The keys of an `NSLayoutConstraint`, in the order it archives them.
    func values(factory: NibObjectFactory) -> [(key: String, value: NibArchive.Value)] {
        var values: [(key: String, value: NibArchive.Value)] = [
            ("NSFirstItem", .object(first.object)),
            ("NSFirstAttributeV2", .integer(Int64(firstAttribute.rawValue))),
            ("NSFirstAttribute", .integer(Int64(firstAttribute.withoutMargin.rawValue))),
        ]
        if relation != 0 { values.append(("NSRelation", .integer(Int64(relation)))) }
        if multiplier != 1 { values.append(("NSMultiplier", .double(multiplier))) }
        if let second, let attribute = secondAttribute {
            values.append(("NSSecondItem", .object(second.object)))
            values.append(("NSSecondAttributeV2", .integer(Int64(attribute.rawValue))))
            values.append(("NSSecondAttribute", .integer(Int64(attribute.withoutMargin.rawValue))))
        }
        if isSymbolic {
            values.append(("NSSymbolicConstant", factory.string("NSSpace")))
        } else if constant != 0 {
            values.append(("NSConstantV2", .double(constant)))
        }
        values.append(("NSShouldBeArchived", .bool(true)))
        if priority != 1000 { values.append(("NSPriority", .integer(Int64(priority)))) }
        if let identifier = identifier {
            values.append(("NSLayoutIdentifier", factory.string(identifier)))
        }
        if !isSymbolic, legacyConstant != 0 {
            values.append(("NSConstant", .double(legacyConstant)))
        }
        return values
    }
}
