#if canImport(Subprocess)
import Foundation
import Crypto
import Subprocess
import XUtils

/// Compiles a product's Metal shaders into `default.metallib`, like Xcode's CompileMetalFile
/// and MetalLink steps:
///
///     metal -c -target air64-apple-ios<min> -isysroot <SDK> <flags> <file>.metal -o <file>.air
///     metal -target air64-apple-ios<min> -isysroot <SDK> -o default.metallib <files>.air
struct MetalCompiler: Sendable {
    var toolchain = MetalToolchain()
    var deploymentTarget: String
    var simulator = false
    /// The iOS SDK to compile against (Xcode passes it too: it's recorded in each .air).
    var sdk: URL?
    /// Record this SDK version in the shaders instead of the SDK's own (xtool's SDK matching).
    var sdkVersionOverride: String?
    var warn: @Sendable (String) -> Void = { stderrPrint("warning: \($0)") }

    /// Xcode's default flags for a configuration when the project sets none:
    /// MTL_FAST_MATH = YES, MTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE (Debug) / NO (Release).
    static func defaultFlags(configuration: BuildConfiguration) -> [String] {
        switch configuration {
        case .debug: ["-gline-tables-only", "-frecord-sources", "-ffast-math"]
        case .release: ["-ffast-math"]
        }
    }

    /// Where .air files, dependency lists and the linked library are kept between builds, so
    /// an unchanged shader isn't compiled again (like Xcode's incremental builds). `nil`
    /// compiles everything in a temporary folder.
    var cacheDirectory: URL?

    func compile(sources: [URL], flags: [String], into productDir: URL) async throws {
        guard !sources.isEmpty else { return }
        guard toolchain.isInstalled else {
            throw StringError("""
            This app has \(sources.count) Metal shader file(s) (\(sources.map(\.lastPathComponent).joined(separator: ", "))). \
            \(MetalToolchain.notInstalledMessage)
            """)
        }
        let temporary = try TemporaryDirectory(name: "metal")
        let work = cacheDirectory ?? temporary.url
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let toolchainID = try await toolchainIdentity(cache: work)
        Self.warnAboutParity(version: toolchainID.version, warn: warn)

        let shimSDK = try sdk.map { try sysroot(for: $0, in: work.appendingPathComponent("sdk")) }
        let common = ["-target", "air64-apple-ios\(deploymentTarget)\(simulator ? "-simulator" : "")"]
            + (shimSDK.map { ["-isysroot", toolchain.windowsPath($0)] } ?? [])
        let windowsFlags = flags.map(toolchain.windowsFlag)

        var usedNames: Set<String> = []
        let names = sources.map { source in
            var name = source.deletingPathExtension().lastPathComponent
            while !usedNames.insert(name.lowercased()).inserted { name += "_" }
            return name
        }
        // Each one runs in its own Wine process, which takes a lot of memory.
        let maxConcurrency = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
        let compiled = try await Array(sources.enumerated()).concurrentMap(maxConcurrency: maxConcurrency) { index, source in
            let name = names[index]
            let air = work.appendingPathComponent("\(name).air")
            let depfile = work.appendingPathComponent("\(name).d")
            let stamp = work.appendingPathComponent("\(name).air.key")
            let arguments = ["-c"] + common + windowsFlags + [
                toolchain.windowsPath(source), "-o", toolchain.windowsPath(air),
                "-MMD", "-MT", "dependencies", "-MF", toolchain.windowsPath(depfile),
            ]
            let inputs = [toolchainID.key] + arguments
            if FileManager.default.fileExists(atPath: air.path),
               let key = Self.key(inputs, files: [source] + Self.dependencies(in: depfile)),
               (try? String(contentsOf: stamp, encoding: .utf8)) == key {
                return (air: air, isUpToDate: true)
            }
            try? FileManager.default.removeItem(at: stamp)
            try await run(
                arguments,
                what: source.lastPathComponent,
                label: "Compiling Metal \(index + 1)/\(sources.count): \(source.lastPathComponent)"
            )
            if let key = Self.key(inputs, files: [source] + Self.dependencies(in: depfile)) {
                try? key.write(to: stamp, atomically: true, encoding: .utf8)
            }
            return (air: air, isUpToDate: false)
        }
        let airFiles = compiled.map(\.air)
        let upToDate = compiled.count(where: \.isUpToDate)

        let library = productDir.appendingPathComponent("default.metallib")
        try? FileManager.default.removeItem(at: library)
        let linked = work.appendingPathComponent("default.metallib")
        let linkStamp = work.appendingPathComponent("default.metallib.key")
        let linkArguments = common + ["-o", toolchain.windowsPath(linked)] + airFiles.map(toolchain.windowsPath)
        let linkKey = Self.key([toolchainID.key] + linkArguments, files: airFiles)
        if FileManager.default.fileExists(atPath: linked.path), let linkKey,
           (try? String(contentsOf: linkStamp, encoding: .utf8)) == linkKey {
            stderrPrint("[Metal] \(upToDate) shader file(s) and default.metallib up to date")
        } else {
            try? FileManager.default.removeItem(at: linkStamp)
            try await run(linkArguments, what: "default.metallib", label: "Linking default.metallib")
            if let linkKey { try? linkKey.write(to: linkStamp, atomically: true, encoding: .utf8) }
        }
        try FileManager.default.copyItem(at: linked, to: library)
    }

