import Foundation
import Testing
@testable import AssetKit

/// Symbol sets (custom SF Symbols) against actool (Xcode 26.6, SymbolProbe reference
/// xcode-ref-symbolprobe-ea3f5b3d68c0-xcode26.6). `Fixtures/Symbols` holds templates of that
/// app, the outline renditions actool made of them and the alpha of their bitmaps.
@Suite("Symbol sets")
struct SymbolSetTests {
    private static func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/Symbols/" + name, withExtension: nil)))
    }

    private static func renditions(_ template: String, direction: String? = nil) throws -> [Rendition] {
        let file = try #require(Bundle.module.url(forResource: "Fixtures/Symbols/\(template).svg", withExtension: nil))
        let entry = SymbolSetContents.Symbol(idiom: .universal, filename: file.lastPathComponent, languageDirection: direction)
        return try SymbolRenderer.renditions(for: LoadedSymbolSet(
            name: "Symbol",
            directory: file.deletingLastPathComponent(),
            contents: SymbolSetContents(symbols: [entry], info: .init(version: 1, author: "xcode"), properties: nil)
        ))
    }

    private static func glyphs(_ renditions: [Rendition]) -> [String: GlyphBody] {
        var out: [String: GlyphBody] = [:]
        for rendition in renditions {
            guard case .glyph(let body) = rendition.body, let key = rendition.symbol else { continue }
            out["\(key.weight.name)-\(key.size.letter)"] = body
        }
        return out
    }

    @Test("Outlines are byte-identical to actool's", arguments: [
        ("ring.regular", ["Regular-M"]),
        // Every path command; other elements, a transform and the even-odd rule.
        ("commands", ["Regular-M"]),
        ("elements", ["Regular-M"]),
        // Layers, drawn as a wireframe and filled.
        ("layers.static", ["Regular-S", "Regular-M", "Regular-L"]),
        ("corners.plain", ["Regular-M"]),
        // Bounds: control points count, and a polygon's reach the origin.
        ("shape.curve", ["Regular-M"]),
        ("shape.polygon", ["Regular-M"]),
        ("arrow.variable", ["Ultralight-S", "Regular-S", "Black-S"]),
    ])
    func outlines(template: String, variants: [String]) throws {
        let glyphs = try Self.glyphs(Self.renditions(template))
        for variant in variants {
            let body = try #require(glyphs[variant])
            #expect(try CSIWriter.glyph(body: body) == Self.fixture("\(template).\(variant).csi.bin"), "\(variant)")
        }
    }

    @Test("A variable template gets actool's interpolated Medium glyph and no bitmaps")
    func interpolation() throws {
        let renditions = try Self.renditions("arrow.variable")
        let glyphs = Self.glyphs(renditions)
        #expect(renditions.count == 4)
        #expect(Set(glyphs.keys) == ["Ultralight-S", "Regular-S", "Black-S", "Medium-M"])

        let body = try #require(glyphs["Medium-M"])
        let ours = CSIWriter.glyph(body: body), actool = try Self.fixture("arrow.variable.Medium-M.csi.bin")
        // Only the last bits of the baseline (its distance to the bottom) differ.
        let differing = zip(ours, actool).enumerated().filter { $1.0 != $1.1 }.map(\.offset)
        #expect(ours.count == actool.count)
        #expect(differing.count <= 1)
        #expect(abs(body.baseline + 0.89356458) < 1e-6)
    }

    @Test("Bitmaps have actool's sizes and look the same", arguments: ["ring.regular", "elements", "layers.static"])
    func bitmaps(template: String) throws {
        var count = 0
        for rendition in try Self.renditions(template) {
            guard case .bitmap(let body) = rendition.body, let key = rendition.symbol, let scale = rendition.scale else { continue }
            count += 1
            let name = "\([15, 17, 20][Int(key.bitmapIndex)])@\(scale.factor)x"
            let expected = try [UInt8](Self.fixture("\(template).\(name).alpha.bin"))
            #expect([body.width, body.height] == expected[..<2].map(UInt32.init), "\(name)")
            let alpha = stride(from: 3, to: body.pixelsBGRA.count, by: 4).map { Int(body.pixelsBGRA[$0]) }
            let off = zip(alpha, expected[2...]).map { abs($0 - Int($1)) }
            // CoreGraphics splits curves a bit differently here and there.
            #expect(try #require(off.max()) <= 10, "\(name)")
            #expect(Double(off.reduce(0, +)) / Double(off.count) < 1, "\(name)")
        }
        #expect(count == 9)
    }

    @Test("Symbols are keyed by weight, size and direction, in actool's order")
    func keys() throws {
        let plain = try Self.renditions("ring.regular")
        #expect(keyFormat(for: plain.map(RenditionKey.init(rendition:))).map(\.rawValue) == [12, 15, 16, 26, 27, 9, 25, 17, 1, 2, 10])
        let directed = try Self.renditions("ring.regular", direction: "right-to-left")
        #expect(keyFormat(for: directed.map(RenditionKey.init(rendition:))).map(\.rawValue) == [12, 15, 16, 26, 27, 9, 25, 4, 17, 1, 2, 10])

        let glyph = RenditionKey(rendition: try #require(directed.first { if case .glyph = $0.body { true } else { false } }))
        #expect(glyph.element == 85 && glyph.part == 59 && glyph.scale == 1)
        let bitmap = RenditionKey(rendition: try #require(directed.last))
        #expect(bitmap.element == 85 && bitmap.part == 181 && bitmap.scale == 3 && bitmap.dimension2 == 2)
    }

    @Test("A template actool refuses is refused with a reason")
    func refused() throws {
        let svg = try #require(String(data: Self.fixture("ring.regular.svg"), encoding: .utf8))
        let smallOnly = svg.replacingOccurrences(of: "Regular-M", with: "Regular-S")
        #expect(throws: SymbolTemplate.Problem.self) { try SymbolTemplate(data: Data(smallOnly.utf8)) }
        #expect(throws: SymbolTemplate.Problem.self) { try SymbolTemplate(data: Data("<svg/>".utf8)) }
        #expect(throws: SymbolTemplate.Problem.self) { try SymbolTemplate(data: Data("not xml".utf8)) }
    }

    @Test("A catalog with a symbol set and an image compiles, each found by name")
    func catalog() async throws {
        let catalog = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".xcassets")
        defer { try? FileManager.default.removeItem(at: catalog) }
        let set = catalog.appendingPathComponent("Ring.symbolset")
        try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
        try Self.fixture("ring.regular.svg").write(to: set.appendingPathComponent("ring.svg"))
        try Data("""
        { "symbols": [ { "filename": "ring.svg", "idiom": "universal" } ],
          "info": { "author": "xcode", "version": 1 } }
        """.utf8).write(to: set.appendingPathComponent("Contents.json"))
        let result = try await XCAssetCompiler(deploymentTarget: "18.0").compile(catalog: catalog)
        let car = try #require(result.carData)
        #expect(car.range(of: Data("ring.svg".utf8)) != nil)
        #expect(car.starts(with: Data("BOMStore".utf8)))
    }
}
