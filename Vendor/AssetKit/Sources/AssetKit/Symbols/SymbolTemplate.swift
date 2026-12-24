import Foundation

/// The sizes and weights a symbol template can hold, with the numbers CoreUI uses in keys.
enum GlyphSize: UInt16, CaseIterable, Sendable {
    case small = 1, medium, large

    var letter: String { ["S", "M", "L"][Int(rawValue) - 1] }
}

enum GlyphWeight: UInt16, CaseIterable, Sendable {
    case ultralight = 1, thin, light, regular, medium, semibold, bold, heavy, black

    var name: String {
        ["Ultralight", "Thin", "Light", "Regular", "Medium", "Semibold", "Bold", "Heavy", "Black"][Int(rawValue) - 1]
    }
}

/// A custom SF Symbol, in the SVG template the SF Symbols app exports.
struct SymbolTemplate: Sendable {
    struct Problem: Error, CustomStringConvertible {
        var description: String
    }

    /// One "Regular-M" group, in the template's units (100 per point size), measured from
    /// the group's own origin.
    struct Glyph: Sendable {
        var weight: GlyphWeight
        var size: GlyphSize
        var elements: [Element]
        /// The guides around the group, seen from its origin.
        var leftMargin: Double
        var rightMargin: Double
        var baseline: Double
        /// How far the cap line is above the baseline.
        var capHeight: Double
        /// 1, except for the glyph interpolated at another size.
        var scale = 1.0
    }

    indirect enum Element: Sendable {
        case group(attributes: [String: String], transform: Transform, children: [Element])
        case shape(name: String, attributes: [String: String], path: SVGPathData?, transform: Transform)
    }

    var version: Double
    var glyphs: [Glyph]
    /// The rules of layer classes ("monochrome-0", "multicolor-0:tintColor", ...) by class name.
    var layerRules: [String: [String: String]]

    var hasHierarchicalLayers: Bool { layerRules.keys.contains { $0.hasPrefix("hierarchical-") } }
    var hasMulticolorLayers: Bool { layerRules.keys.contains { $0.hasPrefix("multicolor-") } }

    func glyph(_ weight: GlyphWeight, _ size: GlyphSize) -> Glyph? {
        glyphs.first { $0.weight == weight && $0.size == size }
    }

    /// A variable template: only the small Ultralight, Regular and Black, which iOS
    /// interpolates every other weight and size from.
    var isInterpolatable: Bool {
        glyph(.ultralight, .small) != nil && glyph(.regular, .small) != nil && glyph(.black, .small) != nil
            && glyph(.regular, .medium) == nil
    }

    // MARK: Reading

    init(data: Data) throws {
        guard let root = SVGNode.parse(data) else { throw Problem(description: "it isn't valid XML") }
        var byID: [String: SVGNode] = [:]
        var css = ""
        root.forEach { node in
            if let id = node.attributes["id"], byID[id] == nil { byID[id] = node }
            if node.name == "style" { css += node.text }
        }

        let versionText = byID["template-version"]?.text ?? ""
        version = versionText.range(of: "v.").flatMap { Double(versionText[$0.upperBound...].prefix { $0.isNumber || $0 == "." }) } ?? 1

        let rules = Self.rules(in: css)
        layerRules = rules.filter { Self.isLayerClass($0.key) }

        func guide(_ id: String, _ attribute: String) throws -> Double {
            guard let value = byID[id]?.attributes[attribute].flatMap(Double.init) else {
                throw Problem(description: "it has no '\(id)' guide")
            }
            return value
        }

        glyphs = []
        for weight in GlyphWeight.allCases {
            for size in GlyphSize.allCases {
                let id = "\(weight.name)-\(size.letter)"
                guard let group = byID[id] else { continue }
                let placement = try Self.transform(of: group)
                var elements = try group.children.compactMap { try Self.element($0, rules: rules) }
                let linear = Transform(a: placement.a, b: placement.b, c: placement.c, d: placement.d)
                if linear != Transform() {
                    let matrix = [linear.a, linear.b, linear.c, linear.d, 0, 0].map(svgNumber).joined(separator: " ")
                    elements = [.group(
                        attributes: ["transform": "matrix(\(matrix))"], transform: linear, children: elements
                    )]
                }
                let baseline = try guide("Baseline-\(size.letter)", "y1")
                glyphs.append(Glyph(
                    weight: weight,
                    size: size,
                    elements: elements,
                    leftMargin: try guide("left-margin-\(id)", "x1") - placement.tx,
                    rightMargin: try guide("right-margin-\(id)", "x1") - placement.tx,
                    baseline: baseline - placement.ty,
                    capHeight: baseline - (try guide("Capline-\(size.letter)", "y1"))
                ))
            }
        }
        // actool refuses such a template too.
        guard isInterpolatable || glyph(.regular, .medium) != nil else {
            throw Problem(description: "it must have a glyph for Regular weight Medium size")
        }
    }

