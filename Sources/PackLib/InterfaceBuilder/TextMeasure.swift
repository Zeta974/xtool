import Foundation

/// How high text is, as UIKit lays it out in a text view.
///
/// The system font isn't available here, so this goes by what its characters measure in a simulator.
enum TextMeasure {
    struct Run {
        var text: String
        var font: FontValue
        var paragraph: Paragraph?
    }

    /// The distances of a paragraph style.
    struct Paragraph {
        var lineSpacing = 0.0
        var spacing = 0.0
        var spacingBefore = 0.0
        var headIndent = 0.0
        var firstLineHeadIndent = 0.0
        /// From the left edge, or from the right one if it isn't positive.
        var tailIndent = 0.0
        var minimumLineHeight = 0.0
        var maximumLineHeight = 0.0
        var lineHeightMultiple = 0.0

        func lineHeight(_ height: Double) -> Double {
            let height = max(height * (lineHeightMultiple == 0 ? 1 : lineHeightMultiple), minimumLineHeight)
            return maximumLineHeight == 0 ? height : min(height, maximumLineHeight)
        }

        func width(in width: Double, isFirst: Bool) -> Double {
            (tailIndent > 0 ? tailIndent : width + tailIndent) - (isFirst ? firstLineHeadIndent : headIndent)
        }
    }

    /// The line heights of the text styles, by size.
    private static let styleHeights: [Double: Double] = [
        34: 41, 28: 34, 22: 28, 20: 25, 17: 22, 16: 21, 15: 20, 13: 18, 12: 16, 11: 13,
    ]
    /// Those of other fonts with the space below, for a size of one.
    private static let familyHeights: [(prefix: String, height: Double)] = [
        ("HelveticaNeue", 1.193), ("Helvetica", 1.15), ("Arial", 1.14990), ("Georgia", 1.13623), ("Courier", 1),
        ("Menlo", 1.16406), ("AvenirNext", 1.366),
    ]

    /// Helvetica stands in for fonts the simulator doesn't have.
    private static func drawnName(_ font: FontValue) -> String { font.kind == .missing ? "Helvetica" : font.name }

    static func lineHeight(of font: FontValue) -> Double {
        if case .textStyle = font.kind, let height = styleHeights[font.nominalSize] { return height }
        let family = familyHeights.first { drawnName(font).hasPrefix($0.prefix) }
        return font.nominalSize * (family?.height ?? 1.193359375)
    }

    static func height(of runs: [Run], width: Double) -> Double {
        var characters: [(character: Character, font: FontValue)] = []
        var paragraphs: [Paragraph?] = []
        for run in runs {
            characters += run.text.map { ($0, run.font) }
            paragraphs += run.text.map { _ in run.paragraph }
        }
        var fonts: [FontValue: SystemFont] = [:]
        for run in runs where fonts[run.font] == nil { fonts[run.font] = SystemFont(run.font) }

        var height = 0.0
        var start = 0
        while start <= characters.count {
            let end = characters[start...].firstIndex { $0.character.isNewline } ?? characters.count
            var line = Line(text: characters[start..<end].map(\.character), widths: [])
            line.widths = (start..<end).map { index in
                let (character, font) = characters[index]
                let next = index + 1 < end && characters[index + 1].font == font ? characters[index + 1].character : nil
                return fonts[font]?.width(of: character, before: next) ?? 0
            }
            let style = (start < paragraphs.count ? paragraphs[start] : paragraphs.last ?? nil) ?? Paragraph()
            if start > 0 { height += style.spacingBefore }
            var first = start
            let widths = (first: style.width(in: width, isFirst: true), other: style.width(in: width, isFirst: false))
            for length in line.lengths(firstWidth: widths.first, width: widths.other) {
                // An empty line is as high as the text around it.
                let used = length > 0 ? characters[first..<first + length] : characters[max(first - 1, 0)..<max(first, 0)]
                let highest = (used.isEmpty ? runs.prefix(1).map(\.font) : used.map(\.font)).map(lineHeight).max() ?? 0
                height += style.lineHeight(highest) + (height > 0 ? style.lineSpacing : 0)
                first += length
            }
            if end < characters.count { height += style.spacing }
            start = end + 1
        }
        return height
    }

    /// A paragraph to break into lines.
    private struct Line {
        var text: [Character]
        /// How far each character moves the next one.
        var widths: [Double]

        /// The number of characters in each line. Spaces at the end of one don't count for its width.
        func lengths(firstWidth: Double, width otherWidth: Double) -> [Int] {
            guard !text.isEmpty else { return [0] }
            var lengths: [Int] = []
            var start = 0
            while start < text.count {
                let width = start == 0 ? firstWidth : otherWidth
                var (used, end) = (0.0, start)
                var opportunity: Int?
                while end < text.count {
                    if end > start, canBreak(before: end) { opportunity = end }
                    if text[end] != " ", used + widths[end] > width + 1e-6 { break }
                    used += widths[end]
                    end += 1
                }
                if end < text.count { end = opportunity ?? max(end, start + 1) }
                lengths.append(end - start)
                start = end
            }
            return lengths
        }

