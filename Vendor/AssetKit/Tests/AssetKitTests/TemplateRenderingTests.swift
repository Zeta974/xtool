import Foundation
import Testing
@testable import AssetKit

/// "Render As: Template Image" on an image set. actool (Xcode 26.6) writes the mode in
/// bits 3...5 of the CSI header's renditionFlags: 0x10 for a default image, 0x08 for a
/// template image. Without it, iOS draws a template image in its own colors instead of
/// tinting it with the foreground color.
@Suite("Template rendering")
struct TemplateRenderingTests {
    private func flags(intent: String?) throws -> UInt32 {
        let properties = intent.map { #", "properties": { "template-rendering-intent": "\#($0)" }"# } ?? ""
        let json = """
        { "images": [ { "filename": "a.png", "idiom": "universal" } ],
          "info": { "author": "xcode", "version": 1 }\(properties) }
        """
        let contents = try JSONDecoder().decode(ImageSetContents.self, from: Data(json.utf8))
        let body = BitmapBody(
            width: 1, height: 1, pixelsBGRA: [0, 0, 0, 255], colorSpaceID: 1, kind: .image, renditionName: "a.png"
        )
        let data = CSIWriter.bitmap(
            name: "A", body: body, scaleFactor: 100, templateMode: contents.templateRenderingMode
        )
        return data.subdata(in: 8..<12).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
    }

    @Test("Default image: automatic (0x10)")
    func automatic() throws {
        #expect(try flags(intent: nil) == 0x10)
    }

    @Test("Template image: template (0x08)")
    func template() throws {
        #expect(try flags(intent: "template") == 0x08)
    }

    @Test("Original image: no template mode bits")
    func original() throws {
        #expect(try flags(intent: "original") == 0x00)
    }
}
