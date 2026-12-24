import Foundation

/// What Interface Builder varies by size class: other values of attributes, and views and constraints that
/// are only installed for some of them.
extension InterfaceValues {
    /// `_UITraitStorageList`: everything inside a top-level object that changes with the size classes.
    func traitStorages(of topLevel: InterfaceNode, nodes: [InterfaceNode]) throws -> Value? {
        var storages: [Value] = []
        var objects: [Object] = []
        for node in nodes {
            let own = try attributeStorages(node) + maskStorages(node)
            if !own.isEmpty { objects.append(node.object) }
            storages += own
            let constraints = try node.constraints.map { ($0.object, try constraintStorages($0)) }.filter { !$0.1.isEmpty }
            objects += constraints.map(\.0)
            // Xcode lists them twice.
            storages += (0..<2).flatMap { round in constraints.map { $0.1[round] } }
        }
        guard !storages.isEmpty else { return nil }
        return .object(Object("_UITraitStorageList", [
            ("UITopLevelObject", .object(topLevel.object)),
            ("UITraitStorages", factory.array(storages)),
            ("UIDescendants", set(objects)),
        ]))
    }

    private func set(_ objects: [Object], className: String = "NSSet") -> Value {
        .object(Object(className, objects.enumerated().map { ("NS.object.\($0)", .object($1)) }))
    }

    private var noTraits: Value { factory.shared("no traits") { Object("UITraitCollection") } }

    /// `_UIAttributeTraitStorage`: the values for some traits, then the one for all others.
    private func storage(
        _ keyPath: String, of object: Object, _ variants: [(traits: Values, value: Value)], default value: Value
    ) -> Value {
        let records = variants.map { (Value.object(Object("UITraitCollection", $0.traits)), $0.value) } + [(noTraits, value)]
        return .object(Object("_UIAttributeTraitStorage", [
            ("UIObject", .object(object)),
            ("UIKeyPath", factory.string(keyPath)),
            ("UIRecords", factory.array(records.map { traits, value in
                .object(Object("_UIAttributeTraitStorageRecord", [("UITraitCollection", traits), ("UIValue", value)]))
            }, mutable: true)),
        ]))
    }

    private func attributeStorages(_ node: InterfaceNode) throws -> [Value] {
        let variations = try InterfaceVariation.all(of: node.original).reversed()
        guard !variations.isEmpty else { return [] }
        func storage(
            _ keyPath: String, _ value: (Element) throws -> Value?, default standard: Value, own: Value? = nil
        ) throws -> Value? {
            let variants = try variations.compactMap { variation in
                try value(variation.element).map { (variation.traits, $0) }
            }
            guard !variants.isEmpty else { return nil }
            return try self.storage(keyPath, of: node.object, variants, default: own ?? value(node.original) ?? standard)
        }
        let zero = factory.number(integer: 0)
        func flag(_ name: String) throws -> Value? {
            try storage(name, { $0.attributes[name].map { factory.number(integer: $0 == "YES" ? 1 : 0) } }, default: zero)
        }
        func color(_ name: String, default standard: Value = .nil) throws -> Value? {
            try storage(name, { element in
                if element.child("nil", key: name) != nil { return .nil }
                return try element.child("color", key: name).map { factory.color(try ColorValue($0, resources: resources)) }
            }, default: standard)
        }
        func stackValue(_ name: String, _ values: [String: Int]) throws -> Value? {
            guard node.element.name == "stackView" else { return nil }
            return try storage(name, {
                try ElementReader($0).value(name, in: values, default: -1).nonNegative.map { factory.number(integer: Int64($0)) }
            }, default: zero)
        }
        // The stack's own spacing is an integer if it can be.
        let wholeSpacing = node.original.attributes["spacing"].flatMap(Int64.init).map { factory.number(integer: $0) }
        let isTextView = node.className == "UITextView"
        return try [
            stackValue("alignment", Self.stackAlignments),
            stackValue("axis", Self.stackAxes),
            color("backgroundColor"),
            flag("baselineRelativeArrangement"),
            stackValue("distribution", Self.stackDistributions),
            storage("font", { element in
                try element.child("fontDescription", key: "fontDescription").map { factory.font(try FontValue($0)) }
            }, default: factory.font(.labelFont)),
            flag("hidden"),
            color("highlightedColor", default: factory.color(.highlightedText)),
            storage("image", { element in
                let reader = ElementReader(element)
                return try image(reader, "image")
            }, default: .nil),
            storage("layoutMargins", { element in
                guard let margins = element.child("edgeInsets", key: "layoutMargins")?.attributes else { return nil }
                return edgeInsets { margins[$0].flatMap(Double.init) ?? 0 }
            }, default: edgeInsets { _ in 0 }),
            color("shadowColor"),
            storage(
                "spacing", { $0.attributes["spacing"].flatMap(Double.init).map { factory.number($0) } }, default: zero,
                own: wholeSpacing
            ),
            color("textColor", default: isTextView ? .nil : factory.color(.label)),
            color("tintColor"),
        ].compactMap { $0 }
    }

