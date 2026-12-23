import Foundation

/// Bars and their items, maps and web views.
extension InterfaceValues {
    // MARK: Bars

    /// Bars tell the app where they are: 1 at the bottom, 2 at the top.
    private func barPosition(_ position: Int64, _ reader: ElementReader) throws -> Values {
        [("UIBarPosition", .integer(position)), try translucence(reader)]
    }

    private func translucence(_ reader: ElementReader) throws -> (key: String, value: Value) {
        ("UIBarTranslucence", .integer(try reader.bool("translucent", default: true) ? 1 : 2))
    }

    func toolbar(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var values = try barStyle(reader) + color(reader, "barTintColor", as: "UIBarTintColor")
        if !node.links.isEmpty || node.controllerOfBar != nil {
            values.append(("UIItems", factory.array(node.links.map { .object($0.object) })))
        }
        return try values + barPosition(1, reader)
    }

    func navigationBar(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var values = try barStyle(reader)
        if try reader.bool("largeTitles", default: false) { values.append(("UIBarPrefersLargeTitles", .bool(true))) }
        let controller = node.controllerOfBar
        if controller != nil { values.append(("UIIsLocked", .bool(true))) }
        try values += color(reader, "barTintColor", as: "UIBarTintColor")
        var items = node.links.filter { $0.className == "UINavigationItem" }.map(\.object)
        if let root = controller?.controller?.children.first { items = [navigationItem(of: root, bar: node.object)] }
        if !items.isEmpty { values.append(("UIItems", factory.array(items.map { .object($0) }, mutable: true))) }
        if let controller { values.append(("UIDelegate", .object(controller.object))) }
        try values += barPosition(2, reader)
        for (key, name) in [("Standard", "standard"), ("ScrollEdge", "scrollEdge")] {
            guard let appearance = node.named["\(name)Appearance"] else { continue }
            // The bar has a copy of the one in the list of objects.
            values.append(("UINavigationBar\(key)Appearance", .object(Object(
                appearance.className, try self.values(of: appearance)
            ))))
        }
        return values
    }

    /// The navigation item of a navigation controller's first screen, which its bar shows.
    func navigationItem(of controller: InterfaceNode, bar: Object) -> Object {
        if let item = controller.named["navigationItem"] { return item.object }
        if let item = controller.controller?.impliedNavigationItem { return item }
        let item = Object("UINavigationItem", [("UILargeTitleDisplayMode", .integer(0)), ("UINavigationBar", .reference(bar))])
        controller.controller?.impliedNavigationItem = item
        return item
    }

    func tabBar(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var values: Values = []
        var items = node.links.map(\.object)
        if let controller = node.controllerOfBar {
            values.append(("UIDelegate", .object(controller.object)))
            items = (controller.controller?.children ?? []).compactMap { $0.named["tabBarItem"]?.object }
        }
        if !items.isEmpty { values.append(("UIItems", factory.array(items.map { .object($0) }))) }
        try values += color(reader, "barTintColor", as: "UIBarTintColor")
        values.append(try translucence(reader))
        return try values + barStyle(reader)
    }

    /// `UINavigationBarAppearance`.
    func appearance(_ reader: ElementReader) throws -> Values {
        // Only used with a background image.
        _ = reader.string("backgroundImageContentMode")
        func buttons(_ values: Values) -> Value { .object(Object("UIBarButtonItemAppearance", values)) }
        let color = try color(reader, "backgroundColor", as: "Background.Color")
        return [("Idiom", .integer(1)), ("OverrideUIStyle", .integer(0))]
            + (color.isEmpty ? [("Background.Style", .integer(3))] : color + [("Background.Visibility", .integer(1))])
            + [
                ("PlainButtons", buttons([("DefaultStyle", .integer(0))])),
                ("DoneButtons", buttons([("DefaultStyle", .integer(2))])),
                ("BackButtons", buttons([
                    ("IsBackButton", .bool(true)), ("BackIndicator", .nil), ("BackIndicatorTransitionMask", .nil),
                    ("CustomizedStyle", .integer(0)),
                ])),
            ]
    }

    // MARK: Items

    private static let systemItems = [
        "done": 0, "cancel": 1, "edit": 2, "save": 3, "add": 4, "flexibleSpace": 5, "fixedSpace": 6, "compose": 7, "reply": 8,
        "action": 9, "organize": 10, "bookmarks": 11, "search": 12, "refresh": 13, "stop": 14, "camera": 15, "trash": 16,
        "play": 17, "pause": 18, "rewind": 19, "fastForward": 20, "undo": 21, "redo": 22, "pageCurl": 23, "close": 24,
        "writingTools": 25,
    ]

