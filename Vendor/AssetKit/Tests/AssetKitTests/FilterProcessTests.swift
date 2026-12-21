#if os(macOS) || os(Linux) || os(Android)
import Foundation
import Testing
@testable import AssetKit

@Suite("External tools")
struct FilterProcessTests {
    @Test("Tools are found in PATH and run, without /usr/bin/env (Android has none)")
    func findsTool() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let tool = folder.appendingPathComponent("shout")
        try Data("#!/bin/sh\necho \"$1\"; cat\n".utf8).write(to: tool)
        #expect(FilterProcess.find("shout", path: folder.path) == nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)

        let path = try #require(FilterProcess.find("shout", path: "/nowhere:\(folder.path)"))
        #expect(path == tool.path)
        let output = try FilterProcess.run(
            executablePath: path, tool: "shout", arguments: ["hey"], input: Data("you".utf8), installHint: ""
        )
        #expect(String(decoding: output, as: UTF8.self) == "hey\nyou")
    }

    @Test("A missing tool is reported with how to install it")
    func missingTool() {
        #expect {
            try FilterProcess.run(
                executablePath: nil, tool: "no-such-tool", arguments: [], input: Data(), installHint: "install it"
            )
        } throws: { String(describing: $0) == "Could not find no-such-tool in PATH; install it" }
    }
}
#endif
