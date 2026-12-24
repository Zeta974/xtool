import Foundation

/// Controls other than buttons and text fields, and the simple indicators.
extension InterfaceValues {
    // MARK: UIControl

    func control(_ reader: ElementReader) throws -> Values {
        var values: Values = []
        if try reader.bool("selected", default: false) { values.append(("UISelected", .bool(true))) }
        if try !reader.bool("enabled", default: true) { values.append(("UIDisabled", .bool(true))) }
        // Only enabled controls can be highlighted.
        if try reader.bool("highlighted", default: false), values.isEmpty { values.append(("UIHighlighted", .bool(true))) }
        let vertical = try reader.value(
            "contentVerticalAlignment", in: ["center": 0, "top": 1, "bottom": 2, "fill": 3], default: 1
        )
        if vertical != 0 {
            values.append(("UIContentVerticalAlignment", .integer(Int64(vertical))))
            values.append(("UIContentVerticalAlignment2", .integer(Int64(vertical))))
        }
        let horizontal = try reader.value("contentHorizontalAlignment", in: [
            "center": 0, "left": 1, "right": 2, "fill": 3, "leading": 4, "trailing": 5,
        ], default: 1)
        if horizontal != 0 { values.append(("UIContentHorizontalAlignment", .integer(Int64(horizontal)))) }
        if try reader.bool("pointerInteraction", default: false) {
            values.append(("UIPointerInteractionEnabled", .bool(true)))
        }
        if try reader.bool("showsMenuAsPrimaryAction", default: false) { values.append(("UIContextMenuIsPrimary", .bool(true))) }
        return values
    }

    func `switch`(_ reader: ElementReader) throws -> Values {
        var values: Values = []
        if reader.element.attributes["enabled"] != "NO" { values.append(("UISwitchEnabled", .bool(true))) }
        if try reader.bool("on", default: false) { values.append(("UISwitchOn", .bool(true))) }
        try values += color(reader, "onTintColor", as: "UISwitchOnTintColor")
        try values += color(reader, "tintColor", as: "UISwitchTintColor")
        try values += color(reader, "thumbTintColor", as: "UISwitchThumbTintColor")
        // Only used on the Mac.
        _ = (reader.string("style"), reader.string("title"))
        return values
    }

    func slider(_ reader: ElementReader) throws -> Values {
        var values: Values = [("UIValue", .float(Float(try reader.number("value") ?? 0)))]
        let (minimum, maximum) = (try reader.number("minValue") ?? 0, try reader.number("maxValue") ?? 1)
        if minimum != 0 { values.append(("UIMinValue", .float(Float(minimum)))) }
        if maximum != 1 { values.append(("UIMaxValue", .float(Float(maximum)))) }
        if try !reader.bool("continuous", default: true) { values.append(("UIContinuous", .bool(false))) }
        for (key, name) in [("UIMinimumValueImage", "minimumValueImage"), ("UIMaximumValueImage", "maximumValueImage")] {
            if let image = try image(reader, name, catalog: "\(name)Catalog") { values.append((key, image)) }
        }
        try values += color(reader, "minimumTrackTintColor", as: "UIMinimumTintColor")
        try values += color(reader, "maximumTrackTintColor", as: "UIMaximumTintColor")
        try values += color(reader, "thumbTintColor", as: "UIThumbTintColor")
        values.append(("UIBehavioralStyle", .integer(0)))
        return values
    }

    func stepper(_ reader: ElementReader) throws -> Values {
        var values: Values = []
        for (key, name, standard) in [
            ("UIValue", "value", 0), ("UIMinimumValue", "minimumValue", 0), ("UIMaximumValue", "maximumValue", 100),
            ("UIStepValue", "stepValue", 1),
        ] as [(String, String, Double)] {
            if let value = try reader.number(name), value != standard { values.append((key, .double(value))) }
        }
        if try !reader.bool("continuous", default: true) { values.append(("UIContinuous", .bool(false))) }
        if try !reader.bool("autorepeat", default: true) { values.append(("UIAutorepeat", .bool(false))) }
        if try reader.bool("wraps", default: false) { values.append(("UIWraps", .bool(true))) }
        return values
    }

