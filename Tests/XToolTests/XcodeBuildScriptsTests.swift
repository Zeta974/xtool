import Foundation
import Testing
@testable import PackLib
@testable import XcodeProjects

private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("xtool-scripts-tests-\(UUID().uuidString)")
        .resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func makeScripts(
    root: URL,
    phases: [XcodeBuildGraph.ScriptPhase],
    warnings: ScriptWarnings = ScriptWarnings()
) -> XcodeBuildScripts {
    let target = XcodeBuildGraph.Target(
        name: "Demo",
        kind: .application,
        sourceRoot: root,
        settings: ["PRODUCT_NAME": "Demo App", "MARKETING_VERSION": "1.2", "EMPTY_SETTING": ""],
        scriptPhases: phases
    )
    return XcodeBuildScripts(
        targets: [.init(target: target, moduleName: "Demo_App", settings: target.settings)],
        projectName: "Demo",
        configuration: "Debug",
        intermediatesDirectory: root.appendingPathComponent("Intermediates"),
        log: { _ in },
        warn: { warnings.append($0) }
    )
}

private final class ScriptWarnings: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func append(_ value: String) { lock.withLock { values.append(value) } }
    var all: [String] { lock.withLock { values } }
}

@Test func runsScriptsWithXcodeEnvironmentAndFileLists() async throws {
    let root = try temporaryDirectory()
    try "a\n".write(to: root.appendingPathComponent("in.txt"), atomically: true, encoding: .utf8)
    try "$(SRCROOT)/in.txt\n# comment\n".write(
        to: root.appendingPathComponent("inputs.xcfilelist"), atomically: true, encoding: .utf8
    )
    let phase = XcodeBuildGraph.ScriptPhase(
        name: "Dump",
        script: """
        cd "$SRCROOT"
        {
          echo "pwd=$(pwd)"
          echo "action=$ACTION"
          echo "wrapper=$WRAPPER_NAME"
          echo "plist=$INFOPLIST_PATH"
          echo "version=$MARKETING_VERSION"
          echo "empty=${EMPTY_SETTING-unset}"
          echo "inputs=$SCRIPT_INPUT_FILE_COUNT $SCRIPT_INPUT_FILE_0"
          echo "list=$(cat "$SCRIPT_INPUT_FILE_LIST_0")"
          echo "arch=$CURRENT_ARCH"
        } > "$SCRIPT_OUTPUT_FILE_0"
        """,
        inputPaths: ["$(SRCROOT)/in.txt"],
        outputPaths: ["$(DERIVED_FILE_DIR)/env.txt"],
        inputFileListPaths: ["inputs.xcfilelist"],
        stage: .beforeCompile
    )
    let scripts = makeScripts(root: root, phases: [phase])
    let context = XcodeBuildScripts.Context(sdk: nil, builtProductsDirectory: root.appendingPathComponent("Products"))
    try await scripts.run(.beforeCompile, context: context)

    let output = root.appendingPathComponent(
        "Intermediates/Demo.build/Debug-iphoneos/Demo.build/DerivedSources/env.txt"
    )
    let lines = try String(contentsOf: output, encoding: .utf8).split(separator: "\n").map(String.init)
    #expect(lines == [
        "pwd=\(root.path)",
        "action=build",
        "wrapper=Demo_App.app",
        "plist=Demo_App.app/Info.plist",
        "version=1.2",
        "empty=unset",
        "inputs=1 \(root.path)/in.txt",
        "list=\(root.path)/in.txt",
        "arch=undefined_arch",
    ])
    #expect(scripts.declaredOutputs(of: scripts.targets[0], stage: .beforeCompile, context: context) == [output])

    // Up to date: a second run doesn't touch the output.
    try "stale".write(to: output, atomically: true, encoding: .utf8)
    try await scripts.run(.beforeCompile, context: context)
    #expect(try String(contentsOf: output, encoding: .utf8) == "stale")

    // A newer input runs it again.
    try await Task.sleep(for: .milliseconds(1100))
    try "b\n".write(to: root.appendingPathComponent("in.txt"), atomically: true, encoding: .utf8)
    try await scripts.run(.beforeCompile, context: context)
    #expect(try String(contentsOf: output, encoding: .utf8).hasPrefix("pwd="))

    // Only scripts of the stage run.
    try FileManager.default.removeItem(at: output)
    try await scripts.run(.afterCompile, context: context)
    #expect(!FileManager.default.fileExists(atPath: output.path))
}

