import Foundation

/// Scroll views, tables and collections, and effect views.
extension InterfaceValues {
    // MARK: UIScrollView

    // One branch per archived key, in UIScrollView's order.
    // swiftlint:disable:next cyclomatic_complexity
    func scrollView(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var values: Values = []
        func flag(_ key: String, _ name: String, default standard: Bool, archived: Bool) throws {
            if try reader.bool(name, default: standard) == archived { values.append((key, .bool(archived))) }
        }
        if let insets = try reader.geometry("inset", key: "scrollIndicatorInsets", ["minY", "minX", "maxY", "maxX"]) {
            values.append(("UIScrollIndicatorInsets", NibObjectFactory.geometry(insets)))
        }
        values.append(("UIScrollViewIndicatorInsetAdjustmentBehavior", .integer(1)))
        // ibtool leaves these out.
        _ = try (reader.geometry("inset", key: "contentInset", []), reader.geometry("size", key: "contentSize", []))
        try flag("UIShowsHorizontalScrollIndicator", "showsHorizontalScrollIndicator", default: true, archived: false)
        try flag("UIShowsVerticalScrollIndicator", "showsVerticalScrollIndicator", default: true, archived: false)
        let indicatorStyle = try reader.value("indicatorStyle", in: ["default": 0, "black": 1, "white": 2], default: 0)
        if indicatorStyle != 0 { values.append(("UIIndicatorStyle", .integer(Int64(indicatorStyle)))) }
        try flag("UIScrollDisabled", "scrollEnabled", default: true, archived: false)
        if case .bool(false)? = values.last?.value, values.last?.key == "UIScrollDisabled" {
            values[values.count - 1].value = .bool(true)
        }
        try flag("UIBounceEnabled", "bounces", default: true, archived: false)
        try flag("UIPagingEnabled", "pagingEnabled", default: false, archived: true)
        try flag("UIDelaysContentTouches", "delaysContentTouches", default: true, archived: false)
        try flag("UICanCancelContentTouches", "canCancelContentTouches", default: true, archived: false)
        for (key, name) in [("UIMinimumZoomScale", "minimumZoomScale"), ("UIMaximumZoomScale", "maximumZoomScale")] {
            if let scale = try reader.number(name), scale != 1 { values.append((key, .float(Float(scale)))) }
        }
        try flag("UIBouncesZoom", "bouncesZoom", default: true, archived: true)
        if node.className == "UITextView" { values.append(("UIContentSize", contentSize(ofTextView: node))) }
        try flag("UIDirectionalLockEnabled", "directionalLockEnabled", default: false, archived: true)
        try flag("UIAlwaysBounceVertical", "alwaysBounceVertical", default: false, archived: true)
        try flag("UIAlwaysBounceHorizontal", "alwaysBounceHorizontal", default: false, archived: true)
        let dismissMode = try reader.value("keyboardDismissMode", in: [
            "none": 0, "onDrag": 1, "interactive": 2, "onDragWithAccessory": 3, "interactiveWithAccessory": 4,
        ], default: 0)
        if dismissMode != 0 { values.append(("UIKeyboardDismissMode", .integer(Int64(dismissMode)))) }
        if node.className == "UICollectionView" { values.append(("UIDelegate", .nil)) }
        if let refresh = node.named["refreshControl"] { values.append(("UIRefreshControl", .object(refresh.object))) }
        let adjustment = try reader.value("contentInsetAdjustmentBehavior", in: [
            "automatic": 0, "scrollableAxes": 1, "never": 2, "always": 3,
        ], default: 0)
        values.append(("UIScrollViewContentInsetAdjustmentBehavior", .integer(Int64(adjustment))))
        return values
    }

    /// The text views' content is as high as their text.
    private func contentSize(ofTextView node: InterfaceNode) -> Value {
        let frame = node.documentFrame
        let attributes = node.element.attributes
        let height: Double = attributes["scrollEnabled"] == "NO"
            ? frame.height : attributes["allowsEditingTextAttributes"] == "YES" ? 30 : 33
        return NibObjectFactory.geometry(frame.width, height)
    }

    // MARK: UITableView

