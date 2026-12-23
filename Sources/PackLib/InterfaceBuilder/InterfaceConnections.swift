import Foundation

/// The outlets, actions and segues in a part of the document.
struct InterfaceConnections {
    typealias Element = CoreDataModel.Element

    struct Segue {
        var element: Element
        /// The object that triggers the segue.
        var source: Element

        var destination: String { element.attributes["destination"] ?? "" }
        var kind: String { element.attributes["kind"] ?? "" }
        var isCompact: Bool { element.attributes["relationship"] == "compactViewController" }
    }

    private(set) var connections: [InterfaceNib.Connection] = []
    private(set) var segues: [Segue] = []

    /// `UIControl.Event`.
    private static let events: [String: Int64] = [
        "touchDown": 1, "touchDownRepeat": 2, "touchDragInside": 4, "touchDragOutside": 8, "touchDragEnter": 16,
        "touchDragExit": 32, "touchUpInside": 64, "touchUpOutside": 128, "touchCancel": 256, "valueChanged": 4096,
        "primaryActionTriggered": 8192, "editingDidBegin": 65536, "editingChanged": 131_072,
        "editingDidEnd": 262_144, "editingDidEndOnExit": 524_288, "allTouchEvents": 0xFFF, "allEditingEvents": 0xF0000,
        "allEvents": 0xFFFF_FFFF,
    ]

    init() {}

    init(in elements: [Element]) throws {
        for element in elements { try collect(element) }
        // A control performs one segue per trigger, the last one.
        segues = segues.enumerated().filter { index, segue in
            let isManual = InterfaceClasses.name(of: segue.source).map { InterfaceClasses.controllers.values.contains($0) } ?? true
            return isManual || !segues[(index + 1)...].contains {
                $0.source.attributes["id"] == segue.source.attributes["id"]
                    && $0.element.attributes["trigger"] == segue.element.attributes["trigger"]
            }
        }.map(\.element)
        // Xcode makes the outlet collections first.
        connections = connections.filter(\.isCollection) + connections.filter { !$0.isCollection }
    }

    private mutating func collect(_ element: Element) throws {
        let own = element.attributes["id"] == nil ? [] : element.child("connections")?.children ?? []
        for connection in own where connection.name == "segue" { segues.append(Segue(element: connection, source: element)) }
        for child in element.children {
            if child.name != "connections" { try collect(child); continue }
            guard let source = element.attributes["id"] else { continue }
            for connection in own where connection.name != "segue" { try add(connection, from: source) }
        }
    }

    private mutating func add(_ element: Element, from source: String) throws {
        let attributes = element.attributes
        guard let destination = attributes["destination"] else {
            throw StoryboardError.invalid("a connection without a destination")
        }
        switch element.name {
        case "outlet":
            connections.append(.init(label: attributes["property"] ?? "", source: source, destination: destination))
        case "outletCollection":
            connections.append(.init(
                kind: .collection(className: attributes["collectionClass"] ?? "NSArray", appends: attributes["appends"] == "YES"),
                label: attributes["property"] ?? "", source: source, destination: destination
            ))
        case "action":
            let event = attributes["eventType"]
            // ibtool has no mask for menu actions.
            let hasMask = event != nil && event != "menuActionTriggered"
            guard let mask = hasMask ? Self.events[event ?? ""].map(Optional.some) : .some(nil) else {
                throw StoryboardError.unsupported("the event \(event ?? "")")
            }
            connections.append(.init(
                kind: .action(events: mask), label: attributes["selector"] ?? "", source: source, destination: destination
            ))
        default:
            throw StoryboardError.unsupported("<\(element.name)> connections")
        }
    }
}

extension InterfaceConnections.Segue {
    /// What makes the segue's template act: the connection between it and the object it belongs to.
    func trigger(template: String) throws -> InterfaceNib.Connection? {
        let id = source.attributes["id"] ?? ""
        if kind == "embed" { return .init(label: "containerView", source: template, destination: id) }
        switch InterfaceClasses.name(of: source) {
        case "UITableViewCell", "UICollectionViewCell":
            let isAccessory = element.attributes["trigger"] == "accessoryAction"
            return .init(
                label: isAccessory ? "accessoryActionSegueTemplate" : "selectionSegueTemplate", source: id, destination: template
            )
        case let name? where name == "UIBarButtonItem" || name.hasSuffix("GestureRecognizer"):
            return .init(kind: .action(events: nil), label: "perform:", source: id, destination: template)
        case "UIButton":
            return .init(kind: .action(events: 64), label: "perform:", source: id, destination: template)
        case let name? where InterfaceClasses.controllers.values.contains(name):
            // Performed by the app's code.
            return nil
        case let name:
            throw StoryboardError.unsupported("segues from \(name ?? source.name)")
        }
    }
}
