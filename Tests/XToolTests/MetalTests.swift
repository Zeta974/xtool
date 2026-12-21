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

#if !os(macOS)
/// SwiftBuild writes Unix paths; metal.exe reads and reports Windows ones.
@Test func swiftBuildMetalCommandsUseWindowsPaths() throws {
    var invocation = MetalInvocation(arguments: [
        "-c", "-target", "air64-apple-ios17.0", "-frecord-sources", "-I/app/In clude", "-F/build/Products",
        "-isysroot", "/sdk/iPhoneOS.sdk", "-DROOT=1", "-o", "/build/Metal/A.air",
        "-MMD", "-MT", "dependencies", "-MF", "/build/Metal/A.dat", "/app/A.metal",
    ], workingDirectory: nil, sdkRoot: "/sdk/iPhoneOS.sdk")
    #expect(invocation.toolArguments() == [
        "-c", "-target", "air64-apple-ios17.0", "-frecord-sources", #"-IZ:\app\In clude"#, #"-FZ:\build\Products"#,
        "-isysroot", #"Z:\sdk\iPhoneOS.sdk"#, "-DROOT=1", "-o", #"Z:\build\Metal\A.air"#,
        "-MMD", "-MT", "dependencies", "-MF", #"Z:\build\Metal\A.dat"#, #"Z:\app\A.metal"#,
    ])
    // Xcode's link step names the SDK only in the environment.
    invocation.arguments = ["-o", "/app/default.metallib", "/build/Metal/A.air"]
    #expect(invocation.toolArguments().suffix(2) == ["-isysroot", #"Z:\sdk\iPhoneOS.sdk"#])

    #expect(
        MetalInvocation.unixPaths(in: #"Z:\app\My Shaders\A.metal:3:1: error: unknown type name 'x'"#)
            == "/app/My Shaders/A.metal:3:1: error: unknown type name 'x'"
    )

    let root = try makeMetalTestDirectory()
    let depfile = root.appendingPathComponent("A.dat")
    try (#"dependencies: Z:\app\My\ Shaders\A.metal \"# + "\r\n" + #"  Z:\app\Common.h C:\metal\metal_stdlib"# + "\r\n")
        .write(to: depfile, atomically: true, encoding: .utf8)
    try MetalInvocation.rewriteDependencies(in: depfile)
    #expect(try String(contentsOf: depfile, encoding: .utf8)
        == "dependencies: /app/My\\ Shaders/A.metal \\\n  /app/Common.h\n")
}

/// Like Xcode, a rebuild compiles only shaders whose source or included headers changed, and
/// relinks only when an .air changed. Uses a stand-in `wine` that records each metal call.
@Test func unchangedShadersAreNotCompiledAgain() async throws {
    let root = try makeMetalTestDirectory()
    let toolchain = MetalToolchain(directory: root.appendingPathComponent("metal"))
    try FileManager.default.createDirectory(
        at: toolchain.metalExecutable.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    try Data("fake".utf8).write(to: toolchain.metalExecutable)
    try Data().write(to: toolchain.installMarker)

    let log = root.appendingPathComponent("calls.log")
    let wine = root.appendingPathComponent("fake-wine")
    try #"""
    #!/bin/sh
    # $1 is metal.exe; the rest are metal's arguments, with Windows (Z:) paths.
    shift
    unix() { printf '%s\n' "$1" | sed -e 's|^Z:||' -e 's|\\|/|g'; }
    if [ "$1" = "--version" ]; then echo "Apple metal version 32023.864 (fake)"; exit 0; fi
    out=""; dep=""; inputs=""; mode=link
    while [ $# -gt 0 ]; do
      case "$1" in
        -c) mode=compile ;;
        -o) out=$(unix "$2"); shift ;;
        -MF) dep=$(unix "$2"); shift ;;
        -MT|-target|-isysroot) shift ;;
        Z:*) inputs="$inputs $(unix "$1")" ;;
      esac
      shift
    done
    echo "$mode" >> "$CALL_LOG"
    cat $inputs > "$out"
    if [ -n "$dep" ]; then
      src=$(echo $inputs)
      # Shaders that #include "Common.h" depend on it.
      grep -q Common.h "$src" || { echo "dependencies: $src" > "$dep"; exit 0; }
      cat "$(dirname "$src")/Common.h" >> "$out"
      printf 'dependencies: %s \\\n  Z:%s\n' "$(echo "$src" | sed 's|/|\\|g')" "$(dirname "$src" | sed 's|/|\\|g')\\Common.h" > "$dep"
    fi
    """#.write(to: wine, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wine.path)
    setenv("XTOOL_WINE", wine.path, 1)
    setenv("CALL_LOG", log.path, 1)
    defer { unsetenv("XTOOL_WINE"); unsetenv("CALL_LOG") }

    let shaders = root.appendingPathComponent("Shaders.metal")
    let header = root.appendingPathComponent("Common.h")
    try "#include \"Common.h\"\nkernel void k() {}\n".write(to: shaders, atomically: true, encoding: .utf8)
    try "#define ONE 1\n".write(to: header, atomically: true, encoding: .utf8)
    let other = root.appendingPathComponent("Other.metal")
    try "kernel void o() {}\n".write(to: other, atomically: true, encoding: .utf8)

    let compiler = MetalCompiler(
        toolchain: toolchain, deploymentTarget: "17.0", warn: { _ in },
        cacheDirectory: root.appendingPathComponent("cache")
    )
    func build() async throws -> [String] {
        try? FileManager.default.removeItem(at: log)
        let app = root.appendingPathComponent("App.app")
        try? FileManager.default.removeItem(at: app)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try await compiler.compile(sources: [shaders, other], flags: ["-ffast-math"], into: app)
        #expect(FileManager.default.fileExists(atPath: app.appendingPathComponent("default.metallib").path))
        let calls = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        return calls.split(separator: "\n").map(String.init)
    }

    let first = try await build()
    #expect(first == ["compile", "compile", "link"])
    let unchanged = try await build()
    #expect(unchanged.isEmpty)
    // An included header changed: only the shader that includes it is compiled again, and
    // the library is relinked because that .air changed.
    try "#define ONE 2\n".write(to: header, atomically: true, encoding: .utf8)
    let headerChanged = try await build()
    #expect(headerChanged == ["compile", "link"])
    let again = try await build()
    #expect(again.isEmpty)
}
#endif
