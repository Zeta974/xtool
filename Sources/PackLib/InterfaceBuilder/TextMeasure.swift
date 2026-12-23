/// How much room text takes, close to what UIKit's text layout finds with the system font.
///
/// The widths are Helvetica's: the system font isn't available here. Only the number of lines depends on them.
enum TextMeasure {
    /// The widths of the characters from space to ~, in thousandths of the font size.
    private static let widths: [Double] = [
        278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278,
        556, 556, 556, 556, 556, 556, 556, 556, 556, 556, 278, 278, 584, 584, 584, 556,
        1015, 667, 667, 722, 722, 667, 611, 778, 722, 278, 500, 667, 556, 833, 722, 778,
        667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 278, 278, 278, 469, 556,
        333, 556, 556, 500, 556, 556, 278, 556, 556, 222, 222, 500, 222, 833, 556, 556,
        556, 556, 333, 500, 278, 556, 500, 722, 500, 500, 500, 334, 260, 334, 584,
    ]

    /// The line heights of the text styles, by size.
    private static let styleHeights: [Double: Double] = [
        34: 41, 28: 34, 22: 28, 20: 25, 17: 22, 16: 21, 15: 20, 13: 18, 12: 16, 11: 13,
    ]

    static func lineHeight(of font: FontValue) -> Double {
        if case .textStyle = font.kind, let height = styleHeights[font.nominalSize] { return height }
        return font.nominalSize * 1.193359375
    }

    static func lineCount(of text: String, size: Double, width: Double) -> Int {
        text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { count, paragraph in
            var (lines, used) = (1, 0.0)
            for word in paragraph.split(separator: " ", omittingEmptySubsequences: false) {
                let length = self.width(of: word) * size
                // Spaces at the end of a line don't count.
                if used > 0, used + length > width { (lines, used) = (lines + 1, 0) }
                if length > width {
                    lines += Int(length / width)
                    used = length.truncatingRemainder(dividingBy: width)
                } else {
                    used += length
                }
                used += widths[0] / 1000 * size
            }
            return count + lines
        }
    }

    private static func width(of word: Substring) -> Double {
        word.unicodeScalars.reduce(0) { width, scalar in
            let index = Int(scalar.value) - 32
            // Beyond ASCII, letters are about as wide as an "n", and the characters of East Asia square.
            return width + (widths.indices.contains(index) ? widths[index] / 1000 : scalar.value < 0x1100 ? 0.556 : 1)
        }
    }
}
