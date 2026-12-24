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
    let data = CoreDataModelCompiler().versionInfo(currentVersion: "Model 2", versions: ["Model 2", "Model"], hashes: hashes)
    #expect(data == xcode)
}

@Test(arguments: ["Model", "Model 2"])
func coreDataVersionHashesMatchXcode(version: String) throws {
    let url = xcodeReference.appendingPathComponent("Model.momd/VersionInfo.plist")
    let plist = try #require(
        try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any]
    )
    let xcode = try #require(plist["NSManagedObjectModel_VersionHashes"] as? [String: [String: Data]])
    let model = try CoreDataModelBundle(url: probeModel).model(version)
    #expect(try CoreDataVersionHash.entityHashes(of: model) == xcode[version])
}

/// The small models of `.github/coredata-probe`, against the hashes Core Data computed for them
/// (`version-hashes.txt`, from the probe's release).
@Test func coreDataVersionHashesMatchCoreData() throws {
    let models = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".github/coredata-probe/models")
    let expected = try String(contentsOf: xcodeReference.appendingPathComponent("version-hashes.txt"), encoding: .utf8)
    var model: CoreDataModel?
    var checked = 0
    for line in expected.split(separator: "\n") {
        let words = line.split(separator: " ").map(String.init)
        switch words[0] {
        case "MODEL":
            let bundle = try CoreDataModelBundle(url: models.appendingPathComponent("\(words[1])/Model.xcdatamodeld"))
            model = try bundle.model(bundle.currentVersion)
        case "ENTITY":
            let model = try #require(model)
            let entity = try #require(model.entity(named: words[1]))
            #expect(try CoreDataVersionHash.hash(of: entity, in: model).base64EncodedString() == words[2], "\(line)")
            checked += 1
        default:
            let names = words[1].split(separator: ".").map(String.init)
            let entity = try #require(model?.entity(named: names[0]))
            // Inherited properties are listed under the subentity too; check them on their own entity.
            guard let property = entity.properties.first(where: { $0.name == names[1] }) else { continue }
            #expect(try CoreDataVersionHash.hash(of: property, in: entity.name).base64EncodedString() == words[2], "\(line)")
            checked += 1
        }
    }
    #expect(checked > 30)
}

/// SwiftBuild's `momc` steps: list the generated classes, write them, and compile the model.
@Test func momcCommandsCompileAndGenerateLikeXcode() throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent("momc \(UUID().uuidString)")
    defer { try? fileManager.removeItem(at: root) }
    let options = ["--sdkroot", "/sdk/iPhoneOS.sdk", "--iphoneos-deployment-target", "17.0", "--module", "Probe"]
    let generated = root.appendingPathComponent("CoreDataGenerated/Model")
    let generate = ["--action", "generate", "--swift-version", "5.0"] + options + [probeModel.path, generated.path]

    let list = try DataModelTool(arguments: ["--dry-run"] + generate, workingDirectory: root).run().output
    #expect(!fileManager.fileExists(atPath: generated.path))
    _ = try DataModelTool(arguments: generate, workingDirectory: root).run()
    let names = try fileManager.contentsOfDirectory(atPath: generated.path).sorted()
    #expect(!names.isEmpty)
    #expect(list.split(separator: "\n").map(String.init).sorted()
        == names.map { generated.appendingPathComponent($0).path })

    let app = root.appendingPathComponent("Probe.app")
    _ = try DataModelTool(arguments: options + [probeModel.path, app.path + "/"], workingDirectory: root).run()
    for file in ["Model.mom", "Model 2.mom", "Model 2.omo"] {
        let xcode = try Data(contentsOf: xcodeReference.appendingPathComponent("Model.momd/\(file)"))
        #expect(try Data(contentsOf: app.appendingPathComponent("Model.momd/\(file)")) == xcode, "\(file) differs")
    }
}

private let samples = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/CoreDataSamples")

