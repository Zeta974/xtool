import Foundation

/// Build settings that the SDK's toolchain imposes on every project, `ToolchainInfo.plist`.
///
/// SwiftPM leaves the choice of the program that links an app to SwiftBuild, which takes `swiftc`
/// for Swift code. That one starts other programs, which iOS doesn't allow. Xcode links apps with
/// `clang`, which is also what Xcode projects ask for.
///
/// Swift files are compiled in as many batches per module as compilers can run at the same time.
/// SwiftBuild asks for one batch per processor core, and each has to load the SDK's modules again.
enum ToolchainSettings {
    private struct Info: Encodable {
        /// The one SwiftBuild makes up for a toolchain without this file
        var identifier = "org.swift.XcodeDefault.xctoolchain"
        var overrides: [String: String]

        private enum CodingKeys: String, CodingKey {
            case identifier = "Identifier"
            case overrides = "OverrideBuildSettings"
        }
    }

    /// - Parameters:
    ///   - jobs: How many compilers run at the same time
    ///   - toolchain: the SDK's `XcodeDefault.xctoolchain`
    static func write(jobs: Int, to toolchain: URL) throws {
        let file = toolchain.appendingPathComponent("ToolchainInfo.plist")
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        let data = try encoder.encode(Info(overrides: [
            "LINKER_DRIVER": "clang",
            "OTHER_SWIFT_FLAGS": "$(inherited) -driver-batch-count \(max(jobs, 2))",
            // As in Xcode's SDKs for devices. The others hold the entitlements in the program itself.
            "ENTITLEMENTS_DESTINATION": "Signature",
        ]))
        guard (try? Data(contentsOf: file)) != data else { return }
        try FileManager.default.createDirectory(at: toolchain, withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}
