import Dependencies
import Foundation

/// The iPhone SDK that this iPhone builds with.
struct InstalledSDK: Hashable, Sendable {
    var xcodeVersion: String?
    var size: Int
}

/// Gets Xcode's SDK onto this iPhone.
struct SDKClient: Sendable {
    /// Xcode versions whose SDK one of the compilers can read, newest first
    static let versions = ["27.3", "27.2", "26.6", "26.5", "26.4", "26.3", "26.2", "26.1", "26.0"]

    /// Where the SDK is, in the layout of the command line tool's `darwin.artifactbundle`
    static var bundle: URL { folder.appendingPathComponent("darwin.artifactbundle", isDirectory: true) }

    /// Xcode's `.xip` stays here until its SDK is unpacked.
    static var download: URL { folder.appendingPathComponent("Xcode.xip") }

    private static var folder: URL {
        URL.applicationSupportDirectory.appendingPathComponent("swiftpm/swift-sdks", isDirectory: true)
    }

    /// Makes the folder. It isn't part of the iPhone's backups: Apple has everything in it.
    static func prepareFolder() throws {
        var folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    var isAvailable: Bool
    /// A request for an Xcode version's `.xip`, with the Apple ID's access to it.
    var request: @Sendable (_ version: String, AppleAccount) async throws -> URLRequest
    /// Unpacks the SDK in an Xcode `.xip`, replacing the installed one. Reports from 0 to 1.
    var install: @Sendable (_ xip: URL, _ progress: @escaping @Sendable (Double) -> Void) async throws -> Void
    /// Downloads the compiler that the installed SDK needs, unless it's here or part of the app.
    var getCompiler: @Sendable () async throws -> Void

    @concurrent
    static func installed() async -> InstalledSDK? {
        guard FileManager.default.fileExists(atPath: bundle.path) else { return nil }
        var size = 0
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        let files = FileManager.default.enumerator(at: bundle, includingPropertiesForKeys: Array(keys))
        while let file = files?.nextObject() as? URL {
            size += (try? file.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0
        }
        return InstalledSDK(xcodeVersion: xcodeVersion(), size: size)
    }
}

extension SDKClient: DependencyKey {
    static let liveValue: SDKClient = {
        #if canImport(XcodeSDK) && canImport(XKit)
        .xcode
        #else
        SDKClient(
            isAvailable: false,
            request: { _, _ in throw SigningUnavailable() },
            install: { _, _ in throw SigningUnavailable() },
            getCompiler: {}
        )
        #endif
    }()
}

extension DependencyValues {
    var sdks: SDKClient {
        get { self[SDKClient.self] }
        set { self[SDKClient.self] = newValue }
    }
}