/// Compiles one of the probe's models, and returns each of Xcode's files next to ours.
private func compare(
    model: URL, name: String, with reference: URL
) throws -> [(file: String, ours: Data?, xcode: Data)] {
    let output = FileManager.default.temporaryDirectory.appendingPathComponent("coredata-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: output) }
    // The order of the versions in VersionInfo.plist depends on where the model was.
    let path = "/Users/runner/work/xtool/xtool/out/generated/models/\(name)/Model.xcdatamodeld"
    try CoreDataModelCompiler(module: "Probe").compileModel(at: model, path: path, into: output)
    return try FileManager.default.contentsOfDirectory(atPath: reference.path).sorted().map { file in
        (
            file: file,
            ours: try? Data(contentsOf: output.appendingPathComponent("Model.momd/\(file)")),
            xcode: try Data(contentsOf: reference.appendingPathComponent(file))
        )
    }
}

/// Whether two `.omo` files only differ in the order of the lists of an entity and its
/// descendants. momc writes them in another order each time it runs.
private func differOnlyInEntityLists(_ first: Data, _ second: Data, entityCount: Int) -> Bool {
    guard first.count == second.count else { return false }
    // The magic string's length isn't a multiple of 4, but every integer comes a multiple of 4 after it.
    func words(_ data: Data) -> [UInt32] {
        let bytes = [UInt8](data)
        return stride(from: bytes.count % 4, to: bytes.count, by: 4).map { start in
            bytes[start..<(start + 4)].reduce(0) { $0 << 8 | UInt32($1) }
        }
    }
    let different = zip(words(first), words(second)).filter { $0 != $1 }
    return different.allSatisfy { $0.0 < entityCount && $0.1 < entityCount }
        && different.map(\.0).sorted() == different.map(\.1).sorted()
}

private func matches(_ ours: Data?, _ xcode: Data, file: String, model: URL) throws -> Bool {
    guard let ours else { return false }
    if ours == xcode { return true }
    guard file.hasSuffix(".omo") else { return false }
    let bundle = try CoreDataModelBundle(url: model)
    let entityCount = try bundle.model(bundle.currentVersion).entities.count
    return differOnlyInEntityLists(ours, xcode, entityCount: entityCount)
}

@Test(arguments: try FileManager.default.contentsOfDirectory(atPath: samples.path).filter { !$0.contains(".") }.sorted())
func coreDataSamplesMatchXcode(name: String) throws {
    let sample = samples.appendingPathComponent(name)
    let model = sample.appendingPathComponent("Model.xcdatamodeld")
    for (file, ours, xcode) in try compare(model: model, name: "G\(name)", with: sample.appendingPathComponent("Model.momd")) {
        #expect(try matches(ours, xcode, file: file, model: model), "\(file) differs from Xcode's")
    }
}

/// What xtool can't compile has to stop with an error, not leave something out.
@Test(arguments: ["x ==", "x[0] == 1", "FUNCTION(x, 'length') == 1", "x == 1 y", "(x == 1", "x == 'a"])
func predicatesThatCannotBeCompiledAreErrors(predicate: String) {
    let emptyModel = CoreDataModel(attributes: [:], entities: [], fetchRequests: [], configurations: [])
    let builder = CoreDataModelCompiler.Builder(model: emptyModel, compiler: CoreDataModelCompiler())
    #expect(throws: CoreDataModelCompiler.ModelError.self) { try builder.predicate(predicate) }
}

/// Every model of a `.github/coredata-probe` run, against what momc made of it. Set
/// `XTL_COREDATA_PROBE` to an unpacked `coredata-probe-...` release to run it.
@Test(.enabled(if: ProcessInfo.processInfo.environment["XTL_COREDATA_PROBE"] != nil))
func coreDataProbeModelsMatchXcode() throws {
    let probe = URL(fileURLWithPath: ProcessInfo.processInfo.environment["XTL_COREDATA_PROBE"]!)
    let models = probe.appendingPathComponent("generated/models")
    var counts: [String: (same: Int, all: Int)] = [:]
    for name in try FileManager.default.contentsOfDirectory(atPath: models.path).sorted() {
        let model = models.appendingPathComponent("\(name)/Model.xcdatamodeld")
        let reference = probe.appendingPathComponent("compiled/\(name)-Model/Model.momd")
        // Xcode refuses some of the models.
        guard FileManager.default.fileExists(atPath: reference.path) else { continue }
        for (file, ours, xcode) in try compare(model: model, name: name, with: reference) {
            let kind = (file as NSString).pathExtension
            counts[kind, default: (0, 0)].all += 1
            if try matches(ours, xcode, file: file, model: model) {
                counts[kind]!.same += 1
                continue
            }
            print("PROBE \(name) \(file): \(ours.map { "\($0.count)" } ?? "none") instead of \(xcode.count) bytes")
            if let ours, let dump = ProcessInfo.processInfo.environment["XTL_COREDATA_DUMP"] {
                try ours.write(to: URL(fileURLWithPath: dump).appendingPathComponent("\(name)-\(file)"))
            }
        }
    }
    for (kind, count) in counts.sorted(by: { $0.key < $1.key }) {
        print("PROBE \(kind): \(count.same) of \(count.all)")
        #expect(count.same == count.all)
    }
}
