import Foundation
import Testing
@testable import AssetKit

/// PDF images against actool (Xcode 26.6, AssetKindsProbe reference
/// xcode-ref-assetkindsprobe-67778ebe74f8-xcode26.6): the PDF as a vector
/// rendition plus 1x/2x/3x bitmaps, flagged and keyed by "Preserve Vector Data".
@Suite("PDF images")
struct PDFImageTests {
    static let pdf = Data("""
    %PDF-1.4
    1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
    2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
    3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 20 10] /Contents 4 0 R /Resources << >> >> endobj
    4 0 obj << /Length 25 >> stream
    1 0 0 rg 0 0 10 10 re f
    endstream endobj
    %%EOF
    """.utf8)

    private func renditions(properties: String?) throws -> [Rendition] {
        let catalog = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let set = catalog.appendingPathComponent("Shape.imageset")
        try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: catalog) }
        try Self.pdf.write(to: set.appendingPathComponent("shape.pdf"))
        let json = """
        { "images": [ { "filename": "shape.pdf", "idiom": "universal" } ],
          "info": { "author": "xcode", "version": 1 }\(properties.map { #", "properties": { \#($0) }"# } ?? "") }
        """
        let contents = try JSONDecoder().decode(ImageSetContents.self, from: Data(json.utf8))
        let loaded = LoadedImageSet(name: "Shape", directory: set, contents: contents)
        let stub = StubSVGRasterizer()
        let out = try ImageRenderer.renditions(for: loaded, svgRasterizer: stub, pdfRasterizer: stub)
        #expect(stub.callsRecorded.map { [$0.width, $0.height] } == [[20, 10], [40, 20], [60, 30]])
        return out
    }

    private func flags(_ data: Data) -> UInt32 {
        data.subdata(in: 8..<12).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
    }

    private func csi(_ rendition: Rendition) -> Data {
        switch rendition.body {
        case .bitmap(let body):
            return CSIWriter.bitmap(
                name: rendition.name, body: body,
                scaleFactor: UInt32(rendition.scale?.factor ?? 1) * 100, templateMode: rendition.templateMode
            )
        case .preservedSource(let body):
            return CSIWriter.preservedSource(body: body, scaleFactor: 0, templateMode: rendition.templateMode)
        default:
            Issue.record("unexpected body")
            return Data()
        }
    }

    @Test("PDF source: layout 9, 'PDF ', flags 0x04, stored uncompressed")
    func sourceRendition() throws {
        let out = try renditions(properties: nil)
        let data = csi(out[0])
        var expected = hex("49535443010000000400000000000000000000000000000020464450000000000000000009000000")
        var name = Data("shape.pdf".utf8)
        name.append(Data(count: 128 - name.count))
        expected += name
        expected += hex("1c000000010000000000000000000000ec03000008000000000000000000803fee0300000400000001000000")
        // Body length, then DWAR, flags 0, the PDF's length and bytes.
        let bodyLength = UInt32(12 + Self.pdf.count)
        expected.replaceSubrange(180..<184, with: withUnsafeBytes(of: bodyLength.littleEndian) { Data($0) })
        expected += Data("DWAR".utf8) + Data(count: 4)
        expected += withUnsafeBytes(of: UInt32(Self.pdf.count).littleEndian) { Data($0) } + Self.pdf
        #expect(data == expected)
    }

    @Test("Default PDF: source at part 181 scale 0, bitmaps flagged 0x14")
    func raster() throws {
        let out = try renditions(properties: nil)
        #expect(out.count == 4)
        let key = RenditionKey(rendition: out[0])
        #expect(key.part == 181 && key.scale == 0)
        #expect(out.dropFirst().map { flags(csi($0)) } == [0x14, 0x14, 0x14])
        #expect(out.dropFirst().map { RenditionKey(rendition: $0).scale } == [1, 2, 3])
    }

    @Test("Preserve Vector Data: source at part 42 scale 1, bitmaps flagged 0x114")
    func preserved() throws {
        let out = try renditions(properties: #""preserves-vector-representation": true"#)
        let key = RenditionKey(rendition: out[0])
        #expect(key.part == 42 && key.scale == 1)
        #expect(flags(csi(out[0])) == 0x04)
        #expect(out.dropFirst().map { flags(csi($0)) } == [0x114, 0x114, 0x114])
    }

    @Test("Template PDF: bitmaps flagged 0x0c, the source keeps 0x04")
    func template() throws {
        let out = try renditions(properties: #""template-rendering-intent": "template""#)
        #expect(flags(csi(out[0])) == 0x04)
        #expect(out.dropFirst().map { flags(csi($0)) } == [0x0c, 0x0c, 0x0c])
    }

    @Test("Page size: CropBox wins over MediaBox")
    func pageSize() {
        let page = PDFSource.PageSize.read(Data("<< /MediaBox [0 0 612 792] /CropBox [ 10 20 30.5 45 ] >>".utf8))
        #expect(page?.width == 20.5 && page?.height == 25)
        #expect(PDFSource.PageSize.read(Data("%PDF-1.7 no box".utf8)) == nil)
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
