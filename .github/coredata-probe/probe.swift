// Loads compiled Core Data models (.momd/.mom) and prints each entity's and property's
// versionHash, so xtool's model compiler can be checked against Core Data's own values.
// Run under lldb (trace.py) to also log the bytes Core Data hashes.
import CoreData
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
// A .momd with an .omo is loaded from the .omo, which stores precomputed hashes; load each
// .mom inside it too, so Core Data computes (and lldb sees) every hash.
var paths: [String] = []
for path in CommandLine.arguments.dropFirst() {
    paths.append(path)
    if path.hasSuffix(".momd"), let names = try? FileManager.default.contentsOfDirectory(atPath: path) {
        paths += names.filter { $0.hasSuffix(".mom") }.sorted().map { "\(path)/\($0)" }
    }
}
for path in paths {
    let url = URL(fileURLWithPath: path)
    guard let model = NSManagedObjectModel(contentsOf: url) else {
        print("MODEL \(path) FAILED")
        continue
    }
    print("MODEL \(path)")
    for entity in model.entities.sorted(by: { $0.name! < $1.name! }) {
        print("BEGIN ENTITY \(entity.name!)")
        for property in entity.properties.sorted(by: { $0.name < $1.name }) {
            print("PROPERTY \(entity.name!).\(property.name) \(property.versionHash.base64EncodedString())")
        }
        print("ENTITY \(entity.name!) \(entity.versionHash.base64EncodedString())")
    }
}
