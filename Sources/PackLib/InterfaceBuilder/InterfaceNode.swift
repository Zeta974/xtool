import Foundation

/// An object of the document (a view, a bar item, a view controller...), with the object the nib gets for it.
final class InterfaceNode {
    typealias Element = CoreDataModel.Element
    typealias Object = NibArchive.Object

    let element: Element
    /// The element without what varies for the device that Interface Builder shows.
    let original: Element
    let id: String
    /// The UIKit class Interface Builder's element stands for.
    let className: String
    /// The class set in Interface Builder; UIKit then archives a `UIClassSwapper`.
    let customClass: String?
    let object: Object
    weak var parent: InterfaceNode?
    /// The views inside, in archived order.
    var subviews: [InterfaceNode] = []
    /// Other objects inside, in the order the nib lists them.
    var links: [InterfaceNode] = []
    /// The objects inside by their `key`.
    var named: [String: InterfaceNode] = [:]
    var guides: [LayoutGuide] = []
    var constraints: [Constraint] = []

    /// Prototype cells and the like, which get nibs of their own.
    var prototypes: [Prototype] = []

    struct Prototype {
        enum Kind { case cell, header, footer }

        var kind: Kind
        var reuseIdentifier: String
        var nib: InterfaceNib
    }

    /// What the storyboard knows about a view controller.
    var controller: Controller?
    /// The name of the view controller a segue shows.
    var destinationName: String?

    final class Controller {
        /// The storyboard identifier, also of controllers that were given none.
        let name: String
        var viewNib: InterfaceNib?
        var viewNibName: String?
        weak var parent: InterfaceNode?
        var children: [InterfaceNode] = []
        var templates: [InterfaceNode] = []
        /// The scene's other objects.
        var keptAlive: [InterfaceNode] = []
        /// The navigation item UIKit makes for a screen without one.
        var impliedNavigationItem: NibArchive.Object?
        /// The tab bar item UIKit makes for a screen of a XIB without one.
        var impliedTabBarItem: NibArchive.Object?
        /// The screen a split view shows where there's no room for its columns.
        var compact: InterfaceNode?

        init(name: String) { self.name = name }
    }

    /// The controller a bar belongs to.
    var controllerOfBar: InterfaceNode? {
        guard let parent, parent.controller != nil, ["navigationBar", "toolbar", "tabBar"].contains(element.attributes["key"])
        else { return nil }
        return parent
    }

    var tabBarItem: Object? { named["tabBarItem"]?.object ?? controller?.impliedTabBarItem }

    /// The bar of the navigation controller whose first screen this is.
    var navigationBar: InterfaceNode? {
        guard let parent = controller?.parent, parent.controller?.children.first === self else { return nil }
        return parent.named["navigationBar"]
    }

    /// The bar that shows a navigation item.
    var barOfItem: InterfaceNode? { parent?.className == "UINavigationBar" ? parent : parent?.navigationBar }

    /// The constraints the view holds once archived, and the guides it lists.
    var archivedConstraints: [Object] = []
    var archivedGuides: [LayoutGuide] = []
    /// Objects UIKit makes for the view that it archives in more than one place.
    var companions: [Object] = []
    /// Whether Auto Layout places the view: a constraint names it or a stack view arranges it.
    var usesAutoLayout = false
    /// The frame, if it isn't the one in the document.
    var frame: CGRect?

    init(
        element: Element, original: Element? = nil, id: String, className: String, customClass: String?, parent: InterfaceNode?,
        isSwapped: Bool = false
    ) {
        self.element = element
        self.original = original ?? element
        self.id = id
        self.className = className
        self.customClass = customClass
        self.parent = parent
        object = Object(customClass != nil || isSwapped ? "UIClassSwapper" : className)
    }

    var ancestors: [InterfaceNode] {
        var chain: [InterfaceNode] = [self]
        while let next = chain.last?.parent { chain.append(next) }
        return chain
    }

    func isInside(_ other: InterfaceNode) -> Bool { ancestors.contains { $0 === other } }

    /// The view and everything inside it, depth first.
    var allViews: [InterfaceNode] { [self] + subviews.flatMap(\.allViews) }

    /// The frame relative to the parent, as the document has it.
    var documentFrame: CGRect {
        let rect = element.child("rect", key: "frame")?.attributes ?? [:]
        func side(_ name: String) -> Double { rect[name].flatMap(Double.init) ?? 0 }
        return CGRect(x: side("x"), y: side("y"), width: side("width"), height: side("height"))
    }
}

/// A layout guide of a view, as `<viewLayoutGuide>` or `<viewControllerLayoutGuide>` names it.
final class LayoutGuide {
    enum Kind: String {
        case safeArea
        case content = "contentLayoutGuide"
        case frame = "frameLayoutGuide"
        case keyboard
        /// The guides of view controllers before iOS 11, which are hidden subviews.
        case top, bottom
    }

    let id: String
    let kind: Kind
    unowned let owner: InterfaceNode
    let object: NibArchive.Object

