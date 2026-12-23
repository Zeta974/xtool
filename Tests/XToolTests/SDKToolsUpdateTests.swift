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

/// Older xtools compare the whole string, so they must keep accepting updated SDKs.
private let versionOfOlderXtools = "epoch=4,darwinTools=1.1.0,oam=1.4.1"

@Test func tellsOutdatedToolsFromOutdatedSDK() throws {
    #expect(SDKBuilder.currentSDKVersion == versionOfOlderXtools)

    let cases: [(sdk: String, tools: String?, upToDate: Bool, outdatedTools: Bool)] = [
        (versionOfOlderXtools, SDKBuilder.currentToolsVersion, true, false),
        (versionOfOlderXtools, nil, true, true),
        (versionOfOlderXtools, "darwinTools=1.3.0,oam=1.4.1", true, true),
        ("epoch=3,darwinTools=1.1.0,oam=1.4.1", nil, false, false),
        ("develop", nil, false, false),
    ]
    for (version, tools, upToDate, outdatedTools) in cases {
        let url = try bundle(version: version)
        defer { try? FileManager.default.removeItem(at: url) }
        if let tools {
            try Data("\(tools)\n".utf8).write(to: url.appendingPathComponent(SDKBuilder.toolsVersionFileName))
        }
        let sdk = try #require(DarwinSDK(bundle: url))
        #expect(sdk.isUpToDate() == upToDate, "\(version), \(tools ?? "no tools version")")
        #expect(sdk.hasOutdatedTools() == outdatedTools, "\(version), \(tools ?? "no tools version")")
    }
}

@Test func replacesToolsInPlace() throws {
    let old = try bundle(version: versionOfOlderXtools)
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
    let sdk = try #require(DarwinSDK(bundle: old))
    #expect(sdk.version == versionOfOlderXtools)
    #expect(!sdk.hasOutdatedTools())
    let names = try FileManager.default.contentsOfDirectory(atPath: old.path)
    #expect(Set(names) == Set(SDKBuilder.toolItems + ["Developer", "darwin-sdk-version.txt", SDKBuilder.toolsVersionFileName]))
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