    private static func isLayerClass(_ name: String) -> Bool {
        ["monochrome-", "multicolor-", "hierarchical-", "palette-"].contains { name.hasPrefix($0) }
    }

    private static func transform(of node: SVGNode) throws -> Transform {
        guard let text = node.attributes["transform"] else { return Transform() }
        guard let transform = Transform.parse(text) else {
            throw Problem(description: "its transform '\(text)' can't be read")
        }
        return transform
    }

    /// ".name {property:value;...}" rules. Later ones add to earlier ones of the same name.
    private static func rules(in css: String) -> [String: [String: String]] {
        var text = css
        while let open = text.range(of: "/*") {
            let end = text.range(of: "*/", range: open.upperBound..<text.endIndex)?.upperBound ?? text.endIndex
            text.removeSubrange(open.lowerBound..<end)
        }
        var out: [String: [String: String]] = [:]
        for block in text.split(separator: "}") {
            guard let brace = block.firstIndex(of: "{") else { continue }
            let properties = declarations(block[block.index(after: brace)...])
            for selector in block[..<brace].split(separator: ",") {
                let name = selector.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\", with: "")
                guard name.hasPrefix(".") else { continue }
                out[String(name.dropFirst()), default: [:]].merge(properties) { $1 }
            }
        }
        return out
    }

