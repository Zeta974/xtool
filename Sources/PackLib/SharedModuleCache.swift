#if canImport(Subprocess)
import Crypto
import Foundation
import XUtils

/// Compiled modules of the iOS SDK, shared by all projects.
///
/// Apple ships its Swift frameworks as interfaces, which other compilers have to compile before
/// use (SwiftUI's alone takes long on a phone). Xcode keeps the result in
/// `DerivedData/ModuleCache.noindex`, for all projects. The build systems xtool runs keep it in
/// each project's build folder instead, so every new project, or clean build, starts over.
package enum SharedModuleCache {
    /// Caches of SDKs and compilers that weren't used for this long are deleted.
    private static let expiration: TimeInterval = 14 * 24 * 60 * 60

    /// The cache for this SDK and compiler, or `nil` if the build system's own should be used.
    package static func directory(sdk: DarwinSDK?) async throws -> URL? {
        #if os(macOS)
        // Xcode's toolchain comes with these modules compiled.
        return nil
        #else
        guard ProcessInfo.processInfo.environment["XTL_SHARED_MODULE_CACHE"] != "0",
              let sdk = try sdk ?? DarwinSDK.current() else { return nil }
        // The compiler checks each module it finds here against the SDK's files and its own
        // version, but it can't tell xtool's corrected compiler (DarwinFrontend) from the original.
        var compilers = [try await ToolRegistry.locate("swift-frontend")]
        if let toolset = try await DarwinFrontend.toolsetForAppleTargets() {
            compilers.append(toolset.deletingLastPathComponent().appendingPathComponent("bin/swiftc"))
        }
        let identities = [sdk.bundle.path, sdk.version] + compilers.map(\.fileIdentity)
        return try directory(identities: identities, in: XToolCache.directory.appendingPathComponent("ModuleCache"))
        #endif
    }

    static func directory(identities: [String], in root: URL, now: Date = Date()) throws -> URL {
        let digest = SHA256.hash(data: Data(identities.joined(separator: "\0").utf8))
        let name = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        let directory = root.appendingPathComponent(name, isDirectory: true)
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let lastUsed = directory.appendingPathComponent(".last-used")
        try Data().write(to: lastUsed)
        try fileManager.setAttributes([.modificationDate: now], ofItemAtPath: lastUsed.path)

        for other in try fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        where other.lastPathComponent != name {
            let stamp = other.appendingPathComponent(".last-used").path
            guard let date = (try? fileManager.attributesOfItem(atPath: stamp))?[.modificationDate] as? Date,
                  now.timeIntervalSince(date) > expiration else { continue }
            try? fileManager.removeItem(at: other)
        }
        return directory
    }
}
#endif
