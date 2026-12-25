import Foundation

/// The list of what a compiler supports, `share/swift/features.json`, which comes with every Swift toolchain.
///
/// SwiftBuild reads it to know which options it can pass, e.g. the package's name, without which
/// code with `package` access doesn't compile. The compilers here are libraries, without that file.
enum CompilerFeatures {
    /// Of Swift 6.2.4: lib/Option/features.json, then Clang's (clang/tools/driver/features.json)
    private static let first = [
        "experimental-skip-all-function-bodies", "experimental-allow-module-with-compiler-errors",
        "index-unit-output-path", "library-level", "emit-abi-descriptor", "no-warn-superfluous-index-unit-path",
        "empty-abi-descriptor", "enable-bare-slash-regex-updated", "emit-const-value-sidecar",
        "emit-extension-block-symbols", "package-name-if-supported", "const-extract-complete-metadata",
        "ld-path-driver-option", "compilation-caching", "emit-package-module-interface-path",
        "experimental-package-interface-load", "Isystem",
        "clang-index-unit-output-path", "clang-vfs-directory-remap", "clang-allow-pcm-with-compiler-errors",
        "clang-vfs-redirecting-with",
    ]
    /// Those that Swift 6.4 added
    private static let added = ["internal-import-bridging-header", "api-digester-Xcc", "debug-info-explicit-dependency"]

    private struct File: Encodable {
        struct Feature: Encodable { var name: String }
        var features: [Feature]
    }

    /// - Parameter toolchain: the SDK's `XcodeDefault.xctoolchain`
    static func write(isNewerCompiler: Bool, to toolchain: URL) throws {
        let file = toolchain.appendingPathComponent("usr/share/swift/features.json")
        let names = first + (isNewerCompiler ? added : [])
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        let data = try encoder.encode(File(features: names.map(File.Feature.init)))
        guard (try? Data(contentsOf: file)) != data else { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}