    private static func declarations(_ text: Substring) -> [String: String] {
        var out: [String: String] = [:]
        for declaration in text.split(separator: ";") {
            guard let colon = declaration.firstIndex(of: ":") else { continue }
            let name = declaration[..<colon].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = declaration[declaration.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, !value.isEmpty { out[name] = value }
        }
        return out
    }

    private static let shapeNames: Set<String> = [
        "path", "rect", "circle", "ellipse", "line", "polyline", "polygon",
    ]

    private static func element(_ node: SVGNode, rules: [String: [String: String]]) throws -> Element? {
        if ["title", "desc", "metadata"].contains(node.name) { return nil }
        guard node.name == "g" || shapeNames.contains(node.name) else {
            throw Problem(description: "it contains a <\(node.name)>, which xtool can't put in a symbol")
        }
        // Like actool: what classes say becomes attributes, and only layer classes also stay.
        var attributes = node.attributes
        attributes["id"] = nil
        attributes["class"] = nil
        let classes = (node.attributes["class"] ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
        for name in classes {
            attributes.merge((rules[name] ?? [:]).filter { !$0.key.hasPrefix("-") }) { $1 }
        }
        if let style = attributes.removeValue(forKey: "style") {
            attributes.merge(declarations(style[...])) { $1 }
        }
        let layers = classes.filter(isLayerClass)
        if !layers.isEmpty { attributes["class"] = layers.joined(separator: " ") }

        let transform = try transform(of: node)
        if node.name == "g" {
            return .group(
                attributes: attributes, transform: transform,
                children: try node.children.compactMap { try element($0, rules: rules) }
            )
        }
        var path: SVGPathData?
        if node.name == "path" {
            guard let data = SVGPathData(attributes.removeValue(forKey: "d") ?? "") else {
                throw Problem(description: "one of its paths can't be read")
            }
            path = data
        }
        return .shape(name: node.name, attributes: attributes, path: path, transform: transform)
    }

    // MARK: Interpolation

    /// Where Medium sits between Regular (0) and Black (1), how much larger the medium size
    /// is than the small one, and how far that moves it up. Read from actool's interpolated
    /// glyph (Xcode 26.6, SymbolProbe reference).
    private static let mediumWeight = 0.0758906
    private static let mediumScale = 1.276
    private static let mediumOffset = -1.652967

    /// The Medium weight, medium size glyph actool adds to a variable template.
    func interpolatedMedium() throws -> Glyph? {
        guard isInterpolatable, let regular = glyph(.regular, .small), let black = glyph(.black, .small) else { return nil }
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * Self.mediumWeight }
        var medium = regular
        medium.weight = .medium
        medium.size = .medium
        medium.scale = Self.mediumScale
        medium.leftMargin = mix(regular.leftMargin, black.leftMargin) * Self.mediumScale
        medium.rightMargin = mix(regular.rightMargin, black.rightMargin) * Self.mediumScale
        // actool measures from where the middle of the cap height moved to.
        let middle = regular.baseline - regular.capHeight / 2
        medium.baseline = regular.baseline + (middle * Self.mediumScale + Self.mediumOffset) - middle
        medium.elements = try Self.interpolate(regular.elements, black.elements)
        return medium
    }

    private static func interpolate(_ regular: [Element], _ black: [Element]) throws -> [Element] {
        let mismatch = Problem(description: "its Regular and Black glyphs have different paths, so it can't be interpolated")
        guard regular.count == black.count else { throw mismatch }
        return try zip(regular, black).map { a, b in
            guard case .shape(let name, var attributes, let from?, let transform) = a,
                  case .shape(_, _, let to?, let other) = b, transform == Transform(), other == transform else {
                throw Problem(description: "it's a variable template with something else than plain paths")
            }
            guard let path = from.interpolated(to: to, fraction: mediumWeight) else { throw mismatch }
            if let width = attributes["stroke-width"].flatMap(Double.init) {
                attributes["stroke-width"] = "\(width * mediumScale)"
            }
            return .shape(
                name: name, attributes: attributes,
                path: path.scaled(by: mediumScale, offset: mediumOffset), transform: transform
            )
        }
    }
}

// MARK: - Drawing

/// What to draw for a shape: its outline with every transform applied, and how.
struct SymbolDrawing: Sendable {
    struct Style: Sendable {
        var isFilled = true
        var evenOdd = false
        var isStroked = false
        var strokeWidth = 1.0

        /// The style of an element with these attributes in a parent with this style.
        func adding(_ attributes: [String: String]) -> Style {
            var out = self
            if let fill = attributes["fill"] { out.isFilled = fill != "none" }
            if let rule = attributes["fill-rule"] { out.evenOdd = rule == "evenodd" }
            if let stroke = attributes["stroke"] { out.isStroked = stroke != "none" }
            if let width = attributes["stroke-width"].flatMap(Double.init) { out.strokeWidth = width }
            return out
        }
    }

    var outline: Outline
    var style: Style
    /// The bounds the way actool takes them, with the outer half of a line around the shape.
    var bounds: Bounds?

    init(outline: Outline, isPolygon: Bool, transform: Transform, style: Style) {
        self.outline = outline.applying(transform)
        self.style = style
        guard style.isFilled || style.isStroked, var bounds = self.outline.bounds else { return }
        if isPolygon, let own = outline.bounds {
            // actool looks for a polygon's right and bottom edges from 0 up, so one that's
            // left of or above the origin gets bounds that reach it.
            bounds = bounds.union(transform(Point(x: max(0, own.maxX), y: max(0, own.maxY))))
        }
        self.bounds = style.isStroked ? bounds.outset(by: style.strokeWidth / 2) : bounds
    }
}

extension SymbolTemplate.Element {
    func drawings(in parent: Transform = Transform(), style: SymbolDrawing.Style = .init()) -> [SymbolDrawing] {
        switch self {
        case .group(let attributes, let transform, let children):
            let (place, style) = (parent.concat(transform), style.adding(attributes))
            return children.flatMap { $0.drawings(in: place, style: style) }
        case .shape(let name, let attributes, let path, let transform):
            let outline = path?.outline ?? Self.outline(of: name, attributes)
            return [SymbolDrawing(
                outline: outline, isPolygon: name == "polygon" || name == "polyline",
                transform: parent.concat(transform), style: style.adding(attributes)
            )]
        }
    }