    func pageControl(_ reader: ElementReader) throws -> Values {
        var values: Values = []
        if let pages = try reader.integer("numberOfPages"), pages != 0 { values.append(("UINumberOfPages", .integer(pages))) }
        values.append(("UICurrentPage", .integer(try reader.integer("currentPage") ?? 0)))
        if try reader.bool("hidesForSinglePage", default: false) { values.append(("UIHideForSinglePage", .bool(true))) }
        try values += color(reader, "currentPageIndicatorTintColor", as: "UICurrentPageIndicatorTintColor")
        try values += color(reader, "pageIndicatorTintColor", as: "UIPageIndicatorTintColor")
        // ibtool leaves these out.
        _ = (reader.string("allowsContinuousInteraction"), reader.string("preferredIndicatorImage"))
        _ = (reader.string("defersCurrentPageDisplay"), reader.string("backgroundStyle"))
        return values
    }

    func colorWell(_ reader: ElementReader) throws -> Values {
        var values = try color(reader, "selectedColor", as: "UIColorWellColor")
        if values.isEmpty { values.append(("UIColorWellColor", .nil)) }
        values.append(("UIColorWellTitle", reader.string("title").map(factory.string) ?? .nil))
        values.append(("UIColorWellSupportsAlpha", .bool(try reader.bool("supportsAlpha", default: true))))
        return values
    }

    // MARK: UISegmentedControl

    /// The segments sit in two views, behind an empty one.
    func segments(_ node: InterfaceNode, _ reader: ElementReader, size: CGSize) throws -> [Object] {
        let elements = reader.child("segments")?.children ?? []
        let segments = try elements.enumerated().map { index, element in
            try segment(element, position: index == 0 ? 0 : index == 1 ? 3 : 1, key: "\(node.id).segmentTitles[\(index)]")
        }
        node.companions = segments
        let frame = CGRect(origin: .zero, size: size)
        let inner = plainView("UIView", frame: frame, subviews: segments, tag: -2032, mask: 18)
        return [
            plainView("UIView", frame: frame, mask: 18),
            plainView("UIView", frame: frame, subviews: [inner], tag: -2031, mask: 18),
        ]
    }

    private func segment(_ element: Element, position: Int64, key: String) throws -> Object {
        let reader = ElementReader(element)
        var values: Values = [
            ("UIBounds", NibObjectFactory.geometry(0, 0, 0, 32)), ("UICenter", NibObjectFactory.geometry(0, 16)),
            ("UIDeepDrawRect", .bool(true)),
        ]
        if try !reader.bool("enabled", default: true) { values.append(("UIUserInteractionDisabled", .bool(true))) }
        values += [
            ("UIAutoresizeSubviews", .bool(true)), ("UIViewSemanticContentAttribute", .integer(0)),
            ("UIViewLargeContentStoredProperties", .nil),
        ]
        let title = reader.string("title") ?? ""
        let image = try image(reader, "image")
        values.append(("UISegmentInfo", image ?? factory.text(title, key: key)))
        if let width = try reader.number("width"), width != 0 { values.append(("UISegmentWidth", .float(Float(width)))) }
        if let offset = try reader.geometry("size", key: "contentOffset", ["width", "height"]) {
            values.append(("UISegmentContentOffset", NibObjectFactory.geometry(offset)))
        }
        values.append(("UISegmentStyle", .integer(5)))
        if position != 0 { values.append(("UISegmentPosition", .integer(position))) }
        try reader.finish()
        return Object("UISegment", values)
    }

    func segmentedControl(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var values: Values = [("UIPointerInteractionEnabled", .bool(true))]
        // Every style looks the same since iOS 13.
        _ = reader.string("segmentControlStyle")
        if try reader.bool("momentary", default: false) { values.append(("UIMomentary", .bool(true))) }
        values.append(("UISegments", factory.array(node.companions.map { .object($0) }, mutable: true)))
        if try reader.bool("apportionsSegmentWidthsByContent", default: false) {
            values.append(("UIUseProportionalWidthSegments", .bool(true)))
        }
        values.append(("UISelectedSegmentIndex", .integer(try reader.integer("selectedSegmentIndex") ?? -1)))
        if try reader.bool("springLoaded", default: false) { values.append(("UISpringLoaded", .bool(true))) }
        try values += color(reader, "selectedSegmentTintColor", as: "UISegmentedControlSelectedSegmentTintColor")
        return values
    }

    // MARK: UIDatePicker

