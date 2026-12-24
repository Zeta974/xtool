import Foundation
import Testing
@testable import PackLib

@Test func adaptsMacToolPathsAndNestedScripts() {
    #expect(MacScript.adapt(#"/usr/libexec/PlistBuddy -c "Print" "$X""#) == #"PlistBuddy -c "Print" "$X""#)
    #expect(MacScript.adapt("v=$(/usr/bin/xcrun -f clang)") == "v=$(xcrun -f clang)")
    #expect(MacScript.adapt("\"/usr/bin/codesign --force\"") == "\"codesign --force\"")
    // the end of a longer path is another tool
    #expect(MacScript.adapt("$DEVELOPER_DIR/usr/bin/xcrun") == "$DEVELOPER_DIR/usr/bin/xcrun")
    #expect(MacScript.adapt("${D}/usr/bin/xcrun-2") == "${D}/usr/bin/xcrun-2")

    let pods = "\"${PODS_ROOT}/Target Support Files/Pods-App/Pods-App-frameworks.sh\"\n"
    #expect(MacScript.adapt(pods) == "xtool-run-script " + pods)
    #expect(MacScript.adapt("  ./scripts/lint.sh --fix") == "  xtool-run-script ./scripts/lint.sh --fix")
    #expect(MacScript.adapt("$SRCROOT/a.sh; b") == "xtool-run-script $SRCROOT/a.sh; b")
    for script in ["source ./a.sh", ". ./a.sh", "bash ./a.sh", "X=./a.sh", "echo \"./a.sh\"", "cp a.sh b.sh"] {
        #expect(MacScript.adapt(script) == script)
    }
}

@Test func findsScriptInterpreters() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("xtool-shells-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    for name in ["bash", "xtool-test-python"] {
        let file = directory.appendingPathComponent(name)
        try Data().write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }
    let bash = directory.appendingPathComponent("bash").path
    let python = directory.appendingPathComponent("xtool-test-python").path
    #expect(MacScript.interpreter(shebang: "/bin/sh", path: directory.path) == [bash])
    #expect(MacScript.interpreter(shebang: " /bin/sh -e", path: directory.path) == [bash, "-e"])
    #expect(MacScript.interpreter(shebang: "", path: directory.path) == [bash])
    #expect(MacScript.interpreter(shebang: "/usr/bin/env xtool-test-python -u", path: directory.path) == [python, "-u"])
    #expect(MacScript.interpreter(shebang: "/nowhere/xtool-test-python", path: directory.path) == [python])
    #expect(MacScript.interpreter(shebang: "/nowhere/missing", path: directory.path) == nil)

    let script = directory.appendingPathComponent("a.sh")
    try Data("#!/bin/sh\n/usr/bin/xcrun a\n".utf8).write(to: script)
    #expect(try MacScript.command(file: script.path, arguments: ["x"], searchPath: directory.path)
        == [bash, "-c", "#!/bin/sh\nxcrun a\n", script.path, "x"])
}

@Test func lipoListsAndRemovesArchitectures() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("xtool-lipo-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    func macho(cpuType: [UInt8], subtype: UInt8, fill: UInt8) -> Data {
        Data([0xCF, 0xFA, 0xED, 0xFE] + cpuType + [subtype, 0, 0, 0]) + Data(repeating: fill, count: 100)
    }
    let arm = macho(cpuType: [12, 0, 0, 1], subtype: 0, fill: 1)
    let intel = macho(cpuType: [7, 0, 0, 1], subtype: 3, fill: 2)
    try arm.write(to: directory.appendingPathComponent("arm"))
    try intel.write(to: directory.appendingPathComponent("intel"))
    func lipo(_ arguments: String...) throws -> String {
        try Lipo().run(arguments: arguments, directory: directory)
    }

    #expect(try lipo("-info", "arm") == "Non-fat file: arm is architecture: arm64\n")
    #expect(try lipo("-create", "intel", "arm", "-output", "fat").isEmpty)
    #expect(try lipo("-info", "fat") == "Architectures in the fat file: fat are: x86_64 arm64 \n")
    #expect(try lipo("-archs", "fat") == "x86_64 arm64\n")
    #expect(try lipo("fat", "-verify_arch", "arm64").isEmpty)
    #expect(throws: Lipo.Failure.self) { try lipo("fat", "-verify_arch", "armv7") }

    #expect(try lipo("-thin", "arm64", "fat", "-output", "thin").isEmpty)
    #expect(try Data(contentsOf: directory.appendingPathComponent("thin")) == arm)
    // in place, as CocoaPods does; the result is still a fat file
    #expect(try lipo("-remove", "x86_64", "-output", "fat", "fat").isEmpty)
    #expect(try lipo("-info", "fat") == "Architectures in the fat file: fat are: arm64 \n")
    #expect(throws: Lipo.Failure.self) { try lipo("-remove", "armv7", "-output", "fat", "fat") }
    #expect(throws: Lipo.Failure.self) { try lipo("-thin", "arm64", "arm", "-output", "x") }
}
