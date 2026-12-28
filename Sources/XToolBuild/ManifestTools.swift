#if XTL_SWIFT_PACKAGES
import Foundation
import PackLib
import XToolPackages

/// Builds Package.swift files with the compiler library, for SwiftPM to load them into the app.
struct ManifestTools: Sendable {
    let library: CompilerLibrary
    let sdk: URL
    let resources: URL
    /// The library with PackageDescription, in a framework that also has its modules
    let description: URL
    let cache: URL
    /// iOS only loads libraries that are signed like the app.
    let sign: @Sendable (_ file: String) throws -> Void

    // The oldest iOS that the xtool app runs on, as in iOS/BuildEngine/version.env
    static let version = "26.0"
    private var target: String { "arm64-apple-ios\(Self.version)" }

    init(
        library: CompilerLibrary, sdk: DarwinSDK, toolchain: URL, description: URL, cache: URL,
        sign: @escaping @Sendable (_ file: String) throws -> Void
    ) throws {
        self.library = library
        self.resources = toolchain.appendingPathComponent("usr/lib/swift")
        self.description = description
        self.cache = cache
        self.sign = sign
        let sdks = sdk.developerDirectory.appendingPathComponent("Platforms/iPhoneOS.platform/Developer/SDKs")
        guard let name = try FileManager.default.contentsOfDirectory(atPath: sdks.path).sorted()
            .first(where: { $0.hasPrefix("iPhoneOS") && $0.hasSuffix(".sdk") })
        else { throw PackageLoader.Failure(description: "There's no iPhone SDK in \(sdks.path)") }
        self.sdk = sdks.appendingPathComponent(name)
    }

    /// The folder with the modules of `description`
    var modules: URL { description.deletingLastPathComponent().appendingPathComponent("Manifests") }

    var compiler: PackageLoader.ManifestCompiler {
        .init(
            targetInfo: {
                try run("swift-frontend", [
                    "-frontend", "-print-target-info", "-target", target, "-resource-dir", resources.path,
                ])
            },
            compile: compile
        )
    }

    private func compile(_ options: [String], to output: String) throws -> String {
        let object = output + ".o"
        defer { try? FileManager.default.removeItem(atPath: object) }
        let warnings = try run("swift-frontend", Self.compilerArguments(options) + [
            "-target", target, "-sdk", sdk.path, "-resource-dir", resources.path,
            "-module-cache-path", cache.appendingPathComponent("modules").path, "-o", object,
        ])
        try run("ld64.lld", [
            "-dylib", "-arch", "arm64", "-platform_version", "ios", Self.version, Self.version,
            "-syslibroot", sdk.path, "-L/usr/lib", "-L/usr/lib/swift",
            "-rpath", "/usr/lib/swift",
            "-rpath", description.deletingLastPathComponent().deletingLastPathComponent().path,
            object, description.path, "-lSystem", "-lobjc", "-o", output,
        ])
        try sign(output)
        return warnings
    }

    /// The compiler's own arguments for the ones that SwiftPM gives to swiftc: options, then the file.
    static func compilerArguments(_ options: [String]) -> [String] {
        ["-frontend", "-c", "-module-name", "main"] + options.dropLast() + ["-primary-file"] + options.suffix(1)
    }

    @discardableResult
    private func run(_ tool: String, _ arguments: [String]) throws -> String {
        let (status, output) = try library.run(tool, arguments)
        let text = String(decoding: output, as: UTF8.self)
        guard status == 0 else { throw PackageLoader.Failure(description: text) }
        return text
    }
}
#endif
