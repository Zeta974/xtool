import Foundation
import Testing
import PackLib
@testable import XToolSupport

private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("sdk-tools-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func bundle(version: String) throws -> URL {
    let url = try temporaryDirectory()
    try Data("\(version)\n".utf8).write(to: url.appendingPathComponent("darwin-sdk-version.txt"))
    return url
}

@Test func onlyOutdatedToolsKeepAnSDKUsable() throws {
    let cases = [
        // (version, usable, only the tools are outdated)
        (SDKBuilder.currentSDKVersion, true, false),
        ("epoch=\(SDKBuilder.sdkEpoch),darwinTools=1.1.0,oam=1.4.1", true, true),
        ("epoch=\(SDKBuilder.sdkEpoch - 1),darwinTools=1.1.0,oam=1.4.1", false, false),
        ("develop", false, false),
    ]
    for (version, usable, toolsOnly) in cases {
        let url = try bundle(version: version)
        defer { try? FileManager.default.removeItem(at: url) }
        let sdk = try #require(DarwinSDK(bundle: url))
        #expect(sdk.isUsable() == usable, "\(version)")
        #expect(sdk.hasOutdatedToolsOnly() == toolsOnly, "\(version)")
    }
}

@Test func replacesToolsInPlace() throws {
    let old = try bundle(version: "epoch=\(SDKBuilder.sdkEpoch),darwinTools=1.1.0,oam=1.4.1")
    let staging = try temporaryDirectory()
    defer {
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.removeItem(at: staging)
    }
    try Data("sdk".utf8).write(to: old.appendingPathComponent("Developer"))
    for (root, content) in [(old, "old"), (staging, "new")] {
        for item in SDKBuilder.toolItems {
            try Data(content.utf8).write(to: root.appendingPathComponent(item))
        }
    }

    try SDKBuilder.replaceTools(of: old, with: staging)

    for item in SDKBuilder.toolItems {
        #expect(try String(contentsOf: old.appendingPathComponent(item), encoding: .utf8) == "new")
    }
    #expect(try String(contentsOf: old.appendingPathComponent("Developer"), encoding: .utf8) == "sdk")
    #expect(try #require(DarwinSDK(bundle: old)).isUpToDate())
    let names = try FileManager.default.contentsOfDirectory(atPath: old.path)
    #expect(Set(names) == Set(SDKBuilder.toolItems + ["Developer", "darwin-sdk-version.txt"]))
}

@Test func writesLibrarianScriptForMulticallToolsetsOnly() throws {
    let bin = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: bin) }
    let librarian = bin.appendingPathComponent("llvm-lib")
    try Data("binary".utf8).write(to: librarian)

    try SDKBuilder.writeTrampolines(in: bin)
    #expect(try String(contentsOf: librarian, encoding: .utf8) == "binary")

    try Data().write(to: bin.appendingPathComponent("llvm"))
    try SDKBuilder.writeTrampolines(in: bin)
    #expect(try String(contentsOf: librarian, encoding: .utf8) == SDKBuilder.librarianTrampoline)
}