    func barButtonItem(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var values: Values = []
        if let view = node.named["customView"] { values.append(("UICustomView", .object(view.object))) }
        if try reader.bool("enabled", default: true) { values.append(("UIEnabled", .bool(true))) }
        let system = try reader.value("systemItem", in: Self.systemItems, default: -1)
        if system >= 0 { values += [("UIIsSystemItem", .bool(true)), ("UISystemItem", .integer(Int64(system)))] }
        let style = try reader.value("style", in: ["plain": 1, "bordered": 1, "done": 2], default: 1)
        if node.named["customView"] == nil { values.append(("UIStyle", .integer(Int64(style)))) }
        if system == 5 || system == 6 { values.append(("UIHidesSharedBG", .bool(true))) }
        // ibtool leaves this out.
        _ = reader.string("selected")
        if let tag = try reader.integer("tag"), tag != 0 { values.append(("UITag", .integer(tag))) }
        if let image = try image(reader, "image") { values.append(("UIImage", image)) }
        if let title = reader.string("title") { values.append(("UITitle", factory.string(title))) }
        if let width = try reader.number("width"), width != 0 { values.append(("UIWidth", .float(Float(width)))) }
        return try values + color(reader, "tintColor", as: "UITintColor")
    }

    func navigationItem(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var values: Values = []
        let title = reader.string("title")
        if let title { values.append(("UITitle", factory.string(title))) }
        if let view = node.named["titleView"] { values.append(("UITitleView", .object(view.object))) }
        if let title {
            values.append(("UIAttributedTitle", .object(Object("NSAttributedString", [
                ("NSString", factory.string(title)), ("NSAttributes", textAttributes([])),
            ]))))
        }
        if try reader.bool("leftItemsSupplementBackButton", default: false) {
            values.append(("UILeftItemsSupplementBackButton", .bool(true)))
        }
        if let prompt = reader.string("prompt") { values.append(("UIPrompt", factory.string(prompt))) }
        func items(_ side: String) -> [Object] {
            if let item = node.named["\(side)BarButtonItem"] { return [item.object] }
            let ids = Set((node.element.child("\(side)BarButtonItems")?.children ?? []).compactMap { $0.attributes["id"] })
            return node.links.filter { ids.contains($0.id) }.map(\.object)
        }
        let (left, right) = (items("left"), items("right"))
        if let item = left.first { values.append(("UILeftBarButtonItem", .object(item))) }
        if let item = right.first { values.append(("UIRightBarButtonItem", .object(item))) }
        if !left.isEmpty { values.append(("UILeftBarButtonItems", factory.array(left.map { .object($0) }))) }
        values.append(("UICenterItemGroups", factory.array([])))
        if !right.isEmpty { values.append(("UIRightBarButtonItems", factory.array(right.map { .object($0) }))) }
        values.append(("UILargeTitleDisplayMode", .integer(Int64(try reader.value(
            "largeTitleDisplayMode", in: ["automatic": 0, "always": 1, "never": 2], default: 0
        )))))
        if let bar = node.barOfItem { values.append(("UINavigationBar", .reference(bar.object))) }
        return values
    }

    private static let systemTabs = [
        "more": 0, "favorites": 1, "featured": 2, "topRated": 3, "recents": 4, "contacts": 5, "history": 6, "bookmarks": 7,
        "search": 8, "downloads": 9, "mostRecent": 10, "mostViewed": 11,
    ]

    func tabBarItem(_ reader: ElementReader) throws -> Values {
        var values: Values = []
        let system = try reader.value("systemItem", in: Self.systemTabs, default: -1)
        if system >= 0 { values.append(("UISystemItem", .integer(Int64(system)))) }
        values.append(("UIEnabled", .bool(try reader.bool("enabled", default: true))))
        if let tag = try reader.integer("tag"), tag != 0 { values.append(("UITag", .integer(tag))) }
        if let title = reader.string("title") { values.append(("UITitle", factory.string(title))) }
        if let badge = reader.string("badgeValue") { values.append(("UIBadgeValue", factory.string(badge))) }
        if let image = try image(reader, "image") { values.append(("UIImage", image)) }
        if let image = try image(reader, "selectedImage", catalog: "selectedImageCatalog") {
            // Its own object even if both images are the same.
            guard case .object(let object) = image else { return values }
            values.append(("UISelectedTemplateImage", .object(Object(object.className, object.values))))
        }
        return values
    }

    // MARK: Maps and web views

