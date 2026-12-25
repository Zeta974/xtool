import Foundation
import Testing
@testable import AssetKit

/// Photos against what Xcode 26.6 made of the same files (PhotoProbe fixture). For each file in
/// `Fixtures/Photos`, `.csi` is Xcode's rendition of it, `.bitmap.csi` that of the bitmap next
/// to it, and `.yuv` the picture as an HEVC decoder gives it.
@Suite("Photos match Xcode's")
struct PhotoTests {
    private struct SavedPlanes: HEVCDecoder {
        var planes: Data
        func decode(stream: Data) throws -> Data { planes }
    }

    private func load(_ name: String) throws -> Data {
        let folder = try #require(Bundle.module.url(forResource: "Photos", withExtension: nil, subdirectory: "Fixtures"))
        return try Data(contentsOf: folder.appendingPathComponent(name))
    }

    private func context(_ name: String) -> JPEGSource.Context {
        .init(assetName: "Photo", idiom: .universal, scale: nil, appearance: 0, filename: name)
    }

    private func encode(_ rendition: Rendition) -> Data {
        switch rendition.body {
        case .bitmap(let body): CSIWriter.bitmap(name: rendition.name, body: body, scaleFactor: 100)
        case .preservedSource(let body): CSIWriter.preservedSource(body: body, scaleFactor: 100)
        default: Data()
        }
    }

    @Test("HEIC: turned and mirrored, Display P3, cropped to an odd size", arguments: ["heic5.heic", "p3.heic", "size-31x31.heic"])
    func heic(name: String) throws {
        let decoder = SavedPlanes(planes: try load(name + ".yuv"))
        let renditions = try HEICSource.renditions(bytes: load(name), context: context(name), decoder: decoder)
        try #require(renditions.count == 2)
        #expect(encode(renditions[0]) == (try load(name + ".bitmap.csi")))
        #expect(encode(renditions[1]) == (try load(name + ".csi")))
        #expect(renditions.map { RenditionKey(rendition: $0).deploymentTarget } == [0, 2])
    }

    @Test("HEIC made of tiles, without a decoder")
    func tiles() throws {
        let renditions = try HEICSource.renditions(bytes: load("grid.heic"), context: context("grid.heic"), decoder: nil)
        try #require(renditions.count == 1)
        #expect(encode(renditions[0]) == (try load("grid.heic.csi")))
    }

    @Test("The decoder gives the values the bitmaps are made from", .enabled(if: defaultHEVCDecoder() != nil))
    func decoder() throws {
        let file = try HEIFFile(load("p3.heic"))
        let stream = try HEVCStream(file.pictures)
        #expect(stream.color == nil || stream.color?.isFullRange == true)
        #expect(try defaultHEVCDecoder()?.decode(stream: stream.data) == load("p3.heic.yuv"))
    }

    @Test("Damaged HEIC files give an error")
    func damaged() throws {
        let data = try load("grid.heic")
        for length in stride(from: 0, to: 1300, by: 7) {
            #expect(throws: (any Error).self) { try HEIFFile(data.prefix(length)) }
        }
        // Whatever comes out, nothing may crash.
        for index in stride(from: 0, to: 1300, by: 3) {
            var bytes = [UInt8](data)
            bytes[index] ^= 0xFF
            _ = try? HEICSource.renditions(bytes: Data(bytes), context: context("grid.heic"), decoder: SavedPlanes(planes: Data()))
        }
    }

    @Test("JPEG and PNG with an EXIF orientation")
    func orientation() throws {
        let photo = try JPEGSource.renditions(bytes: load("jpeg6.jpg"), context: context("jpeg6.jpg"))
        #expect(encode(photo[0]) == (try load("jpeg6.jpg.csi")))
        let image = try PNGSource.renditions(bytes: load("png6.png"), context: .init(
            assetName: "Photo", idiom: .universal, scale: nil, appearance: 0, filename: "png6.png", kind: .image
        ))
        #expect(encode(image[0]) == (try load("png6.png.csi")))
    }

    @Test("Resizable photos: the slices are in the metadata, the file has the whole photo")
    func slices() throws {
        var context = context("jpeg6.jpg")
        context.resizing = try JSONDecoder().decode(ImageSetContents.Resizing.self, from: Data("""
        {"mode": "9-part", "cap-insets": {"top": 8, "left": 12, "bottom": 16, "right": 20},
         "center": {"mode": "tile", "width": 10, "height": 6}}
        """.utf8))
        let rendition = try JPEGSource.renditions(bytes: load("jpeg6.jpg"), context: context)[0]
        guard case .preservedSource(let body) = rendition.body, case .jpeg(let photo) = body.format else {
            Issue.record("not a JPEG")
            return
        }
        #expect((photo.width, photo.height) == (42, 30))
        #expect(photo.layout == 30)
        #expect(photo.slicing?.rects.count == 9)
        #expect(body.sourceData == (try load("jpeg6.jpg")))
    }

    @Test("Limited range and BT.709 colors", arguments: [
        (1, true, [65, 228, 165], [124, 29, 251]),
        (1, false, [130, 156, 121], [120, 131, 192]),
        (6, false, [146, 85, 76], [68, 211, 65]),
        (9, false, [207, 54, 120], [209, 242, 64]),
    ] as [(Int, Bool, [Int], [UInt8])])
    func colors(matrix: Int, isFullRange: Bool, coded: [Int], rgb: [UInt8]) {
        let converter = YCbCrConverter(matrixCoefficients: matrix, isFullRange: isFullRange, bitDepth: 8, isCoarse: true)
        let result = converter.convert(coded[0], coded[1], coded[2])
        #expect([result.0, result.1, result.2] == rgb)
    }
}