    private static func outline(of name: String, _ attributes: [String: String]) -> Outline {
        func value(_ key: String) -> Double? { attributes[key].flatMap(Double.init) }
        var out = Outline()
        switch name {
        case "rect":
            let (x, y) = (value("x") ?? 0, value("y") ?? 0)
            let (w, h) = (value("width") ?? 0, value("height") ?? 0)
            guard w > 0, h > 0 else { return out }
            let rx = min(value("rx") ?? value("ry") ?? 0, w / 2), ry = min(value("ry") ?? value("rx") ?? 0, h / 2)
            let corners = [
                (Point(x: x + w - rx, y: y), Point(x: x + w, y: y + ry)),
                (Point(x: x + w, y: y + h - ry), Point(x: x + w - rx, y: y + h)),
                (Point(x: x + rx, y: y + h), Point(x: x, y: y + h - ry)),
                (Point(x: x, y: y + ry), Point(x: x + rx, y: y)),
            ]
            out.move(to: Point(x: x + rx, y: y))
            for (from, to) in corners {
                out.line(to: from)
                out.arc(from: from, radii: (rx, ry), rotation: 0, large: false, sweep: true, to: to)
            }
            out.close()
        case "circle", "ellipse":
            let (cx, cy) = (value("cx") ?? 0, value("cy") ?? 0)
            let (rx, ry) = (value("r") ?? value("rx") ?? 0, value("r") ?? value("ry") ?? 0)
            guard rx > 0, ry > 0 else { return out }
            let (right, left) = (Point(x: cx + rx, y: cy), Point(x: cx - rx, y: cy))
            out.move(to: right)
            out.arc(from: right, radii: (rx, ry), rotation: 0, large: false, sweep: true, to: left)
            out.arc(from: left, radii: (rx, ry), rotation: 0, large: false, sweep: true, to: right)
            out.close()
        case "polygon", "polyline":
            let numbers = svgNumbers((attributes["points"] ?? "")[...]) ?? []
            for i in stride(from: 0, to: numbers.count - 1, by: 2) {
                let p = Point(x: numbers[i], y: numbers[i + 1])
                if i == 0 { out.move(to: p) } else { out.line(to: p) }
            }
            if name == "polygon" { out.close() }
        default:
            out.move(to: Point(x: value("x1") ?? 0, y: value("y1") ?? 0))
            out.line(to: Point(x: value("x2") ?? 0, y: value("y2") ?? 0))
        }
        return out
    }

    /// The element as actool writes it: attributes in alphabetical order.
    func svg(scale: Double) -> String {
        func open(_ name: String, _ attributes: [String: String]) -> String {
            var out = "<" + name
            for (key, value) in attributes.sorted(by: { $0.key < $1.key }) {
                var text = value
                switch key {
                case "stroke-width": text = Double(value).map { svgNumber($0 * scale) } ?? value
                case "x", "y", "width", "height", "rx", "ry", "cx", "cy", "r", "x1", "x2", "y1", "y2":
                    text = Double(value).map(svgNumber) ?? value
                case "points": text = svgNumbers(value[...])?.map(svgNumber).joined(separator: " ") ?? value
                default: break
                }
                let escaped = text.replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\"", with: "&quot;")
                out += " \(key)=\"\(escaped)\""
            }
            return out
        }
        switch self {
        case .group(let attributes, _, let children):
            return open("g", attributes) + ">" + children.map { $0.svg(scale: scale) }.joined() + "</g>"
        case .shape(let name, var attributes, let path, _):
            if let path { attributes["d"] = path.text }
            return open(name, attributes) + "/>"
        }
    }
}
