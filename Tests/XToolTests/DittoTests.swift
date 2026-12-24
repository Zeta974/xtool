import Foundation
import Testing
@testable import PackLib
@testable import XcodeProjects

private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("xtool-ditto-tests-\(UUID().uuidString)")
        .resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test func dittoCopiesFilesAndMergesFolders() throws {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let fileManager = FileManager.default
    func write(_ text: String, _ path: String) throws {
        let url = root.appendingPathComponent(path)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    func read(_ path: String) -> String? {
        try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }
    func ditto(_ arguments: String...) throws {
        try Ditto().run(arguments: arguments, directory: root)
    }

    // a file to a new name, making its folders, then over the old copy
    try write("one", "a.h")
    try fileManager.setAttributes(
        [.posixPermissions: 0o750, .modificationDate: Date(timeIntervalSince1970: 1_000_000)],
        ofItemAtPath: root.appendingPathComponent("a.h").path
    )
    try ditto("a.h", "include/Kit/b.h")
    #expect(read("include/Kit/b.h") == "one")
    let attributes = try fileManager.attributesOfItem(atPath: root.appendingPathComponent("include/Kit/b.h").path)
    #expect(attributes[.posixPermissions] as? Int == 0o750)
    #expect(attributes[.modificationDate] as? Date == Date(timeIntervalSince1970: 1_000_000))
    try write("two", "a.h")
    try ditto("-V", "--norsrc", root.appendingPathComponent("a.h").path, "include/Kit/b.h")
    #expect(read("include/Kit/b.h") == "two")
    // a file into a folder
    try ditto("a.h", "include")
    #expect(read("include/a.h") == "two")

    // a folder's contents are merged into the destination, links stay links
    try write("new", "source/sub/x")
    try fileManager.createSymbolicLink(
        atPath: root.appendingPathComponent("source/link").path,
        withDestinationPath: "sub/x"
    )
    try write("old", "merged/sub/x")
    try write("kept", "merged/sub/y")
    try ditto("source", "merged")
    #expect(read("merged/sub/x") == "new")
    #expect(read("merged/sub/y") == "kept")
    #expect(try fileManager.destinationOfSymbolicLink(
        atPath: root.appendingPathComponent("merged/link").path
    ) == "sub/x")

    #expect(throws: Ditto.Failure.self) { try ditto("missing", "x") }
    #expect(throws: Ditto.Failure.self) { try ditto("a.h") }
    #expect(throws: Ditto.Failure.self) { try ditto("-c", "-k", "source", "source.zip") }
}

/// XcodeGen gives static libraries with Swift code a script that copies `<Module>-Swift.h`.
@Test func scriptsFindTheGeneratedSwiftHeader() async throws {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let header = root.appendingPathComponent("modules/Maths.build/include/Maths-Swift.h")
    try FileManager.default.createDirectory(at: header.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("// Swift\n".utf8).write(to: header)

    let target = XcodeBuildGraph.Target(
        name: "Maths",
        kind: .staticLibrary,
        sourceRoot: root,
        settings: ["PRODUCT_NAME": "Maths"],
        scriptPhases: [.init(
            name: "Copy Swift Objective-C Interface Header",
            script: "cp \"${SCRIPT_INPUT_FILE_0}\" \"${SCRIPT_OUTPUT_FILE_0}\"",
            inputPaths: ["$(DERIVED_SOURCES_DIR)/$(SWIFT_OBJC_INTERFACE_HEADER_NAME)"],
            outputPaths: ["$(BUILT_PRODUCTS_DIR)/include/$(PRODUCT_MODULE_NAME)/$(SWIFT_OBJC_INTERFACE_HEADER_NAME)"],
            stage: .afterCompile
        )]
    )
    let scripts = XcodeBuildScripts(
        targets: [.init(target: target, moduleName: "Maths", settings: target.settings)],
        projectName: "Demo",
        configuration: "Debug",
        intermediatesDirectory: root.appendingPathComponent("Intermediates"),
        log: { _ in },
        warn: { Issue.record("\($0)") }
    )
    var context = XcodeBuildScripts.Context(sdk: nil, builtProductsDirectory: root.appendingPathComponent("Products"))
    context.compiledModulesDirectory = root.appendingPathComponent("modules")
    try await scripts.run(.afterCompile, context: context)
    let copy = root.appendingPathComponent("Products/include/Maths/Maths-Swift.h")
    #expect(try String(contentsOf: copy, encoding: .utf8) == "// Swift\n")
}