    func mapView(_ reader: ElementReader) throws -> Values {
        guard reader.string("mapType") ?? "standard" == "standard" else {
            throw StoryboardError.unsupported("maps other than standard ones")
        }
        return try [
            ("MKDelegate", .nil),
            ("MKMapType", .integer(0)),
            ("MKZoomEnabled", .bool(reader.bool("zoomEnabled", default: true))),
            ("MKScrollEnabled", .bool(reader.bool("scrollEnabled", default: true))),
            ("MKShowsUserLocation", .bool(reader.bool("showsUserLocation", default: false))),
            ("MKPitchButtonVisibility", .integer(1)),
            ("MKPitchEnabled", .bool(reader.bool("pitchEnabled", default: true))),
            ("MKRotateEnabled", .bool(reader.bool("rotateEnabled", default: true))),
            ("MKShowsBuildings", .bool(reader.bool("showsBuildings", default: true))),
            ("MKShowsTraffic", .bool(reader.bool("showsTraffic", default: false))),
            ("MKShowsCompass", .bool(reader.bool("showsCompass", default: true))),
            ("MKShowsScaleKey", .bool(reader.bool("showsScale", default: false))),
            ("MKShowsUserTrackingButton", .bool(false)),
            ("MKShowsPointsOfInterest", .bool(reader.bool("showsPointsOfInterest", default: true))),
            ("MKPointOfInterestFilter", .nil),
            ("MKPreferredConfiguration", .object(Object("MKStandardMapConfiguration", [
                ("MKMapConfigurationElevationStyle", .integer(0)), ("MKMapConfigurationShowsTraffic", .bool(false)),
                ("MKMapConfigurationShowsHiking", .bool(false)),
                ("MKMapConfigurationShowsTopographicFeatures", .bool(false)),
                ("MKMapConfigurationPointOfInterestFilter", .nil), ("MKStandardMapConfigurationEmphasisStyle", .integer(0)),
            ]))),
        ]
    }

    func webView(_ reader: ElementReader) throws -> Values {
        let element = reader.child("wkWebViewConfiguration", key: "configuration")
            ?? Element(name: "wkWebViewConfiguration", attributes: [:], children: [])
        let configuration = ElementReader(element)
        let media = configuration.child("audiovisualMediaTypes", key: "mediaTypesRequiringUserActionForPlayback")
        guard media?.attributes["none"] ?? "YES" == "YES" else {
            throw StoryboardError.unsupported("web views that wait for a tap to play media")
        }
        let preferences = ElementReader(configuration.child("wkPreferences", key: "preferences")
            ?? Element(name: "wkPreferences", attributes: [:], children: []))
        let values: Values = try [
            ("processPool", .object(Object("WKProcessPool"))),
            ("preferences", .object(Object("WKPreferences", [
                ("minimumFontSize", .double(preferences.number("minimumFontSize") ?? 0)),
                ("javaScriptCanOpenWindowsAutomatically", .bool(
                    preferences.bool("javaScriptCanOpenWindowsAutomatically", default: false)
                )),
                ("javaScriptEnabled", .bool(preferences.bool("javaScriptEnabled", default: true))),
                ("shouldPrintBackgrounds", .bool(false)), ("tabFocusesLinks", .bool(false)),
                ("textInteractionEnabled", .bool(true)),
            ]))),
            ("userContentController", .object(Object("WKUserContentController"))),
            ("websiteDataStore", .object(Object("WKWebsiteDataStore", [("isDefaultDataStore", .bool(true))]))),
            ("suppressesIncrementalRendering", .bool(configuration.bool("suppressesIncrementalRendering", default: false))),
            ("applicationNameForUserAgent", factory.string(configuration.string("applicationNameForUserAgent") ?? "")),
            ("allowsAirPlayForMediaPlayback", .bool(configuration.bool("allowsAirPlayForMediaPlayback", default: true))),
            ("drawsBackground", .bool(true)), ("dataDetectorTypes", .integer(127)),
            ("allowsInlineMediaPlayback", .bool(configuration.bool("allowsInlineMediaPlayback", default: false))),
            ("allowsInlineMediaPlaybackAfterFullscreen", .bool(false)),
            ("mediaTypesRequiringUserActionForPlayback", .bool(false)), ("selectionGranularity", .integer(0)),
            ("allowsPictureInPictureMediaPlayback", .bool(
                configuration.bool("allowsPictureInPictureMediaPlayback", default: true)
            )),
            ("ignoresViewportScaleLimits", .bool(false)), ("dragLiftDelay", .integer(0)),
            ("textInteractionGesturesEnabled", .bool(true)), ("longPressActionsEnabled", .bool(true)),
            ("systemPreviewEnabled", .bool(false)), ("shouldDecidePolicyBeforeLoadingQuickLookPreview", .bool(true)),
            ("scrollToTextFragmentIndicatorEnabled", .bool(true)), ("scrollToTextFragmentMarkingEnabled", .bool(true)),
            ("multiRepresentationHEICInsertionEnabled", .bool(false)),
        ]
        try configuration.finish()
        try preferences.finish()
        return try [
            ("configuration", .object(Object("WKWebViewConfiguration", values))),
            ("allowsBackForwardNavigationGestures", .bool(reader.bool("allowsBackForwardNavigationGestures", default: false))),
            ("customUserAgent", factory.string(reader.string("customUserAgent") ?? "")),
            ("allowsLinkPreview", .bool(reader.bool("allowsLinkPreview", default: true))),
            ("findInteractionEnabled", .bool(false)),
        ]
    }
}
