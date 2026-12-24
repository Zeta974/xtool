import Foundation

/// View controllers, segues and gesture recognizers.
extension InterfaceValues {
    // MARK: UIViewController

    private static let transitions = ["coverVertical": 0, "flipHorizontal": 1, "crossDissolve": 2, "partialCurl": 3]
    private static let presentations = [
        "automatic": -2, "none": -1, "fullScreen": 0, "pageSheet": 1, "formSheet": 2, "currentContext": 3, "custom": 4,
        "overFullScreen": 5, "overCurrentContext": 6, "popover": 7,
    ]

    // One branch per archived key, in UIViewController's order.
    // swiftlint:disable:next cyclomatic_complexity
    func controller(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        let context = node.controller
        if node.className == "UIStoryboardViewControllerPlaceholder" {
            for name in ["storyboardName", "referencedIdentifier", "bundleIdentifier"] { _ = reader.string(name) }
            return [("UIStoryboardIdentifier", factory.string(context?.name ?? ""))]
        }
        var values: Values = []
        func object(_ key: String, _ child: Object?) {
            if let child { values.append((key, .object(child))) }
        }
        func flag(_ key: String, _ name: String) throws {
            if try reader.bool(name, default: false) { values.append((key, .bool(true))) }
        }
        reader.all("layoutGuides")
        object("UIView", node.named["view"]?.object)
        if let title = text(reader, "title") { values.append(("UITitle", title)) }
        object("UITabBarItem", tabBarItem(of: node))
        object("UINavigationItem", node.named["navigationItem"]?.object ?? node.navigationBar.map {
            navigationItem(of: node, bar: $0.object)
        })
        if let viewNib = context?.viewNib, let viewNibName = context?.viewNibName {
            values.append(("UIExternalObjectsTableForViewLoading", try nib.externalObjects(
                of: viewNib, factory: factory, mutable: false
            )))
            values.append(("UINibName", factory.string(viewNibName)))
        }
        if let identifier = reader.string("storyboardIdentifier") {
            values.append(("UIStoryboardIdentifier", factory.string(identifier)))
        }
        _ = reader.string("useStoryboardIdentifierAsRestorationIdentifier")
        if let identifier = reader.string("restorationIdentifier") {
            values.append(("UIRestorationIdentifier", factory.string(identifier)))
        }
        if try !reader.bool("autoresizesArchivedViewToFullSize", default: true) {
            values.append(("UIAutoresizesArchivedViewToFullSize", .bool(false)))
        }
        try flag("UIWantsFullScreenLayout", "wantsFullScreenLayout")
        let toolbarItems = node.links.filter { $0.className == "UIBarButtonItem" }
        if !toolbarItems.isEmpty { values.append(("UIToolbarItems", factory.array(toolbarItems.map { .object($0.object) }))) }
        object("UIParentViewController", context?.parent?.object)
        if let templates = context?.templates, !templates.isEmpty {
            values.append(("UIStoryboardSegueTemplates", factory.array(templates.map { .object($0.object) })))
        }
        let children = (context?.children ?? []).map { Value.object($0.object) }
        if !children.isEmpty { values.append(("UIChildViewControllers", factory.array(children, mutable: true))) }
        if let kept = context?.keptAlive, !kept.isEmpty {
            values.append(("UITopLevelObjectsToKeepAliveFromStoryboard", factory.array(kept.map { .object($0.object) })))
        }
        try flag("UIDefinesPresentationContext", "definesPresentationContext")
        try flag("UIProvidesPresentationContextTransitionStyle", "providesPresentationContextTransitionStyle")
        let transition = try reader.value("modalTransitionStyle", in: Self.transitions, default: 0)
        if transition != 0 { values.append(("UIModalTransitionStyle", .integer(Int64(transition)))) }
        let presentation = try reader.value("modalPresentationStyle", in: Self.presentations, default: -2)
        if presentation >= 0 { values.append(("UIModalPresentationStyle", .integer(Int64(presentation)))) }
        try flag("UIHidesBottomBarWhenPushed", "hidesBottomBarWhenPushed")
        if let size = try reader.geometry("value", key: "contentSizeForViewInPopover", ["width", "height"]) {
            values.append(("UIPreferredContentSize", NibObjectFactory.geometry(size)))
        }
        if let edges = reader.child("extendedEdge", key: "edgesForExtendedLayout") {
            values.append(("UIKeyEdgesForExtendedLayout", .integer(try rectEdges(edges))))
        }
        if try reader.bool("extendedLayoutIncludesOpaqueBars", default: false) {
            values.append(("UIKeyExtendedLayoutIncludesOpaqueBars", .integer(1)))
        }
        if try !reader.bool("automaticallyAdjustsScrollViewInsets", default: true) {
            values.append(("UIKeyAutomaticallyAdjustsScrollViewInsets", .integer(0)))
        }
        // Only for Interface Builder's canvas, or left out by ibtool.
        _ = reader.string("modalInPresentation")
        reader.skip(keys: [
            "freeformSize", "simulatedStatusBarMetrics", "simulatedNavigationBarMetrics", "simulatedTabBarMetrics",
            "simulatedToolbarMetrics", "simulatedTopBarMetrics", "simulatedBottomBarMetrics",
            "simulatedOrientationMetrics", "simulatedScreenMetrics", "simulatedDestinationMetrics",
            "simulatedInterfaceOrientationMetrics",
        ])
        return try values + containerValues(node, reader, children: children)
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func containerValues(_ node: InterfaceNode, _ reader: ElementReader, children: [Value]) throws -> Values {
        var values: Values = []
        func flag(_ key: String, _ name: String) throws {
            if try reader.bool(name, default: false) { values.append((key, .bool(true))) }
        }
        switch node.className {
        case "UINavigationController":
            if !children.isEmpty { values.append(("UIViewControllers", factory.array(children, mutable: true))) }
            if let bar = node.named["navigationBar"] { values.append(("UINavigationBar", .object(bar.object))) }
            try flag("UINavigationBarHidden", "navigationBarHidden")
            if let toolbar = node.named["toolbar"] { values.append(("UIToolbar", .object(toolbar.object))) }
            if try !reader.bool("toolbarHidden", default: true) { values.append(("UIToolbarShown", .bool(true))) }
            try flag("UINavigationControllerHidesBarsOnTap", "hidesBarsOnTap")
            try flag("UINavigationControllerCondensesBarsOnSwipe", "hidesBarsOnSwipe")
            try flag("UINavigationControllerCondensesBarsWhenKeyboardAppears", "hidesBarsWhenKeyboardAppears")
            try flag("UINavigationControllerHidesBarsWhenVerticallyCompact", "hidesBarsWhenVerticallyCompact")
        case "UITabBarController":
            if let bar = node.named["tabBar"] { values.append(("UITabBar", .object(bar.object))) }
            if !children.isEmpty {
                values.append(("UICustomizableViewControllers", factory.array(children, mutable: true)))
                values.append(("UIViewControllers", factory.array(children, mutable: true)))
            }
        case "UISplitViewController":
            if try reader.value("style", in: ["unspecified": 0, "doubleColumn": 1, "tripleColumn": 2], default: 0) == 2 {
                values.append(("UISplitViewControllerStyle", .integer(2)))
            }
            if let compact = node.controller?.compact {
                values.append(("UISplitViewControllerCompactColumnVC", .object(compact.object)))
            }
            for name in ["maximumPrimaryColumnWidth", "minimumPrimaryColumnWidth", "preferredPrimaryColumnWidthFraction"] {
                if let width = try reader.number(name) {
                    values.append(("UISplitViewController" + name.prefix(1).uppercased() + name.dropFirst(), .double(width)))
                }
            }
            if try !reader.bool("presentsWithGesture", default: true) {
                values.append(("UISplitViewControllerPresentsWithGesture", .bool(false)))
            }
            // ibtool leaves these out.
            for name in ["preferredDisplayMode", "showsSecondaryOnlyButton", "displayModeButtonVisibility",
                         "preferredPrimaryColumnWidth"] { _ = reader.string(name) }
            values.append(("UISplitViewControllerPrimaryEdge", .integer(Int64(try reader.value(
                "primaryEdge", in: ["leading": 0, "trailing": 1], default: 0
            )))))
            let background = try reader.value("primaryBackgroundStyle", in: ["none": 0, "sidebar": 1], default: 0)
            if background != 0 { values.append(("UISplitViewControllerPrimaryBackgroundStyle", .integer(Int64(background)))) }
            let behavior = try reader.value("behavior", in: ["automatic": 0, "tile": 1, "overlay": 2, "displace": 3], default: 0)
            if behavior != 0 { values.append(("UISplitViewControllerPreferredSplitBehavior", .integer(Int64(behavior)))) }
        case "UITableViewController", "UICollectionViewController":
            if try !reader.bool("clearsSelectionOnViewWillAppear", default: true) {
                values.append(("UIClearsSelectionOnViewWillAppear", .bool(false)))
            }
        case "AVPlayerViewController":
            values.append(("AVShowsPlaybackControls", .bool(try reader.bool("showsPlaybackControls", default: true))))
            // ibtool leaves this out.
            _ = reader.string("allowsPictureInPicturePlayback")
            if let gravity = reader.string("videoGravity") { values.append(("AVVideoLayerGravity", factory.string(gravity))) }
        case "GLKViewController":
            values += try [
                ("GLKViewControllerPreferredFramesPerSecondCoderKey", .integer(reader.integer("preferredFramesPerSecond") ?? 30)),
                ("GLKViewControllerPauseOnWillResignActiveCoderKey", .bool(reader.bool("pauseOnWillResignActive", default: true))),
                ("GLKViewControllerResumeOnDidBecomeActiveCoderKey", .bool(reader.bool("resumeOnDidBecomeActive", default: true))),
            ]
        case "UIPageViewController":
            values = [
                ("UITransitionStyle", .integer(Int64(try reader.value(
                    "transitionStyle", in: ["pageCurl": 0, "scroll": 1], default: 0
                )))),
                ("UINavigationOrientation", .integer(Int64(try reader.value(
                    "navigationOrientation", in: ["horizontal": 0, "vertical": 1], default: 0
                )))),
                ("UISpineLocation", .integer(Int64(try reader.value(
                    "spineLocation", in: ["none": 0, "min": 1, "mid": 2, "max": 3], default: 0
                )))),
                ("UIPageSpacing", .integer(try reader.integer("pageSpacing") ?? 0)),
            ]
        default: break
        }
        return values
    }

    // MARK: Segues

    // swiftlint:disable:next cyclomatic_complexity
    func segueTemplate(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var values: Values = []
        let kind = reader.string("kind") ?? ""
        _ = (reader.string("destination"), reader.string("trigger"))
        let transition = node.element.attributes["modalTransitionStyle"] != nil
            ? try reader.value("modalTransitionStyle", in: Self.transitions, default: 0) : nil
        let presentation = node.element.attributes["modalPresentationStyle"] != nil
            ? try reader.value("modalPresentationStyle", in: Self.presentations, default: 0) : nil
        if kind == "custom" {
            guard let name = try nib.document.customClassName(of: node.element) else {
                throw StoryboardError.unsupported("custom segues without a class")
            }
            values.append(("UISegueClassName", factory.string(name)))
        }
        if let identifier = reader.string("identifier"), !identifier.isEmpty {
            values.append(("UIIdentifier", factory.string(identifier)))
        }
        if kind == "unwind" {
            return values + [
                ("UIDestinationViewControllerIdentifier", .nil), ("UIAction", factory.string(reader.string("unwindAction") ?? "")),
            ]
        }
        values.append(("UIDestinationViewControllerIdentifier", factory.string(node.destinationName ?? "")))
        if let selector = reader.string("destinationCreationSelector") {
            values.append(("UICustomPrepareForChildViewControllersSegueName", factory.string(selector)))
        }
        let animates = try reader.bool("animates", default: true)
        switch kind {
        case "show": values.append(("UIActionName", factory.string("showViewController:sender:")))
        case "showDetail": values.append(("UIActionName", factory.string("showDetailViewController:sender:")))
        case "presentation", "modal":
            if let presentation { values.append(("UIModalPresentationStyle", .integer(Int64(presentation)))) }
            if let transition { values.append(("UIModalTransitionStyle", .integer(Int64(transition)))) }
        case "push":
            values += [("UIDestinationContainmentContext", .integer(0)), ("UISplitViewControllerIndex", .integer(0))]
        case "embed":
            values += [("UIPerformOnViewLoad", .bool(true)), ("UIContainerView", .nil)]
        case "popoverPresentation":
            let directions = reader.child("popoverArrowDirection", key: "popoverArrowDirection")
            var value: Int64 = 0
            for (name, bit) in [("up", 1), ("down", 2), ("left", 4), ("right", 8)] as [(String, Int64)]
            where directions?.attributes[name] == "YES" { value |= bit }
            // ibtool leaves the views that touches go through to out.
            _ = (reader.string("popoverAnchorView"), reader.string("popoverAnchorBarButtonItem"), reader.child("passthroughViews"))
            values += [
                ("UIPermittedArrowDirections", .integer(value)), ("UIPassthroughViews", .nil), ("UIAnchorBarButtonItem", .nil),
                ("UIAnchorView", .nil),
            ]
        default: break
        }
        if !animates { values.append(("UIAnimates", .bool(false))) }
        return values
    }

    /// `UIRectEdge`.
    private func rectEdges(_ element: Element) throws -> Int64 {
        let reader = ElementReader(element)
        var value: Int64 = 0
        for (name, bit) in [("top", 1), ("left", 2), ("bottom", 4), ("right", 8)] as [(String, Int64)]
        where try reader.bool(name, default: false) { value |= bit }
        try reader.finish()
        return value
    }

    // MARK: Gesture recognizers

    func gestureRecognizer(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var values: Values = []
        func flag(_ name: String, default standard: Bool) throws {
            let value = try reader.bool(name, default: standard)
            if value != standard { values.append(("UIGestureRecognizer.\(name)", .bool(value))) }
        }
        try flag("cancelsTouchesInView", default: true)
        try flag("delaysTouchesBegan", default: false)
        try flag("delaysTouchesEnded", default: true)
        try flag("enabled", default: true)
        let isEdge = node.className == "UIScreenEdgePanGestureRecognizer"
        values += [
            ("UIGestureRecognizer.allowedTouchTypes", .integer(isEdge ? 11 : 15)),
            ("UIGestureRecognizer.requiresExclusiveTouchType", .bool(true)),
        ]
        let touches = try node.className.hasSuffix("PanGestureRecognizer")
            ? 1 : reader.integer("numberOfTouchesRequired") ?? 1
        func touchValues(_ className: String) -> Values {
            touches == 1 ? [] : [("\(className).numberOfTouchesRequired", .integer(touches))]
        }
        func taps(_ standard: Int64) throws -> Value {
            let taps = try reader.integer("numberOfTapsRequired") ?? standard
            return .object(Object("UITapRecognizer", (taps == 1 ? [] : [("UITapRecognizer.numberOfTapsRequired", .integer(taps))])
                + touchValues("UITapRecognizer")))
        }
        switch node.className {
        case "UITapGestureRecognizer":
            values.append(("UITapGestureRecognizer._imp", try taps(1)))
        case "UILongPressGestureRecognizer":
            values.append(("UILongPressGestureRecognizer._imp", try taps(0)))
            values += touchValues("UILongPressGestureRecognizer")
            for (name, standard) in [("minimumPressDuration", 0.5), ("allowableMovement", 10)] {
                if let value = try reader.number(name), value != standard {
                    values.append(("UILongPressGestureRecognizer.\(name)", .float(Float(value))))
                }
            }
        case "UIPanGestureRecognizer", "UIScreenEdgePanGestureRecognizer":
            if let touches = try reader.integer("minimumNumberOfTouches"), touches != 1 {
                values.append(("UIPanGestureRecognizer.minimumNumberOfTouches", .integer(touches)))
            }
            if let touches = try reader.integer("maximumNumberOfTouches") {
                values.append(("UIPanGestureRecognizer.maximumNumberOfTouches", .integer(touches)))
            }
            // ibtool leaves the document's value out.
            _ = reader.string("allowedScrollTypesMask")
            values.append(("UIPanGestureRecognizer.allowedScrollTypesMask", .integer(0)))
            if isEdge {
                let edges = try reader.child("rectEdge", key: "edges").map(rectEdges) ?? 0
                values.append(("UIScreenEdgePanGestureRecognizer.edges", .integer(edges)))
            }
        case "UISwipeGestureRecognizer":
            values += touchValues("UISwipeGestureRecognizer")
            let direction = try reader.value("direction", in: ["right": 1, "left": 2, "up": 4, "down": 8], default: 1)
            if direction != 1 { values.append(("UISwipeGestureRecognizer.direction", .integer(Int64(direction)))) }
        default: break
        }
        return values
    }
}
