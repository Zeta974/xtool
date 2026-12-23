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

    /// A `UIOffset` as text.
    func offset(_ reader: ElementReader, _ name: String) throws -> Value? {
        guard let offset = reader.child("offsetWrapper", key: name)?.attributes,
              let horizontal = offset["horizontal"].flatMap(Double.init), let vertical = offset["vertical"].flatMap(Double.init)
        else { return nil }
        return factory.string("{\(Self.short(horizontal)), \(Self.short(vertical))}")
    }

    /// `<textAttributes>`: the color and the font of a bar's titles.
    private func titleAttributes(_ reader: ElementReader, _ name: String) throws -> (color: Value?, font: FontValue?)? {
        guard let element = reader.child("textAttributes", key: name) else { return nil }
        let attributes = ElementReader(element)
        let color = try color(attributes, "textColor", as: "NSColor").first?.value
        let font = try attributes.child("fontDescription", key: "fontDescription").map { try FontValue($0) }
        try attributes.finish()
        return (color, font)
    }

    func navigationBar(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var values = try barStyle(reader)
        if try reader.bool("largeTitles", default: false) { values.append(("UIBarPrefersLargeTitles", .bool(true))) }
        func textAttributes(_ key: String, _ name: String) throws {
            guard let title = try titleAttributes(reader, name) else { return }
            let attributes: Values = (title.color.map { [("NSColor", $0)] } ?? [])
                + (title.font.map { [("NSFont", factory.font($0))] } ?? [])
            values.append((key, factory.dictionary(attributes.flatMap { [factory.string($0.key), $0.value] })))
        }
        try textAttributes("UIBarLargeTitleTextAttributes", "largeTitleTextAttributes")
        let controller = node.controllerOfBar
        if controller != nil { values.append(("UIIsLocked", .bool(true))) }
        try values += color(reader, "barTintColor", as: "UIBarTintColor")
        var items = node.links.filter { $0.className == "UINavigationItem" }.map(\.object)
        if let root = controller?.controller?.children.first { items = [navigationItem(of: root, bar: node.object)] }
        if !items.isEmpty { values.append(("UIItems", factory.array(items.map { .object($0) }, mutable: true))) }
        if let controller { values.append(("UIDelegate", .object(controller.object))) }
        try textAttributes("UITitleTextAttributes", "titleTextAttributes")
        try values += barPosition(2, reader)
        for (key, name) in [("Standard", "standard"), ("Compact", "compact"), ("ScrollEdge", "scrollEdge")] {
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
        var values: Values = []
        if let title = controllerTitle(controller) {
            values = [("UITitle", title), ("UIAttributedTitle", attributedTitle(title))]
        }
        values += [("UILargeTitleDisplayMode", .integer(0)), ("UINavigationBar", .reference(bar))]
        let item = Object("UINavigationItem", values)
        controller.controller?.impliedNavigationItem = item
        return item
    }

    /// The tab bar item of a screen, or the one UIKit makes for it.
    func tabBarItem(of controller: InterfaceNode) -> Object? {
        if let item = controller.named["tabBarItem"] { return item.object }
        guard let context = controller.controller, context.parent?.className == "UITabBarController" else { return nil }
        if let item = context.impliedTabBarItem { return item }
        let title = controllerTitle(controller).map { [("UITitle", $0)] } ?? []
        let item = Object("UITabBarItem", [("UIEnabled", .bool(true))] + title)
        context.impliedTabBarItem = item
        return item
    }

    private func controllerTitle(_ controller: InterfaceNode) -> Value? { text(ElementReader(controller.element), "title") }

    private func attributedTitle(_ title: Value) -> Value {
        .object(Object("NSAttributedString", [("NSString", title), ("NSAttributes", textAttributes([]))]))
    }

    func tabBar(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var values: Values = []
        var items = node.links.filter { $0.className == "UITabBarItem" }.map(\.object)
        if let controller = node.controllerOfBar {
            values.append(("UIDelegate", .object(controller.object)))
            items = (controller.controller?.children ?? []).compactMap(tabBarItem)
        }
        if !items.isEmpty { values.append(("UIItems", factory.array(items.map { .object($0) }))) }
        try values += color(reader, "barTintColor", as: "UIBarTintColor")
        let positioning = try reader.value("itemPositioning", in: ["automatic": 0, "fill": 1, "centered": 2], default: 0)
        if positioning != 0 { values.append(("UITabBarItemPositioning", .integer(Int64(positioning)))) }
        for (key, name) in [("UITabBarItemWidth", "itemWidth"), ("UITabBarItemSpacing", "itemSpacing")] {
            if let size = try reader.number(name), size != 0 { values.append((key, .double(size))) }
        }
        // ibtool leaves these out.
        _ = (reader.child("color", key: "unselectedItemTintColor"), reader.child("color", key: "selectedImageTintColor"))
        values.append(try translucence(reader))
        try values += barStyle(reader)
        for (key, name) in [("Standard", "standard"), ("ScrollEdge", "scrollEdge")] {
            guard let appearance = node.named["\(name)Appearance"] else { continue }
            values.append(("UITabBar\(key)Appearance", .object(Object(appearance.className, try self.values(of: appearance)))))
        }
        return values
    }

    /// `UITabBarAppearance`.
    func tabBarAppearance(_ reader: ElementReader) throws -> Values {
        _ = reader.string("backgroundImageContentMode")
        var values: Values = [("Idiom", .integer(1)), ("OverrideUIStyle", .integer(0))]
        let color = try color(reader, "backgroundColor", as: "Background.Color")
        let shadow = try self.color(reader, "shadowColor", as: "Background.ShadowColor")
        if color.isEmpty, shadow.isEmpty {
            values.append(("Background.Style", .integer(1)))
        } else {
            values.append(("Background.Effect", factory.shared("bar effect") {
                Object("UIBlurEffect", [
                    ("UIBlurEffectMaterialStyle", .integer(10)), ("UIBlurEffectAutomaticStyle", .integer(5)),
                    ("UIBlurEffectStyle", .integer(0)),
                ])
            }))
            values += color
            values += shadow.isEmpty ? [("Background.ShadowColor", factory.color(Self.chromeShadow))] : shadow
        }
        for (style, key) in ["Stacked", "Inline", "CompactInline"].enumerated() {
            values.append((key, .object(Object("UITabBarItemAppearance", [("DefaultStyle", .integer(Int64(style)))]))))
        }
        let positioning = try reader.value("stackedItemPositioning", in: ["automatic": 0, "fill": 1, "centered": 2], default: 0)
        if positioning != 0 { values.append(("Layout.Positioning", .integer(Int64(positioning)))) }
        for (key, name) in [("Layout.Width", "stackedItemWidth"), ("Layout.Spacing", "stackedItemSpacing")] {
            if let size = try reader.number(name), size != 0 { values.append((key, .double(size))) }
        }
        return values
    }

    private static let chromeShadow = ColorValue(components: .white(0, alpha: 0.3), systemName: "_systemChromeShadowColor")

    /// `UINavigationBarAppearance`.
    func appearance(_ reader: ElementReader) throws -> Values {
        // Only used with a background image.
        _ = reader.string("backgroundImageContentMode")
        func buttons(_ values: Values) -> Value { .object(Object("UIBarButtonItemAppearance", values)) }
        let color = try color(reader, "backgroundColor", as: "Background.Color")
        let shadow = try self.color(reader, "shadowColor", as: "Background.ShadowColor")
        func image(_ name: String, as key: String) throws -> Values {
            guard let element = reader.child("imageReference", key: name) else { return [] }
            let image = ElementReader(element)
            let value = try self.image(image, "image")
            try image.finish()
            return value.map { [(key, $0)] } ?? []
        }
        let background = try color + image("backgroundImage", as: "Background.Image")
        let shadows = try shadow + image("shadowImage", as: "Background.ShadowImage")
        var titles: Values = []
        func title(_ key: String, _ title: (color: Value?, font: FontValue?), _ standard: FontValue) {
            titles.append(("Title.\(key)Attributes", .object(Object("NSAttributedString", [
                ("NSString", factory.string(" ")),
                ("NSAttributes", textAttributes([
                    ("NSColor", title.color ?? factory.color(.label)), ("NSFont", factory.font(title.font ?? standard)),
                ])),
            ]))))
        }
        if let inline = try titleAttributes(reader, "titleTextAttributes") {
            title("Inline", inline, .barTitle(style: "Headline", size: 17, archivedSize: 14))
            title("InlineWithSubtitle", inline, .barTitle(style: "ShortEmphasizedSubhead", size: 15, archivedSize: 15))
        }
        if let offset = try offset(reader, "titlePositionAdjustment") { titles.append(("Title.InlineOffset", offset)) }
        if let large = try titleAttributes(reader, "largeTitleTextAttributes") {
            title("Large", large, .largeBarTitle(style: "EmphasizedTitle0", size: 34))
            title("LargeWithSubtitle", large, .largeBarTitle(style: "EmphasizedTitle2", size: 22))
        }
        return [("Idiom", .integer(1)), ("OverrideUIStyle", .integer(0))]
            + (background.isEmpty && shadows.isEmpty
                ? [("Background.Style", .integer(3))] : background + [("Background.Visibility", .integer(1))])
            + shadows + titles + [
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
        "play": 17, "pause": 18, "rewind": 19, "fastForward": 20, "undo": 21, "redo": 22, "pageCurl": 23,
        // ibtool knows them, but stores "done".
        "close": 0, "writingTools": 0,
    ]

    func barButtonItem(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var values: Values = try largeContentImage(reader)
        if let view = node.named["customView"] { values.append(("UICustomView", .object(view.object))) }
        if try reader.bool("enabled", default: true) { values.append(("UIEnabled", .bool(true))) }
        let system = try reader.value("systemItem", in: Self.systemItems, default: -1)
        if system >= 0 { values += [("UIIsSystemItem", .bool(true)), ("UISystemItem", .integer(Int64(system)))] }
        let style = try reader.value("style", in: ["plain": 0, "bordered": 1, "prominent": 1, "done": 2], default: 1)
        if node.named["customView"] == nil, style != 0 { values.append(("UIStyle", .integer(Int64(style)))) }
        if system == 5 || system == 6 { values.append(("UIHidesSharedBG", .bool(true))) }
        // ibtool leaves these out.
        _ = (reader.string("selected"), reader.string("landscapeImagePhone"))
        _ = reader.child("inset", key: "landscapeImagePhoneInsets")
        if try reader.bool("hidden", default: false) { values.append(("UIItemHidden", .bool(true))) }
        if let tag = try reader.integer("tag"), tag != 0 { values.append(("UITag", .integer(tag))) }
        if let title = text(reader, "title") { values.append(("UITitle", title)) }
        if let width = try reader.number("width"), width != 0 { values.append(("UIWidth", .float(Float(width)))) }
        if let image = try image(reader, "image") { values.append(("UIImage", image)) }
        values += try imageInsets(reader)
        values += try color(reader, "tintColor", as: "UITintColor")
        if try reader.bool("springLoaded", default: false) { values.append(("UISpringLoaded", .bool(true))) }
        if try reader.bool("changesSelectionAsPrimaryAction", default: false) {
            values.append(("UIBarButtonSelectionAsPrimary", .bool(true)))
        }
        return values
    }

    private func largeContentImage(_ reader: ElementReader) throws -> Values {
        try image(reader, "largeContentSizeImage", catalog: "largeContentSizeImageCatalog")
            .map { [("_UIBarItemLargeContentSizeImageCodingKey", $0)] } ?? []
    }

    private func imageInsets(_ reader: ElementReader) throws -> Values {
        guard let insets = try reader.geometry("inset", key: "imageInsets", ["minY", "minX", "maxY", "maxX"]),
              insets.contains(where: { $0 != 0 }) else { return [] }
        return [("UIImageInsets", NibObjectFactory.geometry(insets))]
    }

    // swiftlint:disable:next cyclomatic_complexity
    func navigationItem(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var values: Values = []
        let title = text(reader, "title")
        if let title { values.append(("UITitle", title)) }
        if let view = node.named["titleView"] { values.append(("UITitleView", .object(view.object))) }
        if let title { values.append(("UIAttributedTitle", attributedTitle(title))) }
        if let prompt = text(reader, "prompt") { values.append(("UIPrompt", prompt)) }
        if let back = node.named["backBarButtonItem"] { values.append(("UIBackBarButtonItem", .object(back.object))) }
        if try reader.bool("leftItemsSupplementBackButton", default: false) {
            values.append(("UILeftItemsSupplementBackButton", .bool(true)))
        }
        // ibtool leaves these out.
        for name in ["largeTitle", "subtitle", "hidesBackButton", "backButtonTitle", "backButtonDisplayMode"] {
            _ = reader.string(name)
        }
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
        let style = try reader.value("style", in: ["navigator": 0, "browser": 1, "editor": 2], default: 0)
        if style != 0 { values.append(("UIStyle", .integer(Int64(style)))) }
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
        var values: Values = try largeContentImage(reader)
        let system = try reader.value("systemItem", in: Self.systemTabs, default: -1)
        if system >= 0 { values.append(("UISystemItem", .integer(Int64(system)))) }
        if try reader.bool("enabled", default: true) { values.append(("UIEnabled", .bool(true))) }
        if let tag = try reader.integer("tag"), tag != 0 { values.append(("UITag", .integer(tag))) }
        if let title = text(reader, "title") { values.append(("UITitle", title)) }
        if let badge = text(reader, "badgeValue") { values.append(("UIBadgeValue", badge)) }
        values += try color(reader, "badgeColor", as: "UIBadgeColor")
        if let image = try image(reader, "image") { values.append(("UIImage", image)) }
        if case .object(let object)? = try image(reader, "selectedImage", catalog: "selectedImageCatalog") {
            // Its own object even if both images are the same.
            values.append(("UISelectedTemplateImage", .object(Object(object.className, object.values))))
        }
        values += try imageInsets(reader)
        if let image = try image(reader, "landscapeImage", catalog: "landscapeImageCatalog") {
            values.append(("UIImageLandscape", image))
        }
        if let offset = try offset(reader, "titlePositionAdjustment") { values.append(("UITitlePositionAdjustment", offset)) }
        if try reader.bool("springLoaded", default: false) { values.append(("UISpringLoaded", .bool(true))) }
        return values
    }

    // MARK: Maps and web views

    func mapView(_ reader: ElementReader) throws -> Values {
        let type = try reader.value("mapType", in: ["standard": 0, "satellite": 1, "hybrid": 2], default: 0)
        let showsTraffic = try reader.bool("showsTraffic", default: false)
        // ibtool leaves these out.
        _ = (reader.string("showsBuildings"), reader.string("showsPointsOfInterest"))
        return try [
            ("MKDelegate", .nil),
            ("MKMapType", .integer(Int64(type))),
            ("MKZoomEnabled", .bool(reader.bool("zoomEnabled", default: true))),
            ("MKScrollEnabled", .bool(reader.bool("scrollEnabled", default: true))),
            ("MKShowsUserLocation", .bool(reader.bool("showsUserLocation", default: false))),
            ("MKPitchButtonVisibility", .integer(1)),
            ("MKPitchEnabled", .bool(reader.bool("pitchEnabled", default: true))),
            ("MKRotateEnabled", .bool(reader.bool("rotateEnabled", default: true))),
            ("MKShowsBuildings", .bool(true)),
            ("MKShowsTraffic", .bool(showsTraffic)),
            ("MKShowsCompass", .bool(reader.bool("showsCompass", default: true))),
            ("MKShowsScaleKey", .bool(reader.bool("showsScale", default: false))),
            ("MKShowsUserTrackingButton", .bool(false)),
            ("MKShowsPointsOfInterest", .bool(true)),
            ("MKPointOfInterestFilter", .nil),
            ("MKPreferredConfiguration", .object(Object([
                "MKStandardMapConfiguration", "MKImageryMapConfiguration", "MKHybridMapConfiguration",
            ][type], [
                ("MKMapConfigurationElevationStyle", .integer(0)), ("MKMapConfigurationShowsTraffic", .bool(showsTraffic)),
                ("MKMapConfigurationShowsHiking", .bool(false)),
                ("MKMapConfigurationShowsTopographicFeatures", .bool(false)),
                ("MKMapConfigurationPointOfInterestFilter", .nil),
            ] + (type == 0 ? [("MKStandardMapConfigurationEmphasisStyle", .integer(0))] : [])))),
        ]
    }

    private func webDataDetectors(_ element: Element) throws -> Int64 {
        let reader = ElementReader(element)
        var types: Int64 = 0
        for (index, name) in [
            "phoneNumber", "link", "address", "calendarEvent", "trackingNumber", "flightNumber", "lookupSuggestion",
        ].enumerated() where try reader.bool(name, default: false) { types |= 1 << Int64(index) }
        try reader.finish()
        return types
    }

    func webView(_ reader: ElementReader) throws -> Values {
        let element = reader.child("wkWebViewConfiguration", key: "configuration")
            ?? Element(name: "wkWebViewConfiguration", attributes: [:], children: [])
        let configuration = ElementReader(element)
        let media = configuration.child("audiovisualMediaTypes", key: "mediaTypesRequiringUserActionForPlayback")
        let needsTap = media.map { $0.attributes["audio"] == "YES" || $0.attributes["video"] == "YES" } ?? false
        let detectors = try configuration.child("dataDetectorTypes", key: "dataDetectorTypes").map(webDataDetectors) ?? 127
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
            ("drawsBackground", .bool(true)), ("dataDetectorTypes", .integer(detectors)),
            ("allowsInlineMediaPlayback", .bool(configuration.bool("allowsInlineMediaPlayback", default: false))),
            ("allowsInlineMediaPlaybackAfterFullscreen", .bool(false)),
            ("mediaTypesRequiringUserActionForPlayback", .bool(needsTap)), ("selectionGranularity", .integer(0)),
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
