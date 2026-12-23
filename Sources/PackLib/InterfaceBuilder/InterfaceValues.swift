import Foundation

/// The values UIKit's classes archive, in the order their `encode(with:)` writes them.
///
/// Worked out from what Xcode 26.6 makes of the documents in .github/ibtool-probe.
struct InterfaceValues {
    typealias Element = CoreDataModel.Element
    typealias Object = NibArchive.Object
    typealias Value = NibArchive.Value
    typealias Values = [(key: String, value: Value)]

    let nib: InterfaceNib
    let factory: NibObjectFactory
    var resources: Resources { nib.document.resources }

    /// Children of an element that the nib builder reads.
    private static let structure = [
        "connections", "userDefinedRuntimeAttributes", "accessibility", "subviews", "constraints", "viewLayoutGuide",
        "items", "toolbarItems", "leftBarButtonItems", "rightBarButtonItems", "prototypes", "cells", "sections",
        "collectionReusableView", "viewControllers",
    ]

    func values(of node: InterfaceNode) throws -> Values {
        let reader = ElementReader(node.element, ignoring: ["customClass", "customModule", "customModuleProvider"])
        Self.structure.forEach { reader.all($0) }
        reader.skip(keys: Set(node.named.keys))
        let element = node.element.name
        var values = if InterfaceClasses.views[element] != nil {
            try view(node, reader)
        } else if InterfaceClasses.controllers[element] != nil {
            try controller(node, reader)
        } else if InterfaceClasses.gestureRecognizers[element] != nil {
            try gestureRecognizer(node, reader)
        } else {
            try object(node, reader)
        }
        try variations(reader)
        // Only for Interface Builder's canvas.
        reader.skip(keys: ["simulatedDestinationMetrics"])
        try reader.finish()
        if node.object.className == "UIClassSwapper" {
            values += [
                ("UIClassName", factory.string(node.customClass ?? node.className)),
                ("UIOriginalClassName", factory.string(node.className)),
            ]
        }
        return values
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func object(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        switch node.className {
        case "UICustomObject": return []
        case "UIProxyObject":
            // A XIB's placeholder for an object the app provides.
            let name = reader.string("placeholderIdentifier") ?? ""
            return [("UIProxiedObjectIdentifier", factory.string(name))]
        case "UIBarButtonItem": return try barButtonItem(node, reader)
        case "UINavigationItem": return try navigationItem(node, reader)
        case "UITabBarItem": return try tabBarItem(reader)
        case "UINavigationBarAppearance": return try appearance(reader)
        case "UITabBarAppearance": return try tabBarAppearance(reader)
        case "UICollectionViewFlowLayout": return try flowLayout(reader)
        case "UICollectionViewLayout": return []
        case "UITableViewDataSource":
            return [("UITableSections", factory.array(node.links.map { .object($0.object) }))]
        case "UITableViewSection": return try tableSection(node, reader)
        case let name where name.hasSuffix("SegueTemplate"): return try segueTemplate(node, reader)
        case let name: throw StoryboardError.unsupported("\(name) objects")
        }
    }

    // MARK: UIView

    static let contentModes = [
        "scaleToFill": 0, "scaleAspectFit": 1, "scaleAspectFill": 2, "redraw": 3, "center": 4, "top": 5, "bottom": 6,
        "left": 7, "right": 8, "topLeft": 9, "topRight": 10, "bottomLeft": 11, "bottomRight": 12,
    ]
    private static let semanticContentAttributes = [
        "unspecified": 0, "playback": 1, "spatial": 2, "forceLeftToRight": 3, "forceRightToLeft": 4,
    ]
    /// These always store how firmly they keep their size.
    private static let storesHugging: Set<String> = [
        "UISlider", "UIStepper", "UIPageControl", "UIPickerView", "UIColorWell", "UISearchBar", "UIToolbar", "UINavigationBar",
        "UITabBar", "UISegmentedControl",
    ]
    /// These hold on to their size more firmly than other views.
    private static let firmViews: Set<String> = ["UISwitch", "UIActivityIndicatorView"]

    // One branch per archived key, in UIView's order.
    // swiftlint:disable:next cyclomatic_complexity
    private func view(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        guard let sides = try reader.geometry("rect", key: "frame", ["x", "y", "width", "height"]) else {
            throw StoryboardError.invalid("<\(node.element.name)> without a frame")
        }
        let documentFrame = CGRect(x: sides[0], y: sides[1], width: sides[2], height: sides[3])
        let frame = try frame(node, node.frame ?? documentFrame)
        var values: Values = [
            ("UIBounds", NibObjectFactory.geometry(0, 0, frame.width, frame.height)),
            ("UICenter", NibObjectFactory.geometry(frame.minX + frame.width / 2, frame.minY + frame.height / 2)),
        ]
        let subviews = try archivedSubviews(node, reader, size: frame.size)
        if !subviews.isEmpty { values.append(("UISubviews", factory.array(subviews.map { .object($0) }, mutable: true))) }
        values += try backgroundColor(node, reader)
        values.append(("UIDeepDrawRect", .bool(true)))
        if try isOpaque(node, reader) { values.append(("UIOpaque", .bool(true))) }
        // UIKit's order differs from that of Xcode's own encoder.
        let multipleTouch: Values = try reader.bool("multipleTouchEnabled", default: false)
            ? [("UIMultipleTouchEnabled", .bool(true))] : []
        if !factory.usesUIKit { values += multipleTouch }
        let isHidden = try reader.bool("hidden", default: false)
        if try hides(node) ?? isHidden {
            values.append(("UIHidden", .bool(true)))
        }
        if let tag = try reader.integer("tag"), tag != 0 { values.append(("UITag", .integer(tag))) }
        if try !reader.bool("userInteractionEnabled", default: true) {
            values.append(("UIUserInteractionDisabled", .bool(true)))
        }
        if factory.usesUIKit { values += multipleTouch }
        if try reader.bool("autoresizesSubviews", default: true) {
            values.append(("UIAutoresizeSubviews", .bool(true)))
        }
        let mask = try controllerBarMask(node, reader) ?? autoresizingMask(reader)
        if mask != 0 { values.append(("UIAutoresizingMask", .integer(mask))) }
        if let alpha = try reader.number("alpha"), alpha != 1 { values.append(("UIAlpha", .float(Float(alpha)))) }
        if ["UIVisualEffectView", "_UIVisualEffectContentView", "UIWindow"].contains(node.className) {
            values.append(("UIShouldNotAdaptToMaterials", .bool(true)))
        }
        let restoration: Values = reader.string("restorationIdentifier").map {
            [("UIRestorationIdentifier", factory.string($0))]
        } ?? []
        if !factory.usesUIKit { values += restoration }
        if try !reader.bool("clearsContextBeforeDrawing", default: true) {
            values.append(("UIClearsContextBeforeDrawing", .bool(false)))
        }
        let contentMode = try reader.value("contentMode", in: Self.contentModes, default: 0)
        // topLeft is never archived.
        if contentMode != 0, contentMode != 9 { values.append(("UIContentMode", .integer(Int64(contentMode)))) }
        // Text views that don't scroll don't clip.
        let isStill = node.className == "UITextView" && node.element.attributes["scrollEnabled"] == "NO"
        if try reader.bool("clipsSubviews", default: false), !isStill { values.append(("UIClipsToBounds", .bool(true))) }
        // These store it with their other colors.
        let hasColor = node.className == "UIActivityIndicatorView" && node.element.child("color", key: "color") != nil
        if hasColor || !["UIActivityIndicatorView", "UISwitch"].contains(node.className) {
            let key = node.className == "UISegmentedControl" ? "UISegmentedControlTintColor" : "UITintColor"
            try values += color(reader, "tintColor", as: key)
        }
        if node.className == "_UIVisualEffectContentView", let effect = node.parent?.element.child("vibrancyEffect") {
            // What's inside is drawn in the effect's color.
            values.append(("UITintColor", factory.color(effect.attributes["style"] == "label"
                ? ColorValue(components: .white(0, alpha: 0.96))
                : ColorValue(components: .white(1, alpha: 1), systemName: "whiteColor"))))
        }
        let preservesMargins = try reader.bool("preservesSuperviewLayoutMargins", default: false)
        if preservesMargins, !factory.usesUIKit { values.append(("UIViewPreservesSuperviewMargins", .bool(true))) }
        let translates = try reader.bool("translatesAutoresizingMaskIntoConstraints", default: true)
        let isTiedToCell = node.usesAutoLayout && node.element.attributes["key"] == "contentView"
            && node.className != "UITableViewCellContentView"
        if !translates || isTiedToCell,
           node.usesAutoLayout || (node.className == "UIStackView" && !node.subviews.isEmpty) {
            values.append(("UIViewDoesNotTranslateAutoresizingMaskIntoConstraints", .bool(true)))
        }
        if preservesMargins, !factory.usesUIKit { values.append(("UIViewPreservesSpecificSuperviewMargins", .integer(15))) }
        let constraints = node.guides.flatMap(\.provisionalConstraints) + node.archivedConstraints.map { .object($0) }
        if !constraints.isEmpty {
            values.append(("UIViewAutolayoutConstraints", factory.array(constraints, mutable: true)))
        }
        if !node.archivedGuides.isEmpty {
            values.append(("UIViewLayoutGuides", factory.array(node.archivedGuides.map { .object($0.object) }, mutable: true)))
        }
        let isFirm = Self.firmViews.contains(node.className)
        for (key, normal, standard) in [
            ("Hugging", 250, (isFirm ? 750 : 250, isFirm || node.className == "UIProgressView" ? 750 : 250)),
            ("CompressionResistance", 750, (750, 750)),
        ] {
            let horizontal = try reader.integer("horizontal\(key)Priority") ?? Int64(normal)
            let vertical = try reader.integer("vertical\(key)Priority") ?? Int64(normal)
            if (Int(horizontal), Int(vertical)) != standard || (key == "Hugging" && storesHugging(node)) {
                values.append(("UIViewContent\(key)Priority", factory.string("{\(horizontal), \(vertical)}")))
            }
        }
        values += try margins(node, reader)
        if preservesMargins, factory.usesUIKit {
            values += [("UIViewPreservesSuperviewMargins", .bool(true)), ("UIViewPreservesSpecificSuperviewMargins", .integer(15))]
        }
        if try !reader.bool("insetsLayoutMarginsFromSafeArea", default: true) {
            values.append(("UIViewInsetsLayoutMarginsFromSafeArea", .integer(0)))
        }
        if factory.usesUIKit { values += restoration }
        let semantic = try reader.value("semanticContentAttribute", in: Self.semanticContentAttributes, default: 0)
        values.append(("UIViewSemanticContentAttribute", .integer(Int64(semantic))))
        values.append(("UIViewLargeContentStoredProperties", .nil))
        return try values + classValues(node, reader)
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func classValues(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        switch node.className {
        case "UIView", "_UIVisualEffectContentView", "UITableViewCellContentView":
            _ = reader.string("tableViewCell")
            return []
        case "UILabel", "UITableViewLabel": return try label(reader)
        case "UIImageView": return try imageView(reader)
        case "UIStackView": return try stackView(reader, node)
        case "UIButton": return try control(reader) + button(reader)
        case "UISwitch": return try control(reader) + `switch`(reader)
        case "UISlider": return try control(reader) + slider(reader)
        case "UIStepper": return try control(reader) + stepper(reader)
        case "UISegmentedControl": return try control(reader) + segmentedControl(node, reader)
        case "UIPageControl": return try control(reader) + pageControl(reader)
        case "UIDatePicker":
            let isInlineTime = node.element.attributes["style"] == "inline" && node.element.attributes["datePickerMode"] == "time"
            return try control(reader) + (isInlineTime ? [("UIContentHorizontalAlignment", .integer(5))] : []) + datePicker(reader)
        case "UIColorWell": return try control(reader) + colorWell(reader)
        case "UIRefreshControl":
            _ = try control(reader)
            return [("UIRefreshControlStyle", .integer(2))]
        case "UITextField": return try control(reader) + textField(reader)
        case "UITextView": return try scrollView(node, reader) + textView(reader)
        case "UIPickerView": return [("UIAllowSelectingCells", .bool(true))]
        case "UIProgressView": return try progressView(reader)
        case "UIActivityIndicatorView": return try activityIndicator(reader)
        case "UISearchBar": return try searchBar(reader)
        case "UIScrollView": return try scrollView(node, reader)
        case "UIVisualEffectView": return try visualEffect(node, reader)
        case "UITableView": return try scrollView(node, reader) + tableView(node, reader)
        case "UITableViewCell": return try tableCell(node, reader)
        case "UICollectionView": return try scrollView(node, reader) + collectionView(node, reader)
        case "UICollectionViewCell", "UICollectionReusableView": return try collectionCell(node, reader)
        case "UIToolbar": return try toolbar(node, reader)
        case "UINavigationBar": return try navigationBar(node, reader)
        case "UITabBar": return try tabBar(node, reader)
        case "GLKView":
            return try ([
                ("Color", ["RGBA8888": 0, "RGB565": 1]), ("Depth", ["16": 1, "24": 2]), ("Stencil", ["8": 1]),
                ("Multisample", ["4X": 1]),
            ] as [(String, [String: Int])]).map { kind, names in
                let suffix = kind == "Multisample" ? "" : "Format"
                let format = try reader.value("drawable\(kind)\(suffix)", in: names, default: 0)
                return ("GLKViewDrawable\(kind)\(suffix)CoderKey", .integer(Int64(format)))
            } + [("GLKViewEnableSetNeedsDisplayCoderKey", .bool(reader.bool("enableSetNeedsDisplay", default: true)))]
        case "UIWindow":
            _ = reader.string("visibleAtLaunch")
            return try reader.bool("resizesToFullScreen", default: true) ? [("UIResizesToFullScreen", .bool(true))] : []
        case "MKMapView": return try mapView(reader)
        case "WKWebView": return try webView(reader)
        case let name: throw StoryboardError.unsupported("\(name) views")
        }
    }

    // UISwitch and the like decide on their own size.
    // swiftlint:disable:next cyclomatic_complexity
    private func frame(_ node: InterfaceNode, _ frame: CGRect) throws -> CGRect {
        var frame = frame
        if node.parent?.controller != nil {
            // Containers lay out their bars.
            switch node.className {
            case "UINavigationBar": return CGRect(x: 0, y: frame.minY, width: 0, height: 54)
            case "UITabBar": return CGRect(x: 0, y: 0, width: 0, height: 72)
            case "UIToolbar": return CGRect(x: 0, y: frame.minY, width: frame.width, height: 44)
            default: break
            }
        }
        switch node.className {
        case "UISwitch": frame.size = CGSize(width: 63, height: 28)
        case "UIStepper": frame.size = CGSize(width: 94, height: 32)
        case "UIProgressView": frame.size.height = node.element.attributes["progressViewStyle"] == "bar" ? 3 : 4
        case "UIDatePicker":
            switch (node.element.attributes["style"], node.element.attributes["datePickerMode"]) {
            case ("wheels", let mode) where mode != "countDownTimer": frame.size = CGSize(width: 320, height: 216)
            case ("inline", "time"): frame.size = CGSize(width: 200, height: 52)
            case ("inline", "date"): frame.size = CGSize(width: 320, height: 325)
            case ("inline", "dateAndTime"): frame.size = CGSize(width: 320, height: 367)
            default: break
            }
        case "UISearchBar" where node.element.attributes["showsScopeBar"] == "YES"
            && node.element.child("scopeButtonTitles")?.children.isEmpty == false:
            frame.size.height = node.element.attributes["prompt"] == nil ? 64 : 98
        default: break
        }
        return frame
    }

    private func isOpaque(_ node: InterfaceNode, _ reader: ElementReader) throws -> Bool {
        let isOpaque = try reader.bool("opaque", default: true)
        switch node.className {
        case "UIImageView":
            // Taken from the image once it has a symbol configuration or shows its highlighted image.
            let element = node.element
            return isOpaque && element.child("preferredSymbolConfiguration") == nil
                && !(element.attributes["highlighted"] == "YES" && element.attributes["highlightedImage"] != nil)
        case "UINavigationBar": return node.element.attributes["translucent"] == "NO"
        case "UISearchBar":
            return node.element.attributes["translucent"] == "NO"
                || isOpaque && node.element.attributes["searchBarStyle"] == "minimal"
        default: return isOpaque
        }
    }

    /// Whether a view is hidden that decides on its own.
    private func hides(_ node: InterfaceNode) throws -> Bool? {
        let attributes = node.element.attributes
        switch node.className {
        case "UIActivityIndicatorView":
            if attributes["hidesWhenStopped"] != "YES" { return false }
            return attributes["animating"] != "YES" ? true : nil
        case "UIPageControl" where attributes["hidesForSinglePage"] == "YES":
            return attributes["numberOfPages"].flatMap(Int.init) ?? 0 < 2
        default: return nil
        }
    }

    private func storesHugging(_ node: InterfaceNode) -> Bool {
        if Self.storesHugging.contains(node.className) { return true }
        let attributes = node.element.attributes
        switch node.className {
        case "UIButton":
            return ["infoLight", "infoDark", "detailDisclosure", "contactAdd"].contains(attributes["buttonType"])
        case "UIDatePicker": return attributes["datePickerMode"] == "countDownTimer"
        default: return false
        }
    }

    private func backgroundColor(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        // Date pickers ignore theirs.
        if node.className == "UIDatePicker" { _ = reader.child("color", key: "backgroundColor") }
        let color = try color(reader, "backgroundColor", as: "UIBackgroundColor")
        if node.className == "UITableViewCell", node.element.attributes["selectionStyle"] == "none" {
            return (color.isEmpty ? [("UIBackgroundColor", factory.color(Self.cellColor))] : color)
                + [("UIDidEncodeCompatibilityBackgroundColor", .bool(true))]
        }
        guard node.className == "UITableView", node.element.attributes["style"] ?? "plain" == "plain",
              case let element? = node.element.child("color", key: "backgroundColor"),
              case var value = try ColorValue(element, resources: resources), value.systemName == "systemBackgroundColor"
        else { return color }
        // Plain tables turn it into a color of their own.
        value.systemName = "tableBackgroundColor"
        return [("UIBackgroundColor", factory.color(value))]
    }

    private func margins(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        if let margins = try reader.geometry("directionalEdgeInsets", key: "directionalLayoutMargins",
                                             ["top", "leading", "bottom", "trailing"]) {
            return [
                ("UIViewLayoutMargins", NibObjectFactory.geometry(margins)),
                ("UIViewLayoutMarginsAreDirectional", .bool(true)),
            ]
        }
        let sides = ["top", "left", "bottom", "right"]
        let margins = try reader.geometry("edgeInsets", key: "layoutMargins", sides)
        if let margins {
            return [("UIViewLayoutMargins", NibObjectFactory.geometry(margins))]
        }
        switch node.className {
        case "UIStackView", "MKMapView": return [("UIViewLayoutMargins", NibObjectFactory.geometry(0, 0, 0, 0))]
        case "UINavigationBar": return [
            ("UIViewLayoutMargins", NibObjectFactory.geometry(0, 0, 0, 0)),
            ("UIViewLayoutMarginsAreDirectional", .bool(true)),
        ]
        default: return []
        }
    }

    /// Everything in `UISubviews`, with the views UIKit adds.
    private func archivedSubviews(_ node: InterfaceNode, _ reader: ElementReader, size: CGSize) throws -> [Object] {
        let uninstalled = node.uninstalled("subviews")
        let subviews = node.subviews.filter { !uninstalled.contains($0.id) }.map(\.object) + node.guides.filter(\.isView).map(\.object)
        switch node.className {
        case "UISegmentedControl": return try segments(node, reader, size: size)
        case "UITableViewCell": return subviews + [separator(of: node, size: size)]
        default: return subviews
        }
    }

    private func controllerBarMask(_ node: InterfaceNode, _ reader: ElementReader) throws -> Int64? {
        guard node.parent?.controller != nil else { return nil }
        switch node.className {
        case "UINavigationBar": _ = try autoresizingMask(reader); return 2
        case "UITabBar", "UIToolbar": _ = try autoresizingMask(reader); return 10
        default: return nil
        }
    }

    private func autoresizingMask(_ reader: ElementReader) throws -> Int64 {
        // Views without an <autoresizingMask> keep their left and top margins fixed.
        guard let mask = reader.child("autoresizingMask", key: "autoresizingMask") else { return 36 }
        let attributes = ElementReader(mask)
        var value: Int64 = 0
        for (name, bit) in [("flexibleMinX", 1), ("widthSizable", 2), ("flexibleMaxX", 4), ("flexibleMinY", 8),
                            ("heightSizable", 16), ("flexibleMaxY", 32)] as [(String, Int64)]
        where try attributes.bool(name, default: false) { value |= bit }
        try attributes.finish()
        return value
    }

    // MARK: Shared pieces

    func color(_ reader: ElementReader, _ key: String, as archiveKey: String) throws -> Values {
        guard let color = reader.child("color", key: key) else { return [] }
        return [(archiveKey, factory.color(try ColorValue(color, resources: resources)))]
    }

    /// A view as UIKit creates it in code.
    func plainView(
        _ className: String, frame: CGRect, subviews: [Object] = [], opaque: Bool = true, tag: Int64 = 0, mask: Int64 = 0
    ) -> Object {
        var values: Values = [
            ("UIBounds", NibObjectFactory.geometry(0, 0, frame.width, frame.height)),
            ("UICenter", NibObjectFactory.geometry(frame.midX, frame.midY)),
        ]
        if !subviews.isEmpty { values.append(("UISubviews", factory.array(subviews.map { .object($0) }, mutable: true))) }
        values.append(("UIDeepDrawRect", .bool(true)))
        if opaque { values.append(("UIOpaque", .bool(true))) }
        if tag != 0 { values.append(("UITag", .integer(tag))) }
        values.append(("UIAutoresizeSubviews", .bool(true)))
        if mask != 0 { values.append(("UIAutoresizingMask", .integer(mask))) }
        values += [("UIViewSemanticContentAttribute", .integer(0)), ("UIViewLargeContentStoredProperties", .nil)]
        return Object(className, values)
    }

    /// An image of the app or a system symbol, by the names of its attributes.
    func image(_ reader: ElementReader, _ name: String, catalog: String = "catalog") throws -> Value? {
        let catalog = reader.string(catalog)
        guard let image = reader.string(name) else { return nil }
        guard catalog == nil || catalog == "system" else { throw StoryboardError.unsupported("image catalog \(catalog ?? "")") }
        return factory.image(ImageValue(name: image, isSystem: catalog == "system"))
    }

    private func variations(_ reader: ElementReader) throws {
        for variation in reader.all("variation") {
            // The others are in the list of trait storages.
            guard variation.attributes["key"] != "default" || variation.children.allSatisfy({ $0.name == "mask" })
                    && Set(variation.attributes.keys).isSubset(of: ["key", "installed"])
            else { throw StoryboardError.unsupported("default variations of attributes") }
        }
    }

    /// An attribute's text, which can also be a `<string>` element, as something to translate.
    func text(_ reader: ElementReader, _ name: String) -> Value? {
        guard let text = reader.text(name) else { return nil }
        if reader.isInPieces(name), !factory.isLocalizable { return factory.mutableString(text) }
        return factory.text(text, key: "\(reader.element.attributes["id"] ?? "").\(name)")
    }

    // MARK: Lists by object

    func accessibility(_ element: Element, of node: InterfaceNode) throws -> Value {
        let reader = ElementReader(element)
        var values: Values = [("UIAccessibileObject", .object(node.object))]
        for (key, name) in [("Hint", "hint"), ("Identifier", "identifier"), ("Label", "label")] {
            if let text = reader.string(name) {
                values.append(("UIAccessibility\(key)", name == "identifier"
                    ? factory.string(text) : factory.text(text, key: "\(node.id).accessibility\(key)")))
            }
        }
        // ibtool leaves the value out.
        _ = reader.string("value")
        if let traits = reader.child("accessibilityTraits", key: "traits") {
            let bits: [String: Int64] = [
                "button": 1, "link": 2, "image": 4, "selected": 8, "playsSound": 16, "keyboardKey": 32, "staticText": 64,
                "summaryElement": 128, "notEnabled": 256, "updatesFrequently": 512, "searchField": 1024,
                "startsMediaSession": 2048, "adjustable": 4096, "allowsDirectInteraction": 8192, "causesPageTurn": 16384,
                "header": 65536, "tabBar": 0, "none": 0,
            ]
            var value: Int64 = 0
            for (name, setting) in traits.attributes where name != "key" {
                guard let bit = bits[name] else { throw StoryboardError.unsupported("the accessibility trait \(name)") }
                if setting == "YES" { value |= bit }
            }
            values.append(("UIAccessibilityTraits", factory.number(integer: value)))
        }
        if let isElement = reader.child("bool", key: "isElement") {
            values.append(("UIIsAccessibilityElement", factory.number(integer: isElement.attributes["value"] == "YES" ? 1 : 0)))
        }
        try reader.finish()
        return .object(Object("UIRuntimeAccessibilityConfiguration", values))
    }

    /// `UINibKeyValuePair`s: what the app sets with key-value coding once it loaded the nib.
    func keyValuePairs(of node: InterfaceNode) throws -> [Value] {
        func pair(_ value: Value, _ keyPath: String) -> Value {
            .object(Object("UINibKeyValuePair", [
                ("UIObject", .object(node.object)), ("UIValue", value), ("UIKeyPath", factory.string(keyPath)),
            ]))
        }
        var pairs: [Value] = []
        if node.className == "UISwitch" {
            // The size in the document, as switches ignore it when they are decoded.
            let frame = node.documentFrame
            pairs.append(pair(rect([frame.minX, frame.minY, frame.width, frame.height]), "frame"))
        }
        if node.className == "UICollectionViewFlowLayout", node.element.attributes["automaticEstimatedItemSize"] == "YES" {
            // `UICollectionViewFlowLayout.automaticSize`
            pairs.append(pair(size([.greatestFiniteMagnitude, .greatestFiniteMagnitude]), "estimatedItemSize"))
        } else if node.className == "UICollectionViewFlowLayout",
                  let estimate = try ElementReader(node.element).geometry("size", key: "estimatedItemSize", ["width", "height"]),
                  estimate != [0, 0] {
            pairs.append(pair(size(estimate), "estimatedItemSize"))
        }
        for element in node.element.child("userDefinedRuntimeAttributes")?.children ?? [] {
            guard let keyPath = element.attributes["keyPath"] else { continue }
            pairs.append(pair(try runtimeValue(element), keyPath))
        }
        return pairs
    }

    private func rect(_ sides: [Double]) -> Value {
        let text = sides.map(Self.short)
        return .object(Object("NSValue", [
            ("NS.special", .integer(3)), ("NS.rectval", factory.string("{{\(text[0]), \(text[1])}, {\(text[2]), \(text[3])}}")),
        ]))
    }

    private func size(_ sides: [Double]) -> Value {
        .object(Object("NSValue", [
            ("NS.special", .integer(2)),
            ("NS.sizeval", factory.string("{\(Self.short(sides[0])), \(Self.short(sides[1]))}")),
        ]))
    }

    /// `%.17g`, as `NSStringFromCGRect` writes numbers.
    static func short(_ value: Double) -> String { String(format: "%.17g", value) }

    // swiftlint:disable:next cyclomatic_complexity
    private func runtimeValue(_ element: Element) throws -> Value {
        func fields(_ name: String, _ keys: [String]) throws -> [Double] {
            guard let values = try ElementReader(element).geometry(name, key: "value", keys) else {
                throw StoryboardError.invalid("a runtime attribute without a value")
            }
            return values
        }
        let text = element.attributes["value"] ?? ""
        switch element.attributes["type"] {
        case "boolean": return factory.number(integer: text == "YES" ? 1 : 0)
        case "nil": return .nil
        case "string":
            return factory.string(element.child("string", key: "value")?.text ?? text)
        case "image": return factory.image(ImageValue(name: text, isSystem: false))
        case "number":
            if let integer = element.child("integer", key: "value")?.attributes["value"].flatMap(Int64.init) {
                return factory.number(integer: integer)
            }
            if let real = element.child("real", key: "value")?.attributes["value"].flatMap(Double.init) {
                return factory.number(real)
            }
        case "color":
            if let color = element.child("color", key: "value") {
                return factory.color(try ColorValue(color, resources: resources))
            }
        case "size":
            return size(try fields("size", ["width", "height"]))
        case "point":
            let point = try fields("point", ["x", "y"]).map(Self.short)
            return .object(Object("NSValue", [
                ("NS.special", .integer(1)), ("NS.pointval", factory.string("{\(point[0]), \(point[1])}")),
            ]))
        case "rect": return rect(try fields("rect", ["x", "y", "width", "height"]))
        default: break
        }
        throw StoryboardError.unsupported("runtime attributes of type \(element.attributes["type"] ?? "none")")
    }
}