    // One branch per archived key, in UITableView's order.
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    func tableView(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        _ = reader.string("dataMode")
        let style = try reader.value("style", in: ["plain": 0, "grouped": 1, "insetGrouped": 2], default: 0)
        let separators = try reader.value("separatorStyle", in: [
            "none": 0, "default": 1, "singleLine": 1, "singleLineEtched": 2,
        ], default: 1)
        var values: Values = [
            ("UITableViewStyle", .integer(Int64(style))), ("UIStyle", .integer(Int64(min(style, 1)))),
            ("UISeparatorStyle", .integer(Int64(separators))), ("UISeparatorStyleIOS5AndLater", .integer(Int64(separators))),
            ("UIPrefetchingEnabled", .bool(try reader.bool("prefetchingEnabled", default: true))),
        ]
        for (key, name, standard) in [
            ("UIRowHeight", "rowHeight", -1), ("UISectionHeaderHeight", "sectionHeaderHeight", -1),
            ("UISectionFooterHeight", "sectionFooterHeight", -1), ("UIEstimatedRowHeight", "estimatedRowHeight", 0),
            ("UIEstimatedSectionHeaderHeight", "estimatedSectionHeaderHeight", 0),
            ("UIEstimatedSectionFooterHeight", "estimatedSectionFooterHeight", 0),
        ] as [(String, String, Double)] {
            values.append((key, .float(Float(try reader.number(name) ?? standard))))
        }
        values += [
            ("UIFillerRowHeight", .double(try reader.number("fillerRowHeight") ?? 0)),
            ("UISectionHeaderTopPadding", .double(try reader.number("sectionHeaderTopPadding") ?? -1)),
        ]
        if try !reader.bool("allowsSelection", default: true) { values.append(("UIAllowsSelection", .bool(false))) }
        if try reader.bool("allowsMultipleSelection", default: false) { values.append(("UIAllowsMultipleSelection", .bool(true))) }
        if try reader.bool("allowsSelectionDuringEditing", default: false) {
            values.append(("UIAllowsSelectionDuringEditing", .bool(true)))
        }
        if try reader.bool("allowsMultipleSelectionDuringEditing", default: false) {
            values.append(("UIAllowsMultipleSelectionDuringEditing", .bool(true)))
        }
        values.append(("UIInsetsContentViewsToSafeArea", .bool(try reader.bool("contentViewInsetsToSafeArea", default: true))))
        if let header = node.named["tableHeaderView"] { values.append(("UITableHeaderView", .object(header.object))) }
        if let footer = node.named["tableFooterView"] { values.append(("UITableFooterView", .object(footer.object))) }
        let separatorColor = try color(reader, "separatorColor", as: "UISeparatorColor")
        values += separatorColor.isEmpty ? [("UISeparatorColor", factory.color(.system("separatorColor")))] : separatorColor
        try values += color(reader, "sectionIndexColor", as: "UISectionIndexColor")
        if let rows = try reader.integer("sectionIndexMinimumDisplayRowCount"), rows != 0 {
            values.append(("UISectionIndexMinimumDisplayRowCount", .integer(rows)))
        }
        if !node.prototypes.isEmpty {
            values.append(("UITableViewCellPrototypeNibs", try prototypeNibs(node.prototypes)))
            values.append(("UITableViewCellPrototypeNibExternalObjects", try prototypeObjects(node.prototypes)))
        }
        values.append(("UISeparatorInsetReference", .integer(Int64(try reader.value(
            "separatorInsetReference", in: ["fromCellEdges": 0, "fromSafeArea": 1], default: 0
        )))))
        if try reader.bool("springLoaded", default: false) { values.append(("UISpringLoaded", .bool(true))) }
        return values
    }

    private func reuseKey(_ prototype: InterfaceNode.Prototype) -> Value {
        let key = switch prototype.kind {
        case .cell: prototype.reuseIdentifier
        case .header: "UICollectionElementKindSectionHeader/\(prototype.reuseIdentifier)"
        case .footer: "UICollectionElementKindSectionFooter/\(prototype.reuseIdentifier)"
        }
        return factory.string(key)
    }

    private func prototypeNibs(_ prototypes: [InterfaceNode.Prototype]) throws -> Value {
        factory.dictionary(try prototypes.flatMap { prototype in
            let data = Object("NSData", [("NS.bytes", .data(try prototype.nib.archive().encode()))])
            return [reuseKey(prototype), .object(Object("UINib", [
                ("captureEnclosingNIBBundleOnDecode", .bool(true)), ("archiveData", .object(data)),
            ]))]
        }, mutable: true)
    }

    private func prototypeObjects(_ prototypes: [InterfaceNode.Prototype]) throws -> Value {
        factory.dictionary(try prototypes.flatMap {
            [reuseKey($0), try nib.externalObjects(of: $0.nib, factory: factory, mutable: true)]
        }, mutable: true)
    }

    func tableSection(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var values: Values = []
        if let title = reader.string("headerTitle") ?? reader.child("string", key: "headerTitle")?.text {
            values.append(("UITableSectionHeaderTitle", factory.string(title)))
        }
        if let title = reader.string("footerTitle") ?? reader.child("string", key: "footerTitle")?.text {
            values.append(("UITableSectionFooterTitle", factory.string(title)))
        }
        values.append(("UITableSectionRows", factory.array(try node.links.map { cell in
            let height = cell.element.attributes["rowHeight"].flatMap(Double.init) ?? -1
            return .object(Object("UITableViewRow", [
                ("UITableRowCell", .object(cell.object)), ("UITableRowHeight", .float(Float(height))),
            ]))
        })))
        return values
    }