    private func edgeInsets(_ side: (String) -> Double) -> Value {
        .object(Object("NSValue", [("NS.special", .integer(12))] + ["top", "left", "bottom", "right"].map {
            ("NS.edgeval.\($0)", .double(side($0)))
        }))
    }

    private func constraintStorages(_ constraint: Constraint) throws -> [Value] {
        // Only the constant can vary.
        let variations = try InterfaceVariation.all(of: constraint.element).filter { $0.element.attributes["constant"] != nil }
            .reversed()
        guard !variations.isEmpty else { return [] }
        func constant(_ value: Double) -> Value {
            .object(Object("_NSLayoutConstraintConstant", [("UISymbolicConstant", .nil), ("UINumericConstant", .double(value))]))
        }
        let variants = try variations.map { variation in
            guard !constraint.isSymbolic, let value = variation.element.attributes["constant"].flatMap(Double.init) else {
                throw StoryboardError.unsupported("variations of standard distances")
            }
            return (variation.traits, value)
        }
        let standard = constraint.element.attributes["constant"].flatMap(Double.init) ?? 0
        return (0..<2).map { _ in
            storage(
                "encodedConstant", of: constraint.object, variants.map { ($0, constant($1)) }, default: constant(standard)
            )
        }
    }

    /// `_UIRelationshipTraitStorage`: the views or constraints that come and go.
    private func maskStorages(_ node: InterfaceNode) throws -> [Value] {
        let standard = node.original.children.first { $0.name == "variation" && $0.attributes["key"] == "default" }
        let variations = try InterfaceVariation.all(of: node.original)
        let candidates = [
            ("subviews", "traitStorageSubviews", node.subviews.map { ($0.id, $0.object) }),
            ("constraints", "traitStorageConstraints", node.constraints.map { ($0.id, $0.object) }),
        ]
        return candidates.compactMap { key, keyPath, objects in
            func references(_ element: Element?, _ name: String) -> [Object] {
                let ids = (element?.child("mask", key: key)?.children ?? [])
                    .filter { $0.name == name }.compactMap { $0.attributes["reference"] }
                // Xcode has sets here, whose order follows memory addresses.
                return objects.filter { ids.contains($0.0) }.map(\.1)
            }
            let first = standard ?? Element(name: "variation", attributes: [:], children: [])
            let records = [InterfaceVariation(element: first, traits: [])]
                + variations.filter { $0.element.child("mask", key: key) != nil }
            guard records.count > 1 || !references(standard, "exclude").isEmpty else { return nil }
            return .object(Object("_UIRelationshipTraitStorage", [
                ("UIObject", .object(node.object)),
                ("UIKeyPath", factory.string(keyPath)),
                ("UIRecords", factory.array(records.map { record in
                    .object(Object("_UIRelationshipTraitStorageRecord", [
                        ("UITraitCollection", record.traits.isEmpty ? noTraits : .object(Object("UITraitCollection", record.traits))),
                        ("UIAddedObjects", set(references(record.element, "include"))),
                        ("UIRemovedObjects", set(references(record.element, "exclude"))),
                    ]))
                }, mutable: true)),
                ("UIRelationshipCandidates", set(objects.map(\.1), className: "NSOrderedSet")),
            ]))
        }
    }
}

private extension Int {
    var nonNegative: Int? { self < 0 ? nil : self }
}

/// A `<variation>` for some traits.
struct InterfaceVariation {
    typealias Element = CoreDataModel.Element

    var element: Element
    /// The traits it's for, by the names UIKit gives them.
    var traits: InterfaceValues.Values

