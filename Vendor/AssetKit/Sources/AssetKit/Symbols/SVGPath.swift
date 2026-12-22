import Foundation

struct Point: Sendable, Equatable {
    var x: Double
    var y: Double

    static func + (a: Point, b: Point) -> Point { Point(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: Point, b: Point) -> Point { Point(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: Point, k: Double) -> Point { Point(x: a.x * k, y: a.y * k) }
}

/// An SVG transform: x' = a·x + c·y + tx, y' = b·x + d·y + ty.
struct Transform: Sendable, Equatable {
    var a = 1.0, b = 0.0, c = 0.0, d = 1.0, tx = 0.0, ty = 0.0

    func callAsFunction(_ p: Point) -> Point {
        Point(x: a * p.x + c * p.y + tx, y: b * p.x + d * p.y + ty)
    }

    /// `inner` first, then this one, as nested SVG groups apply.
    func concat(_ inner: Transform) -> Transform {
        Transform(
            a: a * inner.a + c * inner.b, b: b * inner.a + d * inner.b,
            c: a * inner.c + c * inner.d, d: b * inner.c + d * inner.d,
            tx: a * inner.tx + c * inner.ty + tx, ty: b * inner.tx + d * inner.ty + ty
        )
    }

    /// Parses a `transform` attribute; nil when it isn't valid.
    static func parse(_ text: String) -> Transform? {
        var result = Transform()
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "(") {
            let name = rest[..<open].trimmingCharacters(in: CharacterSet(charactersIn: " ,\t\r\n"))
            guard let close = rest[open...].firstIndex(of: ")"),
                  let v = svgNumbers(rest[rest.index(after: open)..<close]),
                  let step = make(name, v) else { return nil }
            result = result.concat(step)
            rest = rest[rest.index(after: close)...]
        }
        return result
    }

    private static func make(_ name: String, _ v: [Double]) -> Transform? {
        switch (name, v.count) {
        case ("matrix", 6): return Transform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
        case ("translate", 1): return Transform(tx: v[0])
        case ("translate", 2): return Transform(tx: v[0], ty: v[1])
        case ("scale", 1): return Transform(a: v[0], d: v[0])
        case ("scale", 2): return Transform(a: v[0], d: v[1])
        case ("rotate", 1), ("rotate", 3):
            let angle = v[0] * .pi / 180
            let rotation = Transform(a: cos(angle), b: sin(angle), c: -sin(angle), d: cos(angle))
            guard v.count == 3 else { return rotation }
            return Transform(tx: v[1], ty: v[2]).concat(rotation).concat(Transform(tx: -v[1], ty: -v[2]))
        case ("skewX", 1): return Transform(c: tan(v[0] * .pi / 180))
        case ("skewY", 1): return Transform(b: tan(v[0] * .pi / 180))
        default: return nil
        }
    }
}

/// Path data kept command by command, the way actool writes it back.
struct SVGPathData: Sendable {
    struct Command: Sendable {
        var letter: Character
        var values: [Double]
    }

    var commands: [Command]

    private static let valueCounts: [Character: Int] = [
        "M": 2, "L": 2, "H": 1, "V": 1, "C": 6, "S": 4, "Q": 4, "T": 2, "A": 7, "Z": 0,
    ]

    init?(_ text: String) {
        commands = []
        var rest = Substring(text)
        while let letter = rest.first {
            if letter.isWhitespace || letter == "," { rest = rest.dropFirst(); continue }
            guard let count = Self.valueCounts[Character(letter.uppercased())] else { return nil }
            rest = rest.dropFirst()
            let end = rest.firstIndex { $0.isLetter && $0 != "e" && $0 != "E" } ?? rest.endIndex
            let flags = count == 7 ? [false, false, false, true, true, false, false] : [false]
            guard let values = svgNumbers(rest[..<end], flags: flags),
                  count == 0 ? values.isEmpty : !values.isEmpty && values.count % count == 0 else { return nil }
            commands.append(Command(letter: letter, values: values))
            rest = rest[end...]
        }
        guard commands.isEmpty || commands[0].letter.uppercased() == "M" else { return nil }
    }

    /// "M8-36.7295L54.98-36.7295Z": a space only where a minus sign doesn't separate already.
    var text: String {
        var out = ""
        for command in commands {
            out.append(command.letter)
            for (i, value) in command.values.enumerated() {
                let number = svgNumber(value)
                if i > 0, !number.hasPrefix("-") { out.append(" ") }
                out += number
            }
        }
        return out
    }

