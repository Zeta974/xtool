import Foundation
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

    func compile(sources: [URL], flags: [String], into productDir: URL) async throws {
        guard !sources.isEmpty else { return }
        guard toolchain.isInstalled else {
            throw StringError("""
            This app has \(sources.count) Metal shader file(s) (\(sources.map(\.lastPathComponent).joined(separator: ", "))). \
            \(MetalToolchain.notInstalledMessage)
            """)
        }
        let version = try await toolchain.version()
        Self.warnAboutParity(version: version, warn: warn)

        let work = try TemporaryDirectory(name: "metal")
        let workURL = work.url
        let shimSDK = try sdk.map { try sysroot(for: $0, in: workURL) }
        var common = ["-target", "air64-apple-ios\(deploymentTarget)\(simulator ? "-simulator" : "")"]
        if let shimSDK { common += ["-isysroot", toolchain.windowsPath(shimSDK)] }
        let windowsFlags = flags.map(windowsFlag)

        var airFiles: [URL] = []
        var usedNames: Set<String> = []
        for (index, source) in sources.enumerated() {
            var name = source.deletingPathExtension().lastPathComponent
            while !usedNames.insert(name.lowercased()).inserted { name += "_" }
            let air = workURL.appendingPathComponent("\(name).air")
            let arguments = ["-c"] + common + windowsFlags + [toolchain.windowsPath(source), "-o", toolchain.windowsPath(air)]
            try await run(
                arguments,
                what: source.lastPathComponent,
                label: "Compiling Metal \(index + 1)/\(sources.count): \(source.lastPathComponent)"
            )
            airFiles.append(air)
        }
        let library = productDir.appendingPathComponent("default.metallib")
        try? FileManager.default.removeItem(at: library)
        try await run(
            common + ["-o", toolchain.windowsPath(library)] + airFiles.map(toolchain.windowsPath),
            what: "default.metallib",
            label: "Linking default.metallib"
        )
    }

    private func run(_ arguments: [String], what: String, label: String) async throws {
        let config = try await toolchain.metalCommand(arguments)
        let result = try await ProgressLine(label: label).timed {
            try await Subprocess.run(config, output: .data(limit: .max), error: .data(limit: .max))
        }
        let output = String(decoding: result.standardOutput + result.standardError, as: UTF8.self)
            .split(separator: "\n")
            .filter { !$0.hasPrefix("starting FEX") } // Hangover's banner
            .joined(separator: "\n")
        guard result.terminationStatus.isSuccess else {
            throw StringError("Metal compiler failed on \(what) (\(result.terminationStatus)):\n\(output)")
        }
        if !output.isEmpty { stderrPrint(output) }
    }

    /// Paths in `-I`, `-F`, `-include` style flags must be Windows paths for metal.exe.
    private func windowsFlag(_ flag: String) -> String {
        for prefix in ["-I", "-F", "-iquote", "-isystem"] where flag.hasPrefix(prefix + "/") {
            return prefix + toolchain.windowsPath(URL(fileURLWithPath: String(flag.dropFirst(prefix.count))))
        }
        if flag.hasPrefix("/") { return toolchain.windowsPath(URL(fileURLWithPath: flag)) }
        return flag
    }

    /// The SDK to pass as `-isysroot`. metal records the SDK's version (from SDKSettings.json)
    /// in each .air; when xtool builds as if with another SDK version, a stand-in SDK that
    /// links to the real one's contents but states that version is used instead.
    func sysroot(for sdk: URL, in work: URL) throws -> URL {
        guard let sdkVersionOverride else { return sdk }
        let fileManager = FileManager.default
        let platform = simulator ? "iPhoneSimulator" : "iPhoneOS"
        let shim = work.appendingPathComponent("\(platform)\(sdkVersionOverride).sdk", isDirectory: true)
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