    private static let traitNames: [(name: String, trait: String, values: [String: Int64])] = [
        ("displayGamut", "DisplayGamut", ["P3": 1]),
        ("widthClass", "HorizontalSizeClass", ["compact": 1, "regular": 2]),
        ("heightClass", "VerticalSizeClass", ["compact": 1, "regular": 2]),
        ("userInterfaceStyle", "UserInterfaceStyle", ["light": 1, "dark": 2]),
    ]
    /// Attributes ibtool leaves out of variations.
    private static let ignored: Set<String> = [
        "key", "alpha", "text", "numberOfLines", "textAlignment", "adjustsFontSizeToFit", "lineBreakMode", "highlighted", "priority",
        "installed",
    ]
    private static let varied: Set<String> = [
        "alignment", "axis", "backgroundColor", "baselineRelativeArrangement", "constant", "distribution", "fontDescription",
        "hidden", "highlightedColor", "image", "catalog", "layoutMargins", "shadowColor", "spacing", "textColor", "tintColor",
    ]

    /// The variations of an element with something that ibtool doesn't leave out, but for the default one: those
    /// for the fewest traits first, then by name.
    static func all(of element: Element) throws -> [Self] {
        try element.children.filter { variation in
            variation.name == "variation" && variation.attributes["key"] != "default"
                && !(variation.children.isEmpty && Set(variation.attributes.keys).isSubset(of: ignored))
        }.map { variation in
            let names = Set(variation.attributes.keys).union(variation.children.compactMap { $0.attributes["key"] })
            if let name = names.subtracting(ignored).subtracting(varied).subtracting(["subviews", "constraints"]).min() {
                throw StoryboardError.unsupported("variations of \(name)")
            }
            let key = variation.attributes["key"] ?? ""
            let parts = key.split(separator: "-").map { $0.split(separator: "=").map(String.init) }
            let traits: InterfaceValues.Values = traitNames.compactMap { name, trait, values in
                parts.first { $0.first == name }.flatMap { values[$0.last ?? ""] }
                    .map { ("UITraitCollectionBuiltinTrait-_UITraitName\(trait)", .integer($0)) }
            }
            // ibtool refuses the contrast.
            guard traits.count == parts.count else {
                throw StoryboardError.unsupported("variations for traits (\(key))")
            }
            return Self(element: variation, traits: traits)
        }.sorted {
            ($0.traits.count, $0.element.attributes["key"] ?? "") < ($1.traits.count, $1.element.attributes["key"] ?? "")
        }
    }

    /// Whether it's for the light phone held upright that Interface Builder shows.
    private var isShown: Bool {
        traits.allSatisfy { key, value in
            guard case .integer(let number) = value else { return false }
            return key.hasSuffix("HorizontalSizeClass") && number == 1 || key.hasSuffix("VerticalSizeClass") && number == 2
        }
    }

    /// The variations of an element for the device that Interface Builder shows, the ones that win last.
    static func shown(of element: Element) throws -> [Element] {
        try all(of: element).filter(\.isShown).sorted { $0.traits.count < $1.traits.count }.map(\.element)
    }

    /// The element as Interface Builder shows it, which is what ibtool stores.
    static func merged(_ element: Element) throws -> Element {
        var merged = element
        for variation in try shown(of: element) {
            for (name, value) in variation.attributes where varied.contains(name) { merged.attributes[name] = value }
            for child in variation.children where varied.contains(child.attributes["key"] ?? "") {
                if let index = merged.children.firstIndex(where: { $0.attributes["key"] == child.attributes["key"] }) {
                    merged.children[index] = child
                } else {
                    merged.children.append(child)
                }
            }
        }
        return merged
    }
}

extension InterfaceNode {
    /// The ids of subviews or constraints that aren't installed on the device that Interface Builder shows. They
    /// are in the nib, but not in the view.
    func uninstalled(_ key: String) -> Set<String> {
        let standard = original.children.filter { $0.name == "variation" && $0.attributes["key"] == "default" }
        let shown = (try? InterfaceVariation.shown(of: original)) ?? []
        var ids: Set<String> = []
        for reference in (standard + shown).flatMap({ $0.child("mask", key: key)?.children ?? [] }) {
            guard let id = reference.attributes["reference"] else { continue }
            if reference.name == "exclude" { ids.insert(id) } else { ids.remove(id) }
        }
        return ids
    }
}