    /// Combines the same path at two weights; nil when their commands differ.
    func interpolated(to other: SVGPathData, fraction: Double) -> SVGPathData? {
        guard commands.count == other.commands.count else { return nil }
        var result = self
        for (i, (a, b)) in zip(commands, other.commands).enumerated() {
            guard a.letter == b.letter, a.values.count == b.values.count else { return nil }
            result.commands[i].values = zip(a.values, b.values).map { $0 + ($1 - $0) * fraction }
        }
        return result
    }

    /// Scales the path and moves it down by `offset`.
    func scaled(by factor: Double, offset: Double) -> SVGPathData {
        var result = self
        for i in commands.indices {
            let letter = commands[i].letter
            let absolute = letter.isUppercase
            let count = Self.valueCounts[Character(letter.uppercased())] ?? 0
            for j in commands[i].values.indices {
                let position = j % count
                switch letter.uppercased() {
                case "A" where (2...4).contains(position): continue
                case "A" where position < 2, "H": result.commands[i].values[j] *= factor
                default:
                    let isY = letter.uppercased() == "V" || (letter.uppercased() == "A" ? position == 6 : position % 2 == 1)
                    // The first point is absolute even in a relative "m".
                    let moves = isY && (absolute || (i == 0 && j < 2))
                    result.commands[i].values[j] = commands[i].values[j] * factor + (moves ? offset : 0)
                }
            }
        }
        return result
    }

    /// The path as lines and cubic curves.
    var outline: Outline {
        var out = Outline()
        var current = Point(x: 0, y: 0), start = current
        var lastCubic: Point?, lastQuad: Point?
        for command in commands {
            let letter = command.letter.uppercased()
            let origin = { command.letter.isUppercase ? Point(x: 0, y: 0) : current }
            guard letter != "Z" else {
                out.close()
                (current, lastCubic, lastQuad) = (start, nil, nil)
                continue
            }
            let v = command.values
            let count = Self.valueCounts[Character(letter)] ?? 1
            for i in stride(from: 0, to: v.count, by: count) {
                let base = origin()
                func point(_ k: Int) -> Point { Point(x: v[i + k], y: v[i + k + 1]) + base }
                var cubic: Point?, quad: Point?
                switch letter {
                case "M" where i == 0:
                    current = point(0)
                    start = current
                    out.move(to: current)
                case "M", "L":
                    current = point(0)
                    out.line(to: current)
                case "H":
                    current.x = v[i] + base.x
                    out.line(to: current)
                case "V":
                    current.y = v[i] + base.y
                    out.line(to: current)
                case "C":
                    (cubic, current) = (point(2), point(4))
                    out.curve(point(0), cubic!, current)
                case "S":
                    let first = lastCubic.map { current * 2 - $0 } ?? current
                    (cubic, current) = (point(0), point(2))
                    out.curve(first, cubic!, current)
                case "Q", "T":
                    let control = letter == "Q" ? point(0) : lastQuad.map { current * 2 - $0 } ?? current
                    let end = point(letter == "Q" ? 2 : 0)
                    out.curve(current + (control - current) * (2 / 3), end + (control - end) * (2 / 3), end)
                    (quad, current) = (control, end)
                default:
                    let end = point(5)
                    out.arc(from: current, radii: (v[i], v[i + 1]), rotation: v[i + 2],
                            large: v[i + 3] != 0, sweep: v[i + 4] != 0, to: end)
                    current = end
                }
                (lastCubic, lastQuad) = (cubic, quad)
            }
        }
        return out
    }
}

/// Closed contours made of lines and cubic curves.
struct Outline: Sendable {
    enum Segment: Sendable {
        case line(Point)
        case curve(Point, Point, Point)
    }

    struct Contour: Sendable {
        var start: Point
        var segments: [Segment] = []
        var isClosed = false
    }

    var contours: [Contour] = []
    private var reopen: Point?

    mutating func move(to p: Point) {
        contours.append(Contour(start: p))
        reopen = nil
    }

    mutating func line(to p: Point) { add(.line(p)) }
    mutating func curve(_ a: Point, _ b: Point, _ c: Point) { add(.curve(a, b, c)) }

    /// Drawing goes on from the contour's start after "Z" without a new "M".
    mutating func close() {
        reopen = contours.last?.start
        if !contours.isEmpty { contours[contours.count - 1].isClosed = true }
    }

