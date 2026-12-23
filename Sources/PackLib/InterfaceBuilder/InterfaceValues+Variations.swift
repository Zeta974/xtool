import Foundation

/// What Interface Builder varies by size class: other values of attributes, and views and constraints that
/// are only installed for some of them.
extension InterfaceValues {
    /// A `<variation>` for some traits.
    private struct Variation {
        var element: Element
        /// The size classes it's for, by the names UIKit gives them.
        var traits: Values
    }

    private static let sizeClasses: [String: Int64] = ["compact": 1, "regular": 2]
    /// Attributes ibtool leaves out of variations.
    private static let ignored: Set<String> = ["key", "alpha", "text", "numberOfLines"]
    private static let varied: Set<String> = [
        "hidden", "axis", "spacing", "constant", "backgroundColor", "layoutMargins", "fontDescription",
    ]

    /// `_UITraitStorageList`: everything inside a top-level object that changes with the size classes.
    func traitStorages(of topLevel: InterfaceNode, nodes: [InterfaceNode]) throws -> Value? {
        var storages: [Value] = []
        var objects: [Object] = []
        for node in nodes {
            let own = try attributeStorages(node) + maskStorages(node)
            if !own.isEmpty { objects.append(node.object) }
            storages += own
            for constraint in node.constraints {
                let own = try constraintStorages(constraint)
                if !own.isEmpty { objects.append(constraint.object) }
                storages += own
            }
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

    private func variations(of element: Element) throws -> [Variation] {
        try element.children.filter { variation in
            variation.name == "variation" && variation.attributes["key"] != "default"
                && !(variation.children.isEmpty && Set(variation.attributes.keys).isSubset(of: Self.ignored))
        }.map { variation in
            var values: [String: Int64] = [:]
            for trait in (variation.attributes["key"] ?? "").split(separator: "-") {
                let parts = trait.split(separator: "=").map(String.init)
                guard parts.count == 2, let value = Self.sizeClasses[parts[1]], ["heightClass", "widthClass"].contains(parts[0]) else {
                    throw StoryboardError.unsupported("variations for traits (\(trait))")
                }
                values[parts[0]] = value
            }
            let traits: Values = [("widthClass", "Horizontal"), ("heightClass", "Vertical")].compactMap { name, axis in
                values[name].map { ("UITraitCollectionBuiltinTrait-_UITraitName\(axis)SizeClass", .integer($0)) }
            }
            return Variation(element: variation, traits: traits)
        }
    }

    /// Whether a variation is for the phone held upright that Interface Builder shows.
    private static func isShown(_ variation: Variation) -> Bool {
        variation.traits.allSatisfy { key, value in
            if case .integer(let sizeClass) = value { sizeClass == (key.contains("Horizontal") ? 1 : 2) } else { false }
        }
    }

    /// The margins ibtool stores in the view itself, from the variation that it shows.
    func shownMargins(_ node: InterfaceNode) throws -> Element? {
        try variations(of: node.element).last { Self.isShown($0) }?.element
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
        let variations = try variations(of: node.element)
        guard !variations.isEmpty else { return [] }
        for variation in variations {
            if Self.isShown(variation), variation.element.child("edgeInsets", key: "layoutMargins") == nil {
                throw StoryboardError.unsupported("variations for the size classes of the device in Interface Builder")
            }
            let names = Set(variation.element.attributes.keys).union(variation.element.children.compactMap { $0.attributes["key"] })
            if let name = names.subtracting(Self.ignored).subtracting(Self.varied).subtracting(["subviews", "constraints"]).min() {
                throw StoryboardError.unsupported("variations of \(name)")
            }
        }
        func storage(_ keyPath: String, _ value: (Element) throws -> Value?, default standard: Value) throws -> Value? {
            let variants = try variations.compactMap { variation in
                try value(variation.element).map { (variation.traits, $0) }
            }
            guard !variants.isEmpty else { return nil }
            return try self.storage(keyPath, of: node.object, variants, default: value(node.element) ?? standard)
        }
        let zero = factory.number(integer: 0)
        let axis = node.element.name == "stackView" ? ["horizontal": 0, "vertical": 1] as [String: Int64] : [:]
        return try [
            storage("axis", { $0.attributes["axis"].flatMap { axis[$0] }.map { factory.number(integer: $0) } }, default: zero),
            storage("backgroundColor", { element in
                try element.child("color", key: "backgroundColor").map { factory.color(try ColorValue($0, resources: resources)) }
            }, default: .nil),
            storage("font", { element in
                try element.child("fontDescription", key: "fontDescription").map { factory.font(try FontValue($0)) }
            }, default: factory.font(.labelFont)),
            storage("hidden", { $0.attributes["hidden"].map { factory.number(integer: $0 == "YES" ? 1 : 0) } }, default: zero),
            storage("layoutMargins", { element in
                guard let margins = element.child("edgeInsets", key: "layoutMargins")?.attributes else { return nil }
                return edgeInsets { margins[$0].flatMap(Double.init) ?? 0 }
            }, default: edgeInsets { _ in 0 }),
            storage("spacing", { $0.attributes["spacing"].flatMap(Double.init).map { factory.number($0) } }, default: zero),
        ].compactMap { $0 }
    }

    private func edgeInsets(_ side: (String) -> Double) -> Value {
        .object(Object("NSValue", [("NS.special", .integer(12))] + ["top", "left", "bottom", "right"].map {
            ("NS.edgeval.\($0)", .double(side($0)))
        }))
    }

    private func constraintStorages(_ constraint: Constraint) throws -> [Value] {
        let variations = try variations(of: constraint.element)
        guard !variations.isEmpty else { return [] }
        func constant(_ value: Double) -> Value {
            .object(Object("_NSLayoutConstraintConstant", [("UISymbolicConstant", .nil), ("UINumericConstant", .double(value))]))
        }
        let variants = try variations.map { variation in
            guard Set(variation.element.attributes.keys) == ["key", "constant"], !constraint.isSymbolic,
                  let value = variation.element.attributes["constant"].flatMap(Double.init)
            else { throw StoryboardError.unsupported("variations of constraints other than their constant") }
            return (variation.traits, value)
        }
        // Xcode lists it twice.
        return (0..<2).map { _ in
            storage(
                "encodedConstant", of: constraint.object, variants.map { ($0, constant($1)) }, default: constant(constraint.constant)
            )
        }
    }

    /// `_UIRelationshipTraitStorage`: the views or constraints that come and go.
    private func maskStorages(_ node: InterfaceNode) throws -> [Value] {
        let standard = node.element.children.first { $0.name == "variation" && $0.attributes["key"] == "default" }
        let variations = try variations(of: node.element)
        let candidates = [
            ("constraints", "traitStorageConstraints", node.constraints.map { ($0.id, $0.object) }),
            ("subviews", "traitStorageSubviews", node.subviews.map { ($0.id, $0.object) }),
        ]
        return candidates.compactMap { key, keyPath, objects in
            func references(_ element: Element?, _ name: String) -> [Object] {
                let ids = (element?.child("mask", key: key)?.children ?? [])
                    .filter { $0.name == name }.compactMap { $0.attributes["reference"] }
                return objects.filter { ids.contains($0.0) }.map(\.1)
            }
            let records = [Variation(element: standard ?? Element(name: "variation", attributes: [:], children: []), traits: [])]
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

extension InterfaceNode {
    /// The ids of subviews or constraints that aren't installed by default. They are in the nib, but not in the view.
    func uninstalled(_ key: String) -> Set<String> {
        let standard = element.children.first { $0.name == "variation" && $0.attributes["key"] == "default" }
        let mask = standard?.child("mask", key: key)?.children ?? []
        return Set(mask.filter { $0.name == "exclude" }.compactMap { $0.attributes["reference"] })
    }
}
