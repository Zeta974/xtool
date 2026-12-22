import Foundation

/// Draws outlines as 8-bit coverage, the way CoreGraphics does for a symbol's bitmaps:
/// curves are halved until they're nearly flat, then each pixel gets the exact area the
/// polygon covers. Within 2 levels of actool's (Xcode 26.6, SymbolProbe reference).
struct CoverageRasterizer {
    let width: Int
    let height: Int
    /// How much of each pixel is covered, 0...1 (row by row, top first).
    private(set) var alpha: [Double]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        alpha = [Double](repeating: 0, count: width * height)
    }

    /// Paints a shape over what's there, in pixels from the top left corner.
    mutating func fill(_ outline: Outline, evenOdd: Bool) {
        paint(outline.contours.map(Self.flatten), evenOdd: evenOdd)
    }

    /// Paints a line of the given width along a shape's outline.
    mutating func stroke(_ outline: Outline, width: Double) {
        for contour in outline.contours {
            paint(Self.band(along: Self.flatten(contour), isClosed: contour.isClosed, width: width), evenOdd: false)
        }
    }

    private mutating func paint(_ polygons: [[Point]], evenOdd: Bool) {
        let coverage = Self.coverage(of: polygons, evenOdd: evenOdd, width: width, height: height)
        for i in alpha.indices {
            alpha[i] = 1 - (1 - alpha[i]) * (1 - coverage[i])
        }
    }

    // MARK: Curves

    private static func flatten(_ contour: Outline.Contour) -> [Point] {
        var points = [contour.start]
        for segment in contour.segments {
            switch segment {
            case .line(let p): points.append(p)
            case .curve(let a, let b, let c): split(points[points.count - 1], a, b, c, into: &points, depth: 0)
            }
        }
        return points
    }

    /// The bend (in pixels) below which CoreGraphics draws a curve as a line, found by
    /// comparing with actool's bitmaps.
    private static let flatness = 0.06

    private static func split(
        _ p0: Point, _ p1: Point, _ p2: Point, _ p3: Point, into points: inout [Point], depth: Int
    ) {
        func bend(_ a: Point, _ b: Point, _ c: Point) -> Double {
            max(abs(a.x - 2 * b.x + c.x), abs(a.y - 2 * b.y + c.y))
        }
        // An S-shaped curve can have a flat end, so its middle is always split once.
        let flat = min(bend(p0, p1, p2), bend(p1, p2, p3)) <= flatness
        if depth > 10 || (flat && (depth > 0 || max(bend(p0, p1, p2), bend(p1, p2, p3)) <= flatness)) {
            points.append(p3)
            return
        }
        let a = (p0 + p1) * 0.5, b = (p1 + p2) * 0.5, c = (p2 + p3) * 0.5
        let d = (a + b) * 0.5, e = (b + c) * 0.5, middle = (d + e) * 0.5
        split(p0, a, d, middle, into: &points, depth: depth + 1)
        split(middle, e, c, p3, into: &points, depth: depth + 1)
    }

    // MARK: Lines

    /// The area a line covers, with mitered corners and flat ends (SVG's defaults): two
    /// polygons around a closed contour, one for an open one.
    private static func band(along contour: [Point], isClosed: Bool, width: Double) -> [[Point]] {
        var points: [Point] = []
        for p in contour where p != points.last { points.append(p) }
        if isClosed, points.count > 1, points.first == points.last { points.removeLast() }
        guard points.count > 1 else { return [] }

        let count = points.count
        let normals = points.indices.map { i -> Point in
            let d = points[(i + 1) % count] - points[i], length = (d.x * d.x + d.y * d.y).squareRoot()
            return Point(x: -d.y / length, y: d.x / length)
        }
        func side(_ distance: Double) -> [Point] {
            points.indices.flatMap { i -> [Point] in
                let p = points[i]
                if !isClosed, i == 0 { return [p + normals[0] * distance] }
                let before = normals[(i + count - 1) % count]
                if !isClosed, i == count - 1 { return [p + before * distance] }
                let after = normals[i]
                // Twice the squared cosine of half the turn; SVG cuts off corners from a
                // miter 4 times as long as the line is wide.
                let turn = 1 + before.x * after.x + before.y * after.y
                guard turn > 2.0 / 16 else { return [p + before * distance, p + after * distance] }
                return [p + (before + after) * (distance / turn)]
            }
        }
        let left = side(width / 2), right = Array(side(-width / 2).reversed())
        return isClosed ? [left, right] : [left + right]
    }

    // MARK: Area

    private struct Edge {
        var top: Point
        var bottom: Point
        var winding: Int
        func x(at y: Double) -> Double {
            top.x + (y - top.y) * (bottom.x - top.x) / (bottom.y - top.y)
        }
    }

    /// Exact area per pixel. Each pixel row is cut into bands where no edges start, end or
    /// cross, so within a band the filled spans are trapezoids.
    private static func coverage(of polygons: [[Point]], evenOdd: Bool, width: Int, height: Int) -> [Double] {
        var edges: [Edge] = []
        for polygon in polygons {
            for (i, a) in polygon.enumerated() {
                let b = polygon[(i + 1) % polygon.count]
                if a.y < b.y { edges.append(Edge(top: a, bottom: b, winding: 1)) }
                if a.y > b.y { edges.append(Edge(top: b, bottom: a, winding: -1)) }
            }
        }
        var out = [Double](repeating: 0, count: width * height)
        for row in 0..<height {
            let (top, bottom) = (Double(row), Double(row + 1))
            let active = edges.filter { $0.top.y < bottom && $0.bottom.y > top }
            guard !active.isEmpty else { continue }
            var cuts: Set<Double> = [top, bottom]
            for (i, edge) in active.enumerated() {
                for y in [edge.top.y, edge.bottom.y] where y > top && y < bottom { cuts.insert(y) }
                for other in active[(i + 1)...] {
                    let from = max(top, edge.top.y, other.top.y), to = min(bottom, edge.bottom.y, other.bottom.y)
                    guard from < to else { continue }
                    let before = edge.x(at: from) - other.x(at: from), after = edge.x(at: to) - other.x(at: to)
                    if before * after < 0 { cuts.insert(from + (to - from) * before / (before - after)) }
                }
            }
            let ys = cuts.sorted()
            out.withUnsafeMutableBufferPointer { buffer in
                let line = UnsafeMutableBufferPointer(rebasing: buffer[(row * width)..<((row + 1) * width)])
                for (y0, y1) in zip(ys, ys.dropFirst()) {
                    fillBand(active, from: y0, to: y1, evenOdd: evenOdd, line: line)
                }
            }
        }
        return out.map { min(max($0, 0), 1) }
    }

    private static func fillBand(
        _ edges: [Edge], from y0: Double, to y1: Double, evenOdd: Bool, line: UnsafeMutableBufferPointer<Double>
    ) {
        let middle = (y0 + y1) / 2
        let crossing = edges.filter { $0.top.y <= y0 && $0.bottom.y >= y1 }
            .map { (x: $0.x(at: middle), edge: $0) }
            .sorted { $0.x < $1.x }
        var winding = 0
        for item in crossing {
            let wasInside = evenOdd ? winding % 2 != 0 : winding != 0
            winding += item.edge.winding
            let isInside = evenOdd ? winding % 2 != 0 : winding != 0
            // Everything right of the edge gets covered (or uncovered).
            guard wasInside != isInside else { continue }
            let (a, b) = (item.edge.x(at: y0), item.edge.x(at: y1))
            addRight(of: min(a, b), max(a, b), area: (isInside ? 1 : -1) * (y1 - y0), line: line)
        }
    }

    /// Adds `area` to the part of the row right of an edge going from x `low` to `high`.
    private static func addRight(
        of low: Double, _ high: Double, area: Double, line: UnsafeMutableBufferPointer<Double>
    ) {
        // The covered length left of x, averaged over the band's height.
        func covered(_ x: Double) -> Double {
            if x <= low { return 0 }
            if x >= high { return x - (low + high) / 2 }
            return (x - low) * (x - low) / (2 * (high - low))
        }
        let first = max(0, Int(low.rounded(.down)))
        guard first < line.count else { return }
        var previous = covered(Double(first))
        for x in first..<line.count {
            let next = covered(Double(x + 1))
            line[x] += area * (next - previous)
            previous = next
        }
    }
}