    init(id: String, kind: Kind, owner: InterfaceNode) {
        self.id = id
        self.kind = kind
        self.owner = owner
        let className = switch kind {
        case .safeArea, .frame: "UILayoutGuide"
        case .content: "_UIScrollViewLayoutGuide"
        case .top, .bottom: "_UILayoutGuide"
        case .keyboard: "UIKeyboardLayoutGuide"
        }
        object = NibArchive.Object(className)
    }

    /// The constraints a view controller replaces when it moves its guides; they belong to the view.
    private(set) var provisionalConstraints: [NibArchive.Value] = []

    var isView: Bool { kind == .top || kind == .bottom }

    /// The guide's own constraints, which tie it to its view.
    func values(factory: NibObjectFactory) -> [(key: String, value: NibArchive.Value)] {
        let view = owner.object
        if isView { return viewValues(factory: factory) }
        let name = switch kind {
        case .content: "UIScrollView-contentLayoutGuide"
        case .frame: "UIScrollView-frameLayoutGuide"
        case .keyboard: "UIViewKeyboardLayoutGuide"
        default: "UIViewSafeAreaLayoutGuide"
        }
        func system(
            _ first: NibArchive.Object, _ attribute: LayoutAttribute, _ second: NibArchive.Object, _ side: String
        ) -> NibArchive.Value {
            Self.constraint(first, attribute, second, archived: false, identifier: factory.string("\(name)-\(side)"))
        }
        let constraints: [NibArchive.Value] = switch kind {
        case .keyboard: []
        case .content:
            [system(object, .left, view, "minX"), system(object, .top, view, "minY")]
        case .frame:
            [system(object, .left, view, "minX"), system(object, .top, view, "minY"),
             system(object, .width, view, "width"), system(object, .height, view, "height")]
        default:
            [system(object, .top, view, "top"), system(object, .left, view, "left"),
             system(view, .bottom, object, "bottom"), system(view, .right, object, "right")]
        }
        return [
            ("UILayoutGuideOwningView", .object(view)),
            ("UILayoutGuideIdentifier", factory.string(name)),
            ("UILayoutGuideOwningViewIsLocked", .bool(true)),
            ("UILayoutGuideShouldBeArchived", .bool(kind == .safeArea)),
            ("UILayoutGuideAllowsNegativeDimensions", .bool(kind == .safeArea)),
            ("UILayoutGuideSystemConstraints", kind == .keyboard ? .nil : factory.array(constraints)),
        ] + (kind != .keyboard ? [] : [
            ("UIKeyboardLayoutGuideFollowsUndocked", .bool(false)), ("UIKeyboardLayoutGuideUsesBottomSafeArea", .bool(false)),
            ("UIKeyboardLayoutGuideKeyboardDismissPadding", .double(0)),
        ])
    }

    private func viewValues(factory: NibObjectFactory) -> [(key: String, value: NibArchive.Value)] {
        let view = owner.object
        let edge = kind == .top
            ? Self.constraint(object, .top, view) : Self.constraint(view, .bottom, object)
        let height = Self.constraint(object, .height, nil)
        provisionalConstraints = [Self.constraint(object, .leading, view)] + (kind == .top ? [edge, height] : [height, edge])
        return [
            ("UIDeepDrawRect", .bool(true)), ("UIOpaque", .bool(true)), ("UIHidden", .bool(true)),
            ("UIAutoresizeSubviews", .bool(true)),
            ("UIViewDoesNotTranslateAutoresizingMaskIntoConstraints", .bool(true)),
            ("UIViewAutolayoutConstraints", factory.array([.object(NibArchive.Object("_UILayoutSupportConstraint", [
                ("NSFirstItem", .object(object)), ("NSFirstAttributeV2", .integer(7)), ("NSFirstAttribute", .integer(7)),
                ("NSShouldBeArchived", .bool(true)), ("NSPriority", .integer(999)),
            ]))], mutable: true)),
            ("UIViewSemanticContentAttribute", .integer(0)),
            ("UIViewLargeContentStoredProperties", .nil),
            ("_UILayoutGuideIdentifier", factory.string(kind == .top ? "_UIViewControllerTop" : "_UIViewControllerBottom")),
            ("_UILayoutGuideConstraintsToRemove", factory.array(provisionalConstraints)),
        ]
    }

    private static func constraint(
        _ first: NibArchive.Object, _ attribute: LayoutAttribute, _ second: NibArchive.Object?, archived: Bool = true,
        identifier: NibArchive.Value? = nil
    ) -> NibArchive.Value {
        let number = NibArchive.Value.integer(Int64(attribute.rawValue))
        var values: [(key: String, value: NibArchive.Value)] = [
            ("NSFirstItem", .object(first)), ("NSFirstAttributeV2", number), ("NSFirstAttribute", number),
        ]
        if let second {
            values += [("NSSecondItem", .object(second)), ("NSSecondAttributeV2", number), ("NSSecondAttribute", number)]
        }
        values.append(("NSShouldBeArchived", .bool(archived)))
        if let identifier { values.append(("NSLayoutIdentifier", identifier)) }
        return .object(NibArchive.Object("NSLayoutConstraint", values))
    }
}
