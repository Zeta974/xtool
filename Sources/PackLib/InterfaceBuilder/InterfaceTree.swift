import Foundation

/// Finds the objects in an element of the document and how they belong together.
final class InterfaceTree {
    typealias Element = CoreDataModel.Element

    private let nib: InterfaceNib
    /// Objects the nib needs next to the element's.
    private(set) var companions: [InterfaceNode] = []

    init(nib: InterfaceNib) {
        self.nib = nib
    }

    func node(_ element: Element, parent: InterfaceNode?, isSwapped: Bool = false) throws -> InterfaceNode {
        guard let className = InterfaceClasses.name(of: element), let id = element.attributes["id"] else {
            throw StoryboardError.unsupported("<\(element.name)> objects")
        }
        // A segue's class goes in its template.
        let isSegue = className.hasSuffix("SegueTemplate") || className == "UIProxyObject"
        let node = InterfaceNode(
            element: try InterfaceVariation.merged(element), original: element, id: id,
            className: Self.className(of: element, in: parent) ?? className,
            customClass: isSegue ? nil : try nib.document.customClassName(of: element), parent: parent,
            isSwapped: isSwapped
        )
        try addChildren(to: node)
        nib.register(node)
        return node
    }

    /// Views that UIKit makes from a class of its own.
    private static func className(of element: Element, in parent: InterfaceNode?) -> String? {
        let key = element.attributes["key"]
        switch parent?.className {
        case "UIVisualEffectView" where key == "contentView": return "_UIVisualEffectContentView"
        case "UITableViewCellContentView" where key == "textLabel" || key == "detailTextLabel": return "UITableViewLabel"
        default: return nil
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func addChildren(to node: InterfaceNode) throws {
        for child in node.element.children {
            let key = child.attributes["key"]
            switch child.name {
            case "subviews":
                node.subviews += try child.children.map { try self.node($0, parent: node) }
            case "viewLayoutGuide":
                // ibtool leaves the options of the keyboard's guide out.
                guard Set(child.attributes.keys).isSubset(of: ["key", "id", "followsUndockedKeyboard", "usesBottomSafeArea"]) else {
                    throw StoryboardError.unsupported("options of the layout guide \(key ?? "")")
                }
                guard let key, let id = child.attributes["id"], let kind = LayoutGuide.Kind(rawValue: key),
                      kind != .top, kind != .bottom
                else {
                    throw StoryboardError.unsupported("the layout guide \(key ?? "")")
                }
                node.guides.append(LayoutGuide(id: id, kind: kind, owner: node))
            case "items", "toolbarItems", "leftBarButtonItems", "rightBarButtonItems":
                node.links += try child.children.map { try self.node($0, parent: node) }
            case "viewControllers":
                // The screens of a container in a XIB.
                let context = InterfaceNode.Controller(name: "")
                context.children = try child.children.map { try self.node($0, parent: nil) }
                for child in context.children {
                    child.controller = InterfaceNode.Controller(name: "")
                    child.controller?.parent = node
                    if node.className == "UITabBarController", child.named["tabBarItem"] == nil {
                        child.controller?.impliedTabBarItem = .init("UITabBarItem", [("UIEnabled", .bool(true))])
                    }
                }
                node.controller = context
            case "cells" where node.className == "UITableViewSection":
                node.links += try child.children.map { try self.node($0, parent: nil) }
            case "prototypes", "cells":
                try child.children.forEach { try addPrototype($0, kind: .cell, to: node) }
            case "collectionReusableView" where key == "sectionHeaderView":
                try addPrototype(child, kind: .header, to: node)
            case "collectionReusableView" where key == "sectionFooterView":
                try addPrototype(child, kind: .footer, to: node)
            case "sections":
                try addSections(child, to: node)
            case _ where key != nil && InterfaceClasses.name(of: child) != nil && child.attributes["id"] != nil
                || child.name == "navigationBarAppearance" || child.name == "tabBarAppearance":
                var child = child
                // Appearances have no id.
                if child.attributes["id"] == nil { child.attributes["id"] = "\(node.id) \(key ?? "")" }
                let object = try self.node(child, parent: node)
                node.named[key ?? child.name] = object
                if key == "contentView", node.className != "UIVisualEffectView" {
                    node.subviews.append(object)
                } else {
                    node.links.append(object)
                }
            default:
                continue
            }
        }
        node.links += node.controller?.children ?? []
        try arrange(node)
    }

    /// Puts what belongs to views of some classes in Xcode's order.
    private func arrange(_ node: InterfaceNode) throws {
        switch node.className {
        case "UITableView":
            // The table lays out its header and footer.
            let views = [node.named["tableFooterView"], node.named["tableHeaderView"]].compactMap { $0 }
            let width = node.documentFrame.width
            let headerHeight = node.named["tableHeaderView"]?.documentFrame.height ?? 0
            if let header = node.named["tableHeaderView"] {
                header.frame = CGRect(x: 0, y: 0, width: width, height: headerHeight)
            }
            if let footer = node.named["tableFooterView"] {
                let frame = footer.documentFrame
                footer.frame = CGRect(x: frame.minX, y: headerHeight, width: width, height: frame.height)
            }
            node.subviews = views + node.subviews
        case "UITableViewCell":
            guard let content = node.named["contentView"] else { throw StoryboardError.invalid("a cell without a content view") }
            for key in ["detailTextLabel", "imageView", "textLabel"] {
                guard let id = node.element.attributes[key], let view = content.allViews.first(where: { $0.id == id })
                else { continue }
                node.named[key] = view
                node.links.append(view)
            }
        case "UINavigationBar", "UITabBar", "UIToolbar":
            // Appearances first, by name.
            let appearances = node.links.filter { $0.className.hasSuffix("Appearance") }
                .sorted { ($0.element.attributes["key"] ?? "") < ($1.element.attributes["key"] ?? "") }
            node.links = appearances + node.links.filter { !$0.className.hasSuffix("Appearance") }
        default:
            break
        }
    }

    /// A prototype gets its own nib, which the app loads for every new cell.
    private func addPrototype(_ element: Element, kind: InterfaceNode.Prototype.Kind, to node: InterfaceNode) throws {
        // The app could never ask for one without an identifier: Xcode leaves it out.
        guard let identifier = element.attributes["reuseIdentifier"], !identifier.isEmpty else { return }
        let prototype = InterfaceNib(document: nib.document, enclosing: nib)
        try prototype.add(topLevel: element)
        node.prototypes.append(.init(kind: kind, reuseIdentifier: identifier, nib: prototype))
    }

    /// The rows of a static table belong to a data source that Xcode makes for them.
    private func addSections(_ sections: Element, to node: InterfaceNode) throws {
        let source = InterfaceNode(
            element: Element(name: "tableViewDataSource", attributes: [:], children: []), id: "\(node.id) sections",
            className: "UITableViewDataSource", customClass: nil, parent: nil
        )
        for element in sections.children {
            source.links.append(try self.node(element, parent: nil))
        }
        companions.append(source)
        nib.ownConnections.append(("staticDataSource", nib.filesOwner, source.object))
    }
}
