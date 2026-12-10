import Foundation
import Testing
@testable import XToolSupport

@Test func adoptsSDKBuiltElsewhere() throws {
    let bundle = FileManager.default.temporaryDirectory
        .appendingPathComponent("sdk-adoption-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: bundle) }
    let bin = bundle.appendingPathComponent("toolset/bin")
    try FileManager.default.createDirectory(at: bin.appendingPathComponent("orig"), withIntermediateDirectories: true)

    // As written by an xtool that only knew glibc hosts, with a /bin/sh trampoline.
    try Data("""
    {"schemaVersion": "1.0", "artifacts": {"darwin": {"type": "swiftSDK", "version": "0.0.1",
     "variants": [{"path": ".", "supportedTriples": ["aarch64-unknown-linux-gnu"]}]}}}
    """.utf8).write(to: bundle.appendingPathComponent("info.json"))
    try Data("#!/bin/sh\nexec \"$bin_dir/orig/ld64.lld\" \"$@\"\n".utf8).write(to: bin.appendingPathComponent("ld64.lld"))
    try Data("not an ELF file".utf8).write(to: bin.appendingPathComponent("orig/ld64.lld"))

    let warnings = try SDKBuilder.adoptForThisHost(bundle)
    #expect(warnings.isEmpty)

    let info = try JSONSerialization.jsonObject(with: Data(contentsOf: bundle.appendingPathComponent("info.json")))
    let variants = (((info as? [String: Any])?["artifacts"] as? [String: Any])?["darwin"] as? [String: Any])?["variants"]
    let triples = (variants as? [[String: Any]])?.first?["supportedTriples"] as? [String] ?? []
    #expect(triples.first == "aarch64-unknown-linux-gnu")
    #expect(triples.contains("aarch64-unknown-linux-android24"))
    #expect(Set(triples).count == triples.count)

    let trampoline = try String(contentsOf: bin.appendingPathComponent("ld64.lld"), encoding: .utf8)
    #expect(trampoline == SDKBuilder.ld64Trampoline)

    // Running it again changes nothing.
    let before = try Data(contentsOf: bundle.appendingPathComponent("info.json"))
    _ = try SDKBuilder.adoptForThisHost(bundle)
    #expect(try Data(contentsOf: bundle.appendingPathComponent("info.json")) == before)
}

@Test func warnsAboutToolsetForAnotherCPU() throws {
    let bundle = FileManager.default.temporaryDirectory
        .appendingPathComponent("sdk-adoption-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: bundle) }
    let orig = bundle.appendingPathComponent("toolset/bin/orig")
    try FileManager.default.createDirectory(at: orig, withIntermediateDirectories: true)
    try Data(#"{"artifacts": {"darwin": {"variants": [{"supportedTriples": []}]}}}"#.utf8)
        .write(to: bundle.appendingPathComponent("info.json"))

    #if arch(arm64)
    let otherMachine: UInt8 = 0x3E
    #else
    let otherMachine: UInt8 = 0xB7
    #endif
    var header = Data([0x7F, 0x45, 0x4C, 0x46]) + Data(count: 14)
    header += Data([otherMachine, 0])
    try header.write(to: orig.appendingPathComponent("ld64.lld"))

    #expect(try SDKBuilder.adoptForThisHost(bundle).count == 1)
}
