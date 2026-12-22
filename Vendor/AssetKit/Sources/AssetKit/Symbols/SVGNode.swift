import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// An SVG element, as read from a symbol template.
struct SVGNode: Sendable {
    var name: String
    var attributes: [String: String]
    var children: [SVGNode] = []
    var text = ""

    /// Every element in document order, this one included.
    func forEach(_ body: (SVGNode) -> Void) {
        body(self)
        for child in children { child.forEach(body) }
    }

    static func parse(_ data: Data) -> SVGNode? {
        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        guard parser.parse() else { return nil }
        return builder.root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: SVGNode?
        private var open: [SVGNode] = []

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName: String?,
            attributes: [String: String]
        ) {
            open.append(SVGNode(name: elementName, attributes: attributes))
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard !open.isEmpty else { return }
            open[open.count - 1].text += string
        }

        func parser(_ parser: XMLParser, foundCDATA block: Data) {
            guard !open.isEmpty else { return }
            open[open.count - 1].text += String(decoding: block, as: UTF8.self)
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName: String?
        ) {
            guard let node = open.popLast() else { return }
            if open.isEmpty {
                root = node
            } else {
                open[open.count - 1].children.append(node)
            }
        }
    }
}

/// Numbers as actool writes them in the SVG it stores: six significant digits.
func svgNumber(_ value: Double) -> String {
    String(format: "%.6g", value)
}

/// Splits an SVG number list ("8-36.7295 .5.25") into numbers. `flags` gives the positions
/// (in each group of `flags.count`) of single-digit arc flags, which can be written with
/// nothing after them.
func svgNumbers(_ text: Substring, flags: [Bool] = [false]) -> [Double]? {
    var numbers: [Double] = []
    let characters = Array(text.utf8)
    var i = 0
    func isDigit(_ index: Int) -> Bool { index < characters.count && (48...57).contains(characters[index]) }
    while true {
        while i < characters.count, [0x20, 0x09, 0x0A, 0x0D, 0x2C].contains(characters[i]) { i += 1 }
        guard i < characters.count else { return numbers }
        let start = i
        if flags[numbers.count % flags.count] {
            guard characters[i] == 48 || characters[i] == 49 else { return nil }
            i += 1
        } else {
            if characters[i] == 0x2B || characters[i] == 0x2D { i += 1 }
            while isDigit(i) { i += 1 }
            if i < characters.count, characters[i] == 0x2E { i += 1 }
            while isDigit(i) { i += 1 }
            if i < characters.count, characters[i] == 0x65 || characters[i] == 0x45 {
                let signed = i + 1 < characters.count && (characters[i + 1] == 0x2B || characters[i + 1] == 0x2D)
                if isDigit(i + (signed ? 2 : 1)) {
                    i += signed ? 2 : 1
                    while isDigit(i) { i += 1 }
                }
            }
        }
        guard let value = Double(String(decoding: characters[start..<i], as: UTF8.self)) else { return nil }
        numbers.append(value)
    }
}