@Test func scriptsWithoutOutputsAlwaysRunAndInstallOnlyScriptsDont() async throws {
    let root = try temporaryDirectory()
    let warnings = ScriptWarnings()
    let scripts = makeScripts(root: root, phases: [
        .init(name: "Count", script: "echo x >> \"$SRCROOT/count.txt\"", stage: .afterCompile),
        .init(
            name: "Install only",
            script: "touch \"$SRCROOT/installed\"",
            runOnlyForDeploymentPostprocessing: true,
            stage: .afterCompile
        ),
    ], warnings: warnings)
    let app = root.appendingPathComponent("Products/Demo App.app")
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    let context = XcodeBuildScripts.Context(
        sdk: nil,
        builtProductsDirectory: root.appendingPathComponent("Products"),
        appBundle: app
    )
    try await scripts.run(.afterCompile, context: context)
    try await scripts.run(.afterCompile, context: context)
    #expect(try String(contentsOf: root.appendingPathComponent("count.txt"), encoding: .utf8) == "x\nx\n")
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("installed").path))
    #expect(warnings.all.count == 2)
    #expect(warnings.all.first?.contains("will be run during every build") == true)

    let environment = scripts.environment(for: scripts.targets[0], context: context)
    #expect(environment["WRAPPER_NAME"] == "Demo App.app")
    #expect(environment["TARGET_BUILD_DIR"] == root.appendingPathComponent("Products").path)
    #expect(environment["PRODUCT_NAME"] == "Demo App")
    #expect(environment["EMPTY_SETTING"] == nil)
}

@Test func failingScriptFailsTheBuild() async throws {
    let root = try temporaryDirectory()
    let scripts = makeScripts(root: root, phases: [
        .init(name: "Fail", script: "exit 3", alwaysOutOfDate: true, stage: .beforeCompile),
    ])
    let context = XcodeBuildScripts.Context(sdk: nil, builtProductsDirectory: root)
    await #expect(throws: (any Error).self) {
        try await scripts.run(.beforeCompile, context: context)
    }
}

@Test func missingShellFallsBackToPath() throws {
    let phase = XcodeBuildGraph.ScriptPhase(name: "x", script: "", shellPath: "/nonexistent/bin/sh", stage: .beforeCompile)
    let (shell, arguments) = try XcodeBuildScripts.interpreter(for: phase, environment: ["PATH": "/usr/bin:/bin"])
    #expect(shell.hasSuffix("/sh"))
    #expect(arguments.isEmpty)

    let env = XcodeBuildGraph.ScriptPhase(name: "x", script: "", shellPath: "/usr/bin/env sh", stage: .beforeCompile)
    #expect(try XcodeBuildScripts.interpreter(for: env, environment: ["PATH": "/usr/bin:/bin"]).1 == ["sh"])

    let missing = XcodeBuildGraph.ScriptPhase(name: "x", script: "", shellPath: "/bin/no-such-shell", stage: .beforeCompile)
    #expect(throws: (any Error).self) {
        try XcodeBuildScripts.interpreter(for: missing, environment: ["PATH": "/usr/bin:/bin"])
    }
}

// MARK: - PlistBuddy

private func runBuddy(_ arguments: [String]) -> (status: Int32, output: String, errors: String) {
    var output = ""
    var errors = ""
    let status = PlistBuddy(output: { output += $0 }, errorOutput: { errors += $0 }).run(arguments: arguments)
    return (status, output, errors)
}