    func datePicker(_ reader: ElementReader) throws -> Values {
        var values: Values = []
        let style = try reader.value("style", in: ["automatic": 0, "wheels": 1, "compact": 2, "inline": 3], default: 0)
        if style != 0 { values.append(("UIPickerStyle", .integer(Int64(style)))) }
        // ibtool doesn't know the mode for years and months, and leaves it out.
        let mode = try reader.value(
            "datePickerMode", in: ["time": 0, "date": 1, "dateAndTime": 2, "countDownTimer": 3, "yearAndMonth": 2], default: 2
        )
        if mode == 3, style > 1 { throw StoryboardError.invalid("a countdown needs the style wheels, ibtool fails with others") }
        // ibtool leaves this out.
        _ = reader.string("roundsToMinuteInterval")
        if mode != 2 { values.append(("UIDatePickerMode", .integer(Int64(mode)))) }
        if let locale = reader.child("locale", key: "locale")?.attributes["localeIdentifier"] {
            values.append(("UILocale", .object(Object("NSLocale", [("NS.identifier", factory.string(locale))]))))
        }
        if let interval = try reader.integer("minuteInterval"), interval != 1, mode != 1 {
            values.append(("UIMinuteInterval", .integer(interval)))
        }
        for (key, name) in [("UIDate", "date"), ("UIMinimumDate", "minimumDate"), ("UIMaximumDate", "maximumDate")] {
            guard let date = reader.child("date", key: name)?.attributes["timeIntervalSinceReferenceDate"] else { continue }
            guard let time = Double(date) else { throw StoryboardError.invalid("the date \(date)") }
            values.append((key, .object(Object("NSDate", [("NS.time", .double(time))]))))
        }
        let duration = try reader.number("countDownDuration") ?? 60
        if duration != 0, mode == 3 { values.append(("UICountDownDuration", .float(Float(duration)))) }
        if try !reader.bool("useCurrentDate", default: true) || mode == 3 {
            values.append(("UIDatePickerUseCurrentDateDuringDecoding", .bool(false)))
        }
        return values
    }

    // MARK: Indicators

    func progressView(_ reader: ElementReader) throws -> Values {
        var values: Values = []
        if try reader.value("progressViewStyle", in: ["default": 0, "bar": 1], default: 0) == 1 {
            values.append(("UIProgressViewStyle", .integer(1)))
        }
        if let progress = try reader.number("progress"), progress != 0 {
            values.append(("UIProgress", .float(Float(progress))))
        }
        // ibtool leaves the images out.
        for name in ["progressImage", "trackImage"] { _ = (reader.string(name), reader.string("\(name)Catalog")) }
        try values += color(reader, "trackTintColor", as: "UIProgressTrackTintColor")
        try values += color(reader, "progressTintColor", as: "UIProgressProgressTintColor")
        return values
    }

    private static let indicatorStyles: [String: (modern: Int64, classic: Int64)] = [
        "medium": (100, 1), "large": (101, 0), "gray": (2, 2), "white": (1, 1), "whiteLarge": (0, 0),
    ]

    func activityIndicator(_ reader: ElementReader) throws -> Values {
        let name = reader.string("style")
        guard let style = name.map({ Self.indicatorStyles[$0] }) ?? (0, 0) else {
            throw StoryboardError.unsupported("the activity indicator style \(name ?? "")")
        }
        var values: Values = [
            ("UIActivityIndicatorViewStyle-Modern", .integer(style.modern)),
            ("UIActivityIndicatorViewStyle", .integer(style.classic)),
        ]
        if try !reader.bool("hidesWhenStopped", default: false) { values.append(("UIHidesWhenStopped", .bool(false))) }
        if try reader.bool("animating", default: false) { values.append(("UIAnimating", .bool(true))) }
        let color = try color(reader, "color", as: "UIColor")
        values += color.isEmpty ? [("UIColor", .nil)] : color
        // Indicators are drawn in their tint color.
        _ = reader.child("color", key: "tintColor")
        if let color = color.first {
            values.append(("UITintColor", color.value))
        } else if style.modern >= 100 {
            values.append(("UITintColor", factory.color(.system("secondaryLabelColor"))))
        }
        if !color.isEmpty { values.append(("UIDisableUpdateColorOnTraitCollectionChange", .bool(true))) }
        return values
    }
}
