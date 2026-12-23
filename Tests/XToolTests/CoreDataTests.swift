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
    for file in ["Model.mom", "Model 2.mom", "VersionInfo.plist"] {
        let xcode = try Data(contentsOf: xcodeReference.appendingPathComponent("Model.momd/\(file)"))
        #expect(try Data(contentsOf: app.appendingPathComponent("Model.momd/\(file)")) == xcode, "\(file) differs")
    }
}

/// Every model of a `.github/coredata-probe` run, against what momc made of it. Set
/// `XTL_COREDATA_PROBE` to an unpacked `coredata-probe-...` release to run it.
@Test(.enabled(if: ProcessInfo.processInfo.environment["XTL_COREDATA_PROBE"] != nil))
func coreDataProbeModelsMatchXcode() throws {
    let probe = URL(fileURLWithPath: ProcessInfo.processInfo.environment["XTL_COREDATA_PROBE"]!)
    let compiled = probe.appendingPathComponent("compiled")
    let output = FileManager.default.temporaryDirectory.appendingPathComponent("coredata-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: output) }
    var counts: [String: (same: Int, all: Int)] = [:]
    for name in try FileManager.default.contentsOfDirectory(atPath: probe.appendingPathComponent("generated/models").path).sorted() {
        let reference = compiled.appendingPathComponent("\(name)-Model/Model.momd")
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: reference.path) else { continue }
        do {
            try CoreDataModelCompiler(module: "Probe").compileModel(
                at: probe.appendingPathComponent("generated/models/\(name)/Model.xcdatamodeld"),
                path: "/Users/runner/work/xtool/xtool/out/generated/models/\(name)/Model.xcdatamodeld", into: output
            )
        } catch {
            print("PROBE \(name): \(error)")
            for file in files { counts[(file as NSString).pathExtension, default: (0, 0)].all += 1 }
            continue
        }
        for file in files.sorted() {
            let ours = try? Data(contentsOf: output.appendingPathComponent("Model.momd/\(file)"))
            let theirs = try Data(contentsOf: reference.appendingPathComponent(file))
            counts[(file as NSString).pathExtension, default: (0, 0)].all += 1
            if ours == theirs {
                counts[(file as NSString).pathExtension]!.same += 1
            } else {
                print("PROBE \(name) \(file): \(ours.map { "\($0.count)" } ?? "none") instead of \(theirs.count) bytes")
                if let ours, let dump = ProcessInfo.processInfo.environment["XTL_COREDATA_DUMP"] {
                    try ours.write(to: URL(fileURLWithPath: dump).appendingPathComponent("\(name)-\(file)"))
                }
            }
        }
    }
    for (kind, count) in counts.sorted(by: { $0.key < $1.key }) {
        print("PROBE \(kind): \(count.same) of \(count.all)")
        #expect(count.same == count.all)
    }
}