        private func canBreak(before index: Int) -> Bool {
            let (previous, next) = (text[index - 1], text[index])
            if " \u{a0}»:;!?,.)…".contains(next) { return false }
            switch previous {
            case " ":
                let last = text[..<index].last { $0 != " " }
                return last != "«" && last != "("
            case "-", "/", "?": return next.isLetter
            // Between the characters of East Asia.
            case let character: return character.isIdeograph || next.isIdeograph
            }
        }
    }

    /// The system font in a size and weight, or one of the other fonts that were measured. The system font stands in
    /// for the rest.
    private struct SystemFont {
        private let size: Double
        /// Where the weight is between regular (0) and semibold (1), or beyond.
        private let weight: Double
        /// Where the size is between the designs for 17 and 28 points.
        private let design: Double
        /// The space the size adds to every character.
        private let tracking: Double
        private let other: SystemFontMetrics.OtherFont?

        private static let weights: [(suffix: String, weight: Double)] = [
            ("-Ultralight", -0.953), ("-Thin", -0.74), ("-Light", -0.347), ("-Medium", 0.591), ("-Semibold", 1), ("-Bold", 1.45),
            ("-Heavy", 2.312), ("-Black", 3.009),
        ]
        private static let designs: [(size: Double, value: Double)] = [(17, 0), (19, 1 / 11), (24, 9 / 11), (28, 1)]
        private static let trackings: [(size: Double, value: Double)] = [
            (8, 104), (9, 90), (10, 76), (11, 64), (12, 52), (13, 40), (14, 30), (15, 20), (16, 12), (17, 0), (19, -3.27),
            (20, -12.89), (22, -14.18), (24, -7.45), (28, 0), (30, -1), (34, -5), (40, -9), (60, -19),
        ]
        private static let indices = Dictionary(uniqueKeysWithValues: SystemFontMetrics.characters.enumerated().map { ($1, $0) })
        private static let kerning = [SystemFontMetrics.regularKerning, SystemFontMetrics.semiboldKerning].map(kerningPairs)

        init(_ font: FontValue) {
            size = font.nominalSize
            weight = Self.weights.first { font.name.hasSuffix($0.suffix) }?.weight ?? 0
            design = Self.interpolate(Self.designs, at: size)
            tracking = Self.interpolate(Self.trackings, at: size)
            // The styles of a family have widths of their own, but are closer to it than to the system font.
            other = SystemFontMetrics.otherFonts.first { TextMeasure.drawnName(font).hasPrefix($0.family) }
        }

        func width(of character: Character, before next: Character?) -> Double {
            guard let scalar = character.unicodeScalars.first?.value else { return 0 }
            let units: Double
            if let other {
                let known = other.widths.isEmpty ? nil : Self.indices[scalar].map { other.widths[$0] }
                return Double(known ?? (character.isIdeograph ? 2048 : other.width)) / 2048 * size
            }
            if let index = Self.indices[scalar] {
                func width(_ small: [Int16], _ large: [Int16]) -> Double {
                    Double(small[index]) + Double(large[index] - small[index]) * design
                }
                let regular = width(SystemFontMetrics.regular17, SystemFontMetrics.regular28)
                let semibold = width(SystemFontMetrics.semibold17, SystemFontMetrics.semibold28)
                units = regular + (semibold - regular) * weight + tracking
            } else {
                // Other letters are about as wide as an "n", and the characters of East Asia square.
                units = character.isIdeograph ? 2048 : 1143
            }
            var kerning = 0.0
            if let next = next?.unicodeScalars.first?.value {
                kerning = Double(Self.kerning[weight > 0.7 ? 1 : 0][Pair(first: scalar, second: next)] ?? 0)
            }
            return (units + kerning) / 2048 * size
        }

        private static func interpolate(_ points: [(size: Double, value: Double)], at size: Double) -> Double {
            guard let after = points.firstIndex(where: { $0.size >= size }) else { return points.last?.value ?? 0 }
            guard after > 0 else { return points[0].value }
            let (low, high) = (points[after - 1], points[after])
            return low.value + (high.value - low.value) * (size - low.size) / (high.size - low.size)
        }

        private struct Pair: Hashable {
            var first: UInt32
            var second: UInt32
        }

        private static func kerningPairs(_ table: String) -> [Pair: Int] {
            var pairs: [Pair: Int] = [:]
            for line in table.split(separator: "\n") {
                let fields = line.split(separator: " ")
                for field in fields.dropFirst() {
                    let parts = field.split(separator: "=", maxSplits: 1)
                    guard parts.count == 2, let distance = Int(parts[0]) else { continue }
                    for first in fields[0].unicodeScalars {
                        for second in parts[1].unicodeScalars { pairs[Pair(first: first.value, second: second.value)] = distance }
                    }
                }
            }
            return pairs
        }
    }
}

private extension Character {
    /// Chinese, Japanese and Korean characters.
    var isIdeograph: Bool {
        guard let value = unicodeScalars.first?.value else { return false }
        return (0x1100...0x11ff).contains(value) || (0x2e80...0xd7ff).contains(value) || (0xf900...0xfaff).contains(value)
            || (0xff00...0xffef).contains(value) || (0x20000...0x3ffff).contains(value)
    }
}