    private mutating func add(_ segment: Segment) {
        if let start = reopen { move(to: start) }
        guard !contours.isEmpty else { return }
        contours[contours.count - 1].segments.append(segment)
    }

    /// An SVG elliptical arc, as curves of a quarter turn at most.
    mutating func arc(
        from p0: Point, radii: (Double, Double), rotation: Double, large: Bool, sweep: Bool, to p1: Point
    ) {
        var (rx, ry) = (abs(radii.0), abs(radii.1))
        guard p0 != p1 else { return }
        guard rx > 0, ry > 0 else { return line(to: p1) }
        let phi = rotation * .pi / 180
        let (cosPhi, sinPhi) = (cos(phi), sin(phi))
        let half = (p0 - p1) * 0.5
        let x = cosPhi * half.x + sinPhi * half.y, y = cosPhi * half.y - sinPhi * half.x
        let size = x * x / (rx * rx) + y * y / (ry * ry)
        if size > 1 {
            rx *= size.squareRoot()
            ry *= size.squareRoot()
        }
        let numerator = rx * rx * ry * ry - rx * rx * y * y - ry * ry * x * x
        let root = (max(0, numerator) / (rx * rx * y * y + ry * ry * x * x)).squareRoot() * (large == sweep ? -1 : 1)
        let cx = root * rx * y / ry, cy = -root * ry * x / rx
        let start = atan2((y - cy) / ry, (x - cx) / rx)
        var turn = atan2((-y - cy) / ry, (-x - cx) / rx) - start
        if sweep, turn < 0 { turn += 2 * .pi }
        if !sweep, turn > 0 { turn -= 2 * .pi }
        let middle = (p0 + p1) * 0.5
        let place = Transform(
            a: cosPhi * rx, b: sinPhi * rx, c: -sinPhi * ry, d: cosPhi * ry,
            tx: cosPhi * cx - sinPhi * cy + middle.x, ty: sinPhi * cx + cosPhi * cy + middle.y
        )
        let steps = max(1, Int((abs(turn) / (.pi / 2) - 1e-9).rounded(.up)))
        let step = turn / Double(steps), k = 4 / 3 * tan(step / 4)
        for i in 0..<steps {
            let a = start + step * Double(i), b = a + step
            curve(
                place(Point(x: cos(a) - k * sin(a), y: sin(a) + k * cos(a))),
                place(Point(x: cos(b) + k * sin(b), y: sin(b) - k * cos(b))),
                i == steps - 1 ? p1 : place(Point(x: cos(b), y: sin(b)))
            )
        }
    }

    func applying(_ transform: Transform) -> Outline {
        var out = self
        for i in contours.indices {
            out.contours[i].start = transform(contours[i].start)
            out.contours[i].segments = contours[i].segments.map {
                switch $0 {
                case .line(let p): .line(transform(p))
                case .curve(let a, let b, let c): .curve(transform(a), transform(b), transform(c))
                }
            }
        }
        return out
    }

    /// The bounds of the drawn contours, including the control points of curves (like
    /// actool); nil when there are none.
    var bounds: Bounds? {
        var bounds: Bounds?
        func add(_ p: Point) { bounds = bounds.map { $0.union(p) } ?? Bounds(minX: p.x, minY: p.y, maxX: p.x, maxY: p.y) }
        for contour in contours where !contour.segments.isEmpty {
            add(contour.start)
            for segment in contour.segments {
                switch segment {
                case .line(let p): add(p)
                case .curve(let a, let b, let c): [a, b, c].forEach(add)
                }
            }
        }
        return bounds
    }
}

struct Bounds: Sendable, Equatable {
    var minX: Double
    var minY: Double
    var maxX: Double
    var maxY: Double

    var width: Double { maxX - minX }
    var height: Double { maxY - minY }

    func outset(by distance: Double) -> Bounds {
        Bounds(minX: minX - distance, minY: minY - distance, maxX: maxX + distance, maxY: maxY + distance)
    }

    func union(_ p: Point) -> Bounds {
        Bounds(minX: min(minX, p.x), minY: min(minY, p.y), maxX: max(maxX, p.x), maxY: max(maxY, p.y))
    }

    func union(_ other: Bounds) -> Bounds {
        union(Point(x: other.minX, y: other.minY)).union(Point(x: other.maxX, y: other.maxY))
    }
}