    /// The compiler's identity (its version, plus metal.exe's size and date so a reinstall
    /// counts as a change) without starting Wine when nothing changed.
    private func toolchainIdentity(cache: URL) async throws -> (key: String, version: String) {
        #if os(macOS)
        let version = try await toolchain.version()
        return (version, version)
        #else
        let attributes = try FileManager.default.attributesOfItem(atPath: toolchain.metalExecutable.path)
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        let date = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let fileID = "\(toolchain.metalExecutable.path) \(size) \(date)"
        let saved = cache.appendingPathComponent("toolchain")
        if let lines = try? String(contentsOf: saved, encoding: .utf8).split(separator: "\n", maxSplits: 1),
           lines.count == 2, lines[0] == fileID {
            return (fileID, String(lines[1]))
        }
        let version = try await toolchain.version()
        try? "\(fileID)\n\(version)".write(to: saved, atomically: true, encoding: .utf8)
        return (fileID, version)
        #endif
    }

    /// A digest of the arguments and the contents of the files; `nil` if a file can't be read.
    static func key(_ inputs: [String], files: [URL]) -> String? {
        var hasher = SHA256()
        for input in inputs { hasher.update(data: Data((input + "\0").utf8)) }
        for file in files {
            guard let data = try? Data(contentsOf: file) else { return nil }
            hasher.update(data: Data((file.path + "\0").utf8))
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The headers a shader included, from metal's dependency file (`-MMD`). Paths are as
    /// metal.exe wrote them (`Z:\dir\file.h`, or Unix paths on macOS); headers of the Metal
    /// toolchain itself (on `C:`) are covered by the toolchain's identity instead.
    static func dependencies(in depfile: URL) -> [URL] {
        guard let text = try? String(contentsOf: depfile, encoding: .utf8),
              let colon = text.range(of: ": ") else { return [] }
        let body = text[colon.upperBound...]
            .replacingOccurrences(of: "\\\r\n", with: " ")
            .replacingOccurrences(of: "\\\n", with: " ")
            .replacingOccurrences(of: "\\ ", with: "\u{0}")
        return body.split(whereSeparator: \.isWhitespace).compactMap { token in
            let path = token.replacingOccurrences(of: "\u{0}", with: " ")
            if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
            guard path.count > 2, path.uppercased().hasPrefix("Z:") else { return nil }
            return URL(fileURLWithPath: String(path.dropFirst(2)).replacingOccurrences(of: "\\", with: "/"))
        }
    }

    private func run(_ arguments: [String], what: String, label: String) async throws {
        let config = try await toolchain.metalCommand(arguments)
        // No running clock: other shaders and the Swift compiler report progress at the same time.
        let start = ContinuousClock.now
        let result = try await Subprocess.run(config, output: .data(limit: .max), error: .data(limit: .max))
        let duration = ProgressLine.format(ContinuousClock.now - start)
        ProgressLine(label: label)
            .finish(result.terminationStatus.isSuccess ? "done in \(duration)" : "failed after \(duration)")
        let output = String(decoding: result.standardOutput + result.standardError, as: UTF8.self)
            .split(separator: "\n")
            .filter { !$0.hasPrefix("starting FEX") } // Hangover's banner
            .joined(separator: "\n")
        guard result.terminationStatus.isSuccess else {
            throw StringError("Metal compiler failed on \(what) (\(result.terminationStatus)):\n\(output)")
        }
        if !output.isEmpty { stderrPrint(output) }
    }

    /// The SDK to pass as `-isysroot`. metal records the SDK's version (from SDKSettings.json)
    /// in each .air; when xtool builds as if with another SDK version, a stand-in SDK that
    /// links to the real one's contents but states that version is used instead.
    func sysroot(for sdk: URL, in work: URL) throws -> URL {
        guard let sdkVersionOverride else { return sdk }
        let fileManager = FileManager.default
        let platform = simulator ? "iPhoneSimulator" : "iPhoneOS"
        let shim = work.appendingPathComponent("\(platform)\(sdkVersionOverride).sdk", isDirectory: true)
        try? fileManager.removeItem(at: shim)
        try fileManager.createDirectory(at: shim, withIntermediateDirectories: true)
        for name in try fileManager.contentsOfDirectory(atPath: sdk.path)
        where name != "SDKSettings.json" && name != "SDKSettings.plist" {
            try fileManager.createSymbolicLink(
                at: shim.appendingPathComponent(name),
                withDestinationURL: sdk.appendingPathComponent(name)
            )
        }
        let settingsURL = sdk.appendingPathComponent("SDKSettings.json")
        var settings = (try? JSONSerialization.jsonObject(with: Data(contentsOf: settingsURL))) as? [String: Any]
            ?? [:]
        settings["Version"] = sdkVersionOverride
        settings["CanonicalName"] = "\(platform.lowercased())\(sdkVersionOverride)"
        try JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys])
            .write(to: shim.appendingPathComponent("SDKSettings.json"))
        return shim
    }

    /// Xcode's Metal toolchain as of December 2026 (Xcode 26: `xcodebuild -downloadComponent metalToolchain`).
    static let knownXcodeMetalVersion = "32023.864"

    private static let parityWarning = ParityWarningOnce()

    static func warnAboutParity(version: String, warn: @Sendable (String) -> Void) {
        #if !os(macOS)
        let number = version.firstMatch(of: /version ([0-9.]+)/).map { String($0.1) } ?? version
        guard number != knownXcodeMetalVersion, parityWarning.claim() else { return }
        warn("""
        Metal shaders are compiled with Apple's Windows Metal toolchain \(number). Xcode uses its own \
        Metal toolchain (\(knownXcodeMetalVersion) for Xcode 26), and its version is recorded in \
        default.metallib, so the file isn't byte-identical to Xcode's (the shader code is the same). \
        Install a "Metal Developer Tools for Windows" release matching Xcode's to close the gap.
        """)
        #endif
    }
}

private final class ParityWarningOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
#endif