    // MARK: UITableViewCell

    private static let accessories = [
        "none": 0, "disclosureIndicator": 1, "detailDisclosureButton": 2, "checkmark": 3, "detailButton": 4,
    ]

    /// The line under the cell.
    func separator(of cell: InterfaceNode, size: CGSize) -> Object {
        let inset = cell.element.child("inset", key: "separatorInset")?.attributes ?? [:]
        let (left, right) = (inset["minX"].flatMap(Double.init) ?? 0, inset["maxX"].flatMap(Double.init) ?? 0)
        return plainView("_UITableViewCellSeparatorView", frame: CGRect(
            x: 8 + left, y: size.height - 1, width: size.width - 16 - left - right, height: 1
        ))
    }

    // One branch per archived key, in UITableViewCell's order.
    // swiftlint:disable:next cyclomatic_complexity
    func tableCell(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var values: Values = []
        if let identifier = reader.string("reuseIdentifier"), !identifier.isEmpty {
            values.append(("UIReuseIdentifier", factory.string(identifier)))
        }
        let style = try reader.value("style", in: [
            "IBUITableViewCellStyleDefault": 0, "IBUITableViewCellStyleValue1": 1, "IBUITableViewCellStyleValue2": 2,
            "IBUITableViewCellStyleSubtitle": 3,
        ], default: 0)
        if style != 0 { values.append(("UITableViewCellStyle", .integer(Int64(style)))) }
        // Only static tables store the height, in the row.
        _ = reader.string("rowHeight")
        let selection = try reader.value("selectionStyle", in: ["none": 0, "blue": 1, "gray": 2, "default": 3], default: 3)
        if selection != 3 { values.append(("UISelectionStyle", .integer(Int64(selection)))) }
        for (key, name) in [("UIAccessoryType", "accessoryType"), ("UIEditingAccessoryType", "editingAccessoryType")] {
            let accessory = try reader.value(name, in: Self.accessories, default: 0)
            if accessory != 0 { values.append((key, .integer(Int64(accessory)))) }
        }
        if try reader.bool("showsReorderControl", default: false) { values.append(("UIShowsReorderControl", .bool(true))) }
        // ibtool leaves this out.
        _ = reader.string("shouldIndentWhileEditing")
        if let level = try reader.integer("indentationLevel"), level != 0 { values.append(("UIIndentationLevel", .integer(level))) }
        values.append(("UIIndentationWidth", .float(Float(try reader.number("indentationWidth") ?? 10))))
        if let insets = try reader.geometry("inset", key: "separatorInset", ["minY", "minX", "maxY", "maxX"]) {
            values.append(("UISeparatorInset", NibObjectFactory.geometry(insets)))
        }
        values += [
            ("UISystemBackgroundView", selection == 0 ? .object(cellBackground(size: node.documentFrame.size)) : .nil),
            ("UIContentConfigurationView", .nil),
            ("UIContentView", node.named["contentView"].map { .object($0.object) } ?? .nil),
        ]
        for (key, name) in [("UITextLabel", "textLabel"), ("UIDetailTextLabel", "detailTextLabel"), ("UIImageView", "imageView")] {
            _ = reader.string(name)
            values.append((key, node.named[name].map { .object($0.object) } ?? .nil))
        }
        return values
    }

    static var cellColor: ColorValue {
        var color = ColorValue.system("systemBackgroundColor")
        color.systemName = "tableCellPlainBackgroundColor"
        return color
    }

    /// What cells that don't show their selection are drawn on.
    private func cellBackground(size: CGSize) -> Object {
        let view = plainView("_UISystemBackgroundView", frame: CGRect(origin: .zero, size: size))
        view.values.append(("configurationAPI", backgroundConfiguration(
            radius: 0, color: factory.color(Self.cellColor), stroke: factory.color(.clear), strokeWidth: 0, style: (11, 1)
        )))
        return view
    }

    // MARK: Collections

