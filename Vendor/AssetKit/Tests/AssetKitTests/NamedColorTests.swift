import Foundation
import Testing
@testable import AssetKit

/// Named colors byte for byte against actool (Xcode 26.6, ColorProbe reference
/// xcode-ref-colorprobe-d99f5c54dfb2-xcode26.6): CSI header, TVL and COLR body,
/// including colors that point at a system color.
@Suite("Named colors")
struct NamedColorTests {
    /// `header` is the CSI header up to the 128-byte name field, `rest` everything
    /// after it (TVL lengths, TVL, COLR body).
    static let cases: [(name: String, color: String, header: String, rest: String)] = [
        (
            name: "SystemReference",
            color: #"{ "platform": "ios", "reference": "systemTealColor" }"#,
            header: "495354430100000000000000000000000000000000000000000000000000000000000000f1030000",
            rest: "1c00000001000000000000004b000000ec030000080000000000000000000000ee0300000400000001000000524c4f43010000000101000004000000000000000000000000000040e17ae83f00000000ac1cea3f000000000000f03f524c4f43010000000f00000073797374656d5465616c436f6c6f72"
        ),
        (
            name: "SystemLabelReference",
            color: #"{ "platform": "ios", "reference": "labelColor" }"#,
            header: "495354430100000000000000000000000000000000000000000000000000000000000000f1030000",
            rest: "1c000000010000000000000036000000ec030000080000000000000000000000ee0300000400000001000000524c4f430100000002010000020000000000000000000000000000000000f03f524c4f43010000000a0000006c6162656c436f6c6f72"
        ),
        (
            name: "AccentColor",
            color: #"{ "color-space": "srgb", "components": { "alpha": "1.000", "blue": "0.100", "green": "0.300", "red": "0.900" } }"#,
            header: "495354430100000000000000000000000000000000000000000000000000000000000000f1030000",
            rest: "1c000000010000000000000030000000ec030000080000000000000000000000ee0300000400000001000000524c4f43010000000100000004000000000000c0ccccec3f000000403333d33f000000a09999b93f000000000000f03f"
        ),
        (
            name: "SRGBInt",
            color: #"{ "color-space": "srgb", "components": { "alpha": "1.000", "blue": "204", "green": "102", "red": "51" } }"#,
            header: "495354430100000000000000000000000000000000000000000000000000000000000000f1030000",
            rest: "1c000000010000000000000030000000ec030000080000000000000000000000ee0300000400000001000000524c4f430100000001000000040000009a9999999999c93f9a9999999999d93f9a9999999999e93f000000000000f03f"
        ),
    ]

    @Test("Named colors match actool", arguments: cases.indices)
    func matchesActool(index: Int) throws {
        let item = Self.cases[index]
        let color = try JSONDecoder().decode(ColorSetContents.Color.self, from: Data(item.color.utf8))
        let data = CSIWriter.color(name: item.name, body: try color.body())
        var name = Data(item.name.utf8)
        name.append(Data(count: 128 - name.count))
        let expected = hex(item.header) + name + hex(item.rest)
        #expect(data.map { String(format: "%02x", $0) }.joined() == expected.map { String(format: "%02x", $0) }.joined())
    }

    @Test("A color set naming a system color for iOS and macOS keeps only iOS's")
    func platformFilter() throws {
        let json = """
        { "colors": [
            { "color": { "platform": "ios", "reference": "systemTealColor" }, "idiom": "universal" },
            { "color": { "platform": "osx", "reference": "controlAccentColor" }, "idiom": "universal" }
          ], "info": { "author": "xcode", "version": 1 } }
        """
        let contents = try JSONDecoder().decode(ColorSetContents.self, from: Data(json.utf8))
        let set = LoadedColorSet(name: "Teal", directory: URL(fileURLWithPath: "/tmp"), contents: contents)
        let renditions = try ColorRenderer.renditions(for: set)
        #expect(renditions.count == 1)
        guard case .color(let body) = renditions.first?.body else {
            Issue.record("expected a color rendition")
            return
        }
        #expect(body.systemColorName == "systemTealColor")
    }

    private func hex(_ s: String) -> Data {
        var out = Data()
        var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            out.append(UInt8(s[i..<j], radix: 16)!)
            i = j
        }
        return out
    }
}
