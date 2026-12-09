import Foundation
import Testing
@testable import PackLib
@testable import XcodeProjects

@Test func xcodeProjectShadersAreCompiledWithTheTargetsMetalSettings() throws {
    let root = try makeMetalTestDirectory()
    let files = [
        "App/App.swift": "@main struct App {}",
        "App/Shaders.metal": "#include <metal_stdlib>",
        "App/Shaders/Blur.metal": "#include <metal_stdlib>",
    ]
    for (path, contents) in files {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }
    let spec = """
    name: Shady
    options:
      bundleIdPrefix: com.shady
      deploymentTarget:
        iOS: "17.0"
    targets:
      Shady:
        type: application
        platform: iOS
        sources: [App]
        settings:
          base:
            MTL_ENABLE_DEBUG_INFO: INCLUDE_SOURCE
            MTL_LANGUAGE_REVISION: Metal31
            MTL_FAST_MATH: NO
            MTL_PREPROCESSOR_DEFINITIONS: "FOO=1 $(inherited)"
            MTL_HEADER_SEARCH_PATHS: Include
    """
    let specURL = root.appendingPathComponent("project.yml")
    try spec.write(to: specURL, atomically: true, encoding: .utf8)

    let graph = try XcodeBuildGraph(contentsOf: specURL, configuration: "Debug")
    let app = try XcodeProjectPlanner.selectAppTarget(in: graph, scheme: nil, target: nil)
    let warnings = MetalWarningLog()
    let result = try XcodeProjectPlanner(
        graph: graph,
        outputDirectory: root.appendingPathComponent("xtool/.xtool-xcode"),
        warn: warnings.append
    ).generate(appTarget: app)

    let sources = try #require(result.schema.metalSources)
    #expect(sources.map { URL(fileURLWithPath: $0).lastPathComponent }.sorted() == ["Blur.metal", "Shaders.metal"])
    #expect(sources.allSatisfy { $0.hasPrefix("/") })
    #expect(result.schema.metalFlags == [
        "-gline-tables-only", "-frecord-sources", "-std=metal3.1", "-DFOO=1",
        "-I\(root.appendingPathComponent("Include").standardizedFileURL.path)", "-fno-fast-math",
    ])
    #expect(!warnings.messages.contains { $0.contains(".metal") })
}

@Test func metalDefaultsFollowXcode() {
    #expect(MetalCompiler.defaultFlags(configuration: .debug) == ["-gline-tables-only", "-frecord-sources", "-ffast-math"])
    #expect(MetalCompiler.defaultFlags(configuration: .release) == ["-ffast-math"])
}

#if !os(macOS)
@Test func metalSeesUnixPathsOnDriveZ() {
    let toolchain = MetalToolchain(directory: URL(fileURLWithPath: "/tmp/metal"))
    #expect(toolchain.windowsPath(URL(fileURLWithPath: "/data/data/com.termux/files/home/App/Shaders.metal"))
        == #"Z:\data\data\com.termux\files\home\App\Shaders.metal"#)
    #expect(toolchain.toolsDirectory.path == "/tmp/metal/wine/drive_c/Program Files/Metal Developer Tools")
}
#endif

@Test func matchedSDKVersionIsRecordedThroughAStandInSDK() throws {
    let root = try makeMetalTestDirectory()
    let sdk = root.appendingPathComponent("iPhoneOS27.2.sdk")
    try FileManager.default.createDirectory(at: sdk.appendingPathComponent("usr/include"), withIntermediateDirectories: true)
    try #"{"Version":"27.2","CanonicalName":"iphoneos27.2","DisplayName":"iOS 27.2"}"#
        .write(to: sdk.appendingPathComponent("SDKSettings.json"), atomically: true, encoding: .utf8)

    let compiler = MetalCompiler(
        toolchain: MetalToolchain(directory: root),
        deploymentTarget: "17.0",
        sdk: sdk,
        sdkVersionOverride: "26.2"
    )
    let shim = try compiler.sysroot(for: sdk, in: root.appendingPathComponent("work"))
    #expect(shim.lastPathComponent == "iPhoneOS26.2.sdk")
    let settings = try JSONSerialization.jsonObject(
        with: Data(contentsOf: shim.appendingPathComponent("SDKSettings.json"))
    ) as? [String: Any]
    #expect(settings?["Version"] as? String == "26.2")
    #expect(settings?["CanonicalName"] as? String == "iphoneos26.2")
    #expect(settings?["DisplayName"] as? String == "iOS 27.2")
    #expect(FileManager.default.fileExists(atPath: shim.appendingPathComponent("usr/include").path))

    let unchanged = MetalCompiler(toolchain: MetalToolchain(directory: root), deploymentTarget: "17.0", sdk: sdk)
    #expect(try unchanged.sysroot(for: sdk, in: root) == sdk)
}

/// Downloads the emulator DLLs from Hangover's release (network). Run with XTOOL_NETWORK_TESTS=1.
@Test(.enabled(if: ProcessInfo.processInfo.environment["XTOOL_NETWORK_TESTS"] != nil))
func downloadsHangoverEmulatorsFromTheRelease() async throws {
    let root = try makeMetalTestDirectory()
    let emulators = HangoverEmulators(toolchain: MetalToolchain(directory: root))
    try await emulators.download(version: "11.16", into: root.appendingPathComponent("emulators"))
    for dll in HangoverEmulators.dlls {
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("emulators/\(dll)").path))
    }
}

private final class MetalWarningLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []
    var messages: [String] { lock.withLock { storage } }
    func append(_ message: String) { lock.withLock { storage.append(message) } }
}

private func makeMetalTestDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("xtool-metal-tests-\(UUID().uuidString)")
        .resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
