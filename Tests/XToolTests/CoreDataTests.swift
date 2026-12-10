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

@Test func coreDataCodegenWritesFilesPerCodegenMode() throws {
    let model = try CoreDataModelBundle(url: probeModel).model("Model 2")
    let files = CoreDataCodegen(model: model, modelName: "Model").files()
    #expect(files.map(\.name) == [
        "Base+CoreDataClass.swift", "Base+CoreDataProperties.swift",
        "Item+CoreDataClass.swift", "Item+CoreDataProperties.swift",
        "Tag+CoreDataProperties.swift",
        "Model+CoreDataModel.swift",
    ])
    let itemClass = try #require(files.first { $0.name == "Item+CoreDataClass.swift" })
    #expect(itemClass.contents.contains("public class Item: Base {"))
    let item = try #require(files.first { $0.name == "Item+CoreDataProperties.swift" })
    for line in [
        "@NSManaged public var active: Bool",
        "@NSManaged public var count: Int64",
        "@NSManaged public var price: NSDecimalNumber?",
        "@NSManaged public var aliases: [String]?",
        "@NSManaged public var tags: NSOrderedSet?",
        "@NSManaged public var notes: NSSet?",
        "@objc(insertObject:inTagsAtIndex:)",
        "@NSManaged public func addToNotes(_ values: NSSet)",
    ] {
        #expect(item.contents.contains(line), "missing \(line)")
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