    func collectionView(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        _ = reader.string("dataMode")
        guard let layout = node.named["collectionViewLayout"] else {
            throw StoryboardError.invalid("a collection view without a layout")
        }
        var values: Values = [("UICollectionLayout", .object(layout.object))]
        // ibtool leaves this out.
        _ = reader.string("allowsMultipleSelection")
        values.append(("UIAllowsUserInitiatedMultipleSelection", .bool(true)))
        let supplementary = node.prototypes.filter { $0.kind != .cell }
        let cells = node.prototypes.filter { $0.kind == .cell }
        if !cells.isEmpty { values.append(("UICollectionViewCellPrototypeNibExternalObjects", try prototypeObjects(cells))) }
        if !supplementary.isEmpty {
            values.append(("UICollectionViewSupplementaryViewPrototypeNibExternalObjects", try prototypeObjects(supplementary)))
        }
        if !cells.isEmpty { values.append(("UICollectionViewCellNibDict", try prototypeNibs(cells))) }
        if !supplementary.isEmpty {
            values.append(("UICollectionViewSupplementaryViewNibDict", try prototypeNibs(supplementary)))
        }
        values.append(("UICollectionViewPrefetchingEnabled", .bool(try reader.bool("prefetchingEnabled", default: true))))
        return values
    }

    func flowLayout(_ reader: ElementReader) throws -> Values {
        var values: Values = []
        func size(_ key: String, _ name: String) throws {
            guard let size = try reader.geometry("size", key: name, ["width", "height"]), size != [0, 0] else { return }
            values.append((key, NibObjectFactory.geometry(size)))
        }
        for (key, name) in [("UILineSpacing", "minimumLineSpacing"), ("UIInteritemSpacing", "minimumInteritemSpacing")] {
            if let spacing = try reader.number(name), spacing != 10 { values.append((key, .float(Float(spacing)))) }
        }
        try size("UIItemSize", "itemSize")
        try size("UIEstimatedItemSize", "estimatedItemSize")
        try size("UIHeaderReferenceSize", "headerReferenceSize")
        try size("UIFooterReferenceSize", "footerReferenceSize")
        if let insets = try reader.geometry("inset", key: "sectionInset", ["minY", "minX", "maxY", "maxX"]),
           insets != [0, 0, 0, 0] {
            values.append(("UISectionInset", NibObjectFactory.geometry(insets)))
        }
        if try reader.value("scrollDirection", in: ["vertical": 0, "horizontal": 1], default: 0) == 1 {
            values.append(("UIScrollDirection", .integer(1)))
        }
        // Set with a key-value pair.
        _ = reader.string("automaticEstimatedItemSize")
        return values
    }

    func collectionCell(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var values: Values = []
        if let identifier = reader.string("reuseIdentifier"), !identifier.isEmpty {
            values.append(("UIReuseIdentifier", factory.string(identifier)))
        }
        guard node.className == "UICollectionViewCell" else { return values }
        return values + [
            ("UISystemBackgroundView", .nil), ("UIContentConfigurationView", .nil),
            ("UIContentView", node.named["contentView"].map { .object($0.object) } ?? .nil),
        ]
    }

    // MARK: UIVisualEffectView

    /// Blur style → material and automatic style (nil if not archived) and style.
    private static let blurStyles: [String: (material: Int64?, automatic: Int64?, style: Int64)] = [
        "regular": (nil, 4, 1), "dark": (nil, nil, 2), "systemMaterial": (8, 4, 1),
    ]

    func visualEffect(_ node: InterfaceNode, _ reader: ElementReader) throws -> Values {
        var effect = Value.nil
        if let element = reader.child("blurEffect") {
            let blur = try blurStyle(element)
            effect = .object(Object("UIBlurEffect",
                (blur.material.map { [("UIBlurEffectMaterialStyle", .integer($0))] } ?? [])
                + (blur.automatic.map { [("UIBlurEffectAutomaticStyle", .integer($0))] } ?? [])
                + [("UIBlurEffectStyle", .integer(blur.style))]))
        } else if let element = reader.child("vibrancyEffect") {
            guard element.attributes["style"] == "label", let blur = try element.child("blurEffect").map(blurStyle) else {
                throw StoryboardError.unsupported("the vibrancy effect \(element.attributes["style"] ?? "")")
            }
            effect = .object(Object("UIVibrancyEffect", [("UIVibrancyEffectVibrancyStyle", .integer(0))]
                + (blur.material.map { [("UIVibrancyEffectBlurMaterialStyle", .integer($0))] } ?? [])
                + (blur.automatic.map { [("UIVibrancyEffectBlurAutomaticStyle", .integer($0))] } ?? [])
                + [("UIVibrancyEffectBlurStyle", .integer(blur.style))]))
        }
        guard let content = node.named["contentView"] else { throw StoryboardError.invalid("an effect view without content") }
        return [
            ("UIVisualEffectViewEffect", effect), ("UIVisualEffectViewGroupName", .nil),
            ("UIVisualEffectViewContentView", .object(content.object)),
        ]
    }

    private func blurStyle(_ element: Element) throws -> (material: Int64?, automatic: Int64?, style: Int64) {
        guard let style = Self.blurStyles[element.attributes["style"] ?? ""] else {
            throw StoryboardError.unsupported("the blur effect \(element.attributes["style"] ?? "")")
        }
        return style
    }
}
