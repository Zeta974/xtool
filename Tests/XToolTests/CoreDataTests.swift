import Foundation
import Testing
@testable import PackLib

private let probeModel = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/CoreDataProbe/Probe/Model.xcdatamodeld")

@Test func coreDataModelBundleFindsVersions() throws {
    let bundle = try CoreDataModelBundle(url: probeModel)
    #expect(bundle.name == "Model")
    #expect(bundle.versions == ["Model", "Model 2"])
    #expect(bundle.currentVersion == "Model 2")
}

@Test func coreDataModelReadsEntities() throws {
    let model = try CoreDataModelBundle(url: probeModel).model("Model 2")
    #expect(model.entities.map(\.name) == ["Base", "Item", "Note", "Tag"])
    #expect(model.attributes["userDefinedModelVersionIdentifier"] == "v2")
    let item = try #require(model.entity(named: "Item"))
    #expect(item.parentEntity == "Base")
    #expect(item.codeGenerationType == "class")
    #expect(item.uniquenessConstraints == [["identifier"]])
    #expect(item.userInfo == [.init(key: "purpose", value: "probe")])
    #expect(item.fetchIndexes.map { $0.attributes["name"] } == ["byNameIndex"])
    let tags = try #require(item.properties.first { $0.name == "tags" })
    #expect(tags.kind == .relationship && tags.isToMany && tags.isOrdered)
    let fetched = try #require(item.properties.first { $0.name == "newerItems" })
    #expect(fetched.fetchRequest?.attributes["predicateString"] == "timestamp > $FETCH_SOURCE.timestamp")
    #expect(model.fetchRequests.map { $0.attributes["name"] } == ["ActiveItems"])
    #expect(model.configurations.map(\.memberEntities) == [["Item", "Note", "Tag"]])
}

private let xcodeReference = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/CoreDataProbe-Xcode")

@Test func coreDataCodegenMatchesXcode() throws {
    let model = try CoreDataModelBundle(url: probeModel).model("Model 2")
    var codegen = CoreDataCodegen(model: model, modelName: "Model")
    codegen.author = "Anka"
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    codegen.date = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12)))
    let files = codegen.files()
    let directory = xcodeReference.appendingPathComponent("CoreDataGenerated/Model")
    let expected = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    #expect(files.map(\.name).sorted() == expected)
    for file in files {
        let xcode = try String(contentsOf: directory.appendingPathComponent(file.name), encoding: .utf8)
        #expect(file.contents == xcode, "\(file.name) differs from Xcode's")
    }
}

@Test func binaryPlistWriterMatchesFoundationsReading() throws {
    let plist = OrderedPlist.dictionary([
        (.string("b"), .array([.integer(1), .integer(300), .integer(-1), .real(1.5), .bool(true)])),
        (.string("a"), .string("héllo")),
        (.string("c"), .data(Data([1, 2, 3]))),
        (.string("d"), .string("b")),
    ])
    let data = BinaryPlistWriter.data(plist)
    let read = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    #expect(read["a"] as? String == "héllo")
    #expect(read["d"] as? String == "b")
    #expect((read["b"] as? [Any])?.count == 5)
    #expect(read["c"] as? Data == Data([1, 2, 3]))
}

@Test(arguments: ["Model", "Model 2"])
func coreDataCompiledModelMatchesXcode(version: String) throws {
    let model = try CoreDataModelBundle(url: probeModel).model(version)
    let data = try CoreDataModelCompiler().compile(model)
    let xcode = try Data(contentsOf: xcodeReference.appendingPathComponent("Model.momd/\(version).mom"))
    #expect(data == xcode, "\(version).mom differs from Xcode's (\(data.count) vs \(xcode.count) bytes)")
}

@Test func cfHashOrderMatchesCoreFoundation() {
    #expect(CFHashOrder.order(["Base", "Item", "Note", "Tag"]) == ["Tag", "Item", "Base", "Note"])
}

@Test func coreDataVersionInfoMatchesXcode() throws {
    let url = xcodeReference.appendingPathComponent("Model.momd/VersionInfo.plist")
    let xcode = try Data(contentsOf: url)
    let plist = try #require(try PropertyListSerialization.propertyList(from: xcode, format: nil) as? [String: Any])
    let hashes = try #require(plist["NSManagedObjectModel_VersionHashes"] as? [String: [String: Data]])
    let data = CoreDataModelCompiler().versionInfo(currentVersion: "Model 2", hashes: hashes)
    #expect(data == xcode)
}
