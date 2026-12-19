import Foundation
import Testing
@testable import AssetKit

/// Data sets (NSDataAsset) byte for byte against actool (Xcode 26.6, AssetKindsProbe
/// reference xcode-ref-assetkindsprobe-67778ebe74f8-xcode26.6).
@Suite("Data sets")
struct DataSetTests {
    static let cases: [(filename: String, typeIdentifier: String?, content: String, header: String, name: String, rest: String)] = [
        (
            filename: "any.txt",
            typeIdentifier: nil,
            content: "universal\n",
            header: "495354430100000000000000000000000000000064000000415441440000000000000000e8030000",
            name: "any.txt",
            rest: "1c000000010000000000000016000000ec03000008000000000000000000803fee030000040000000100000044574152000000000a000000756e6976657273616c0a"
        ),
        (
            filename: "hello.txt",
            typeIdentifier: "public.plain-text",
            content: "Bonjour été\n",
            header: "495354430100000000000000000000000000000064000000415441440000000000000000e8030000",
            name: "CoreStructuredImage",
            rest: "3e00000001000000000000001a000000ec03000008000000000000000000803fed0300001a00000012000000000000007075626c69632e706c61696e2d7465787400ee030000040000000100000044574152000000000e000000426f6e6a6f757220c3a974c3a90a"
        ),
    ]

    @Test("Data set renditions match actool", arguments: cases.indices)
    func matchesActool(index: Int) {
        let item = Self.cases[index]
        let body = DataBody(data: Data(item.content.utf8), typeIdentifier: item.typeIdentifier, filename: item.filename)
        var name = Data(item.name.utf8)
        name.append(Data(count: 128 - name.count))
        let expected = hex(item.header) + name + hex(item.rest)
        #expect(CSIWriter.data(body: body) == expected)
    }

    @Test("Data sets are loaded and keyed like images at scale 1")
    func loadsDataSets() async throws {
        let catalog = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".xcassets")
        let set = catalog.appendingPathComponent("Config.dataset")
        try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: set.appendingPathComponent("config.json"))
        try Data("""
        { "data": [ { "filename": "config.json", "idiom": "universal", "universal-type-identifier": "public.json" } ],
          "info": { "author": "xcode", "version": 1 } }
        """.utf8).write(to: set.appendingPathComponent("Contents.json"))
        defer { try? FileManager.default.removeItem(at: catalog) }
        let loaded = try await CatalogLoader().load(catalog: catalog)
        let renditions = try DataRenderer.renditions(for: try #require(loaded.dataSets.first))
        #expect(renditions.count == 1)
        let key = RenditionKey(rendition: renditions[0])
        #expect(key.element == 85 && key.part == 181 && key.scale == 1)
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