@Test func plistBuddyReadsAndEditsLikeMacOS() throws {
    let root = try temporaryDirectory()
    let file = root.appendingPathComponent("Info.plist")
    let original: [String: Any] = [
        "CFBundleVersion": "1",
        "Count": 3,
        "Enabled": true,
        "URLTypes": [["Schemes": ["demo"]]],
    ]
    try PropertyListSerialization.data(fromPropertyList: original, format: .binary, options: 0).write(to: file)

    #expect(runBuddy(["-c", "Print :CFBundleVersion", file.path]).output == "1\n")
    #expect(runBuddy(["-c", "Print :URLTypes:0:Schemes:0", file.path]).output == "demo\n")
    #expect(runBuddy(["-c", "Print :Enabled", file.path]).output == "true\n")

    let set = runBuddy([
        "-c", "Set :CFBundleVersion 42",
        "-c", "Set :Count 7",
        "-c", "Add :NewKey string hello world",
        "-c", "Add :URLTypes:0:Schemes: string other",
        "-c", "Delete :Enabled",
        file.path,
    ])
    #expect(set.status == 0)
    #expect(set.errors == "")

    let data = try Data(contentsOf: file)
    #expect(data.starts(with: Data("bplist00".utf8)))
    let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    #expect(plist["CFBundleVersion"] as? String == "42")
    #expect(plist["Count"] as? Int == 7)
    #expect(plist["NewKey"] as? String == "hello world")
    #expect(plist["Enabled"] == nil)
    let schemes = ((plist["URLTypes"] as? [[String: Any]])?.first?["Schemes"] as? [String])
    #expect(schemes == ["demo", "other"])

    let missing = runBuddy(["-c", "Print :Nope", file.path])
    #expect(missing.status == 1)
    #expect(missing.errors == "Print: Entry, \":Nope\", Does Not Exist\n")
    #expect(runBuddy(["-c", "Add :NewKey string x", file.path]).errors == "Add: \":NewKey\" Entry Already Exists\n")

    #expect(runBuddy(["-c", "Print :URLTypes", file.path]).output == """
    Array {
        Dict {
            Schemes = Array {
                demo
                other
            }
        }
    }

    """)
}

@Test func plistBuddyCreatesMissingFiles() throws {
    let file = try temporaryDirectory().appendingPathComponent("New.plist")
    let result = runBuddy(["-c", "Add :Name string Demo", file.path])
    #expect(result.status == 0)
    #expect(result.output == "File Doesn't Exist, Will Create: \(file.path)\n")
    let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any]
    #expect(plist?["Name"] as? String == "Demo")
}

// MARK: - xcrun

@Test func xcrunFindsSDKsAndTools() throws {
    let root = try temporaryDirectory()
    let developer = root.appendingPathComponent("Developer")
    let sdk = developer.appendingPathComponent("Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS26.2.sdk")
    try FileManager.default.createDirectory(at: sdk, withIntermediateDirectories: true)
    try #"{"Version": "26.2"}"#.write(to: sdk.appendingPathComponent("SDKSettings.json"), atomically: true, encoding: .utf8)
    let bin = root.appendingPathComponent("bin")
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    let tool = bin.appendingPathComponent("llvm-lipo")
    try "#!/bin/sh\n".write(to: tool, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)

    let xcrun = Xcrun(environment: ["DEVELOPER_DIR": developer.path, "PATH": bin.path], toolDirectories: [])
    #expect(xcrun.action(arguments: ["--sdk", "iphoneos", "--show-sdk-path"]) == .output(sdk.path + "\n"))
    #expect(xcrun.action(arguments: ["--sdk", "iphoneos", "--show-sdk-version"]) == .output("26.2\n"))
    #expect(xcrun.action(arguments: ["-sdk", "iphoneos26.2", "--show-sdk-platform-path"])
        == .output(developer.appendingPathComponent("Platforms/iPhoneOS.platform").path + "\n"))
    #expect(xcrun.action(arguments: ["--find", "lipo"]) == .output(tool.path + "\n"))
    #expect(xcrun.action(arguments: ["--sdk", "iphoneos", "lipo", "-info", "x"])
        == .run(tool: tool.path, arguments: ["-info", "x"], environment: ["SDKROOT": sdk.path]))
    if case .fail(_, let status) = xcrun.action(arguments: ["actool", "--version"]) {
        #expect(status == 72)
    } else {
        Issue.record("actool shouldn't be found")
    }
    if case .fail = xcrun.action(arguments: ["--sdk", "macosx", "--show-sdk-path"]) {} else {
        Issue.record("macosx SDK shouldn't be found")
    }
}
