import Dependencies
import Foundation

/// An iPhone SDK that this iPhone can build with.
struct InstalledSDK: Hashable, Sendable, Identifiable {
    var xcodeVersion: String?
    var size: Int
    /// The folder that has only this SDK, for the build engine's `configurationDirectory`
    var folder: URL

    var id: String { xcodeVersion ?? folder.lastPathComponent }
    var name: String { xcodeVersion.map { "Xcode \($0)" } ?? "Xcode" }
    var bundle: URL { Self.bundle(in: folder) }

    /// Where the SDK is in its folder, in the layout of the command line tool's `darwin.artifactbundle`
    static func bundle(in folder: URL) -> URL {
        folder.appendingPathComponent("swiftpm/swift-sdks/darwin.artifactbundle", isDirectory: true)
    }
}

/// Gets Xcode's SDK onto this iPhone.
struct SDKClient: Sendable {
    /// Xcode versions whose SDK one of the compilers can read, newest first
    static let versions = ["27.3", "27.2", "26.6", "26.5", "26.4", "26.3", "26.2", "26.1", "26.0"]

    /// Xcode's `.xip` stays here until its SDK is unpacked.
    static var download: URL { support.appendingPathComponent("swiftpm/swift-sdks/Xcode.xip") }

    /// Has a folder for each SDK, named after its Xcode version.
    static var folder: URL { support.appendingPathComponent("SDKs", isDirectory: true) }

    /// Older versions of the app kept their only SDK right in here.
    private static var support: URL { .applicationSupportDirectory }

    /// Makes the folders. They aren't part of the iPhone's backups: Apple has everything in them.
    static func prepareFolders() throws {
        for var folder in [folder, download.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        }
    }

    var isAvailable: Bool
    /// A request for an Xcode version's `.xip`, with the Apple ID's access to it.
    var request: @Sendable (_ version: String, AppleAccount) async throws -> URLRequest
    /// Unpacks the SDK in an Xcode `.xip`, replacing one of the same version. Reports from 0 to 1.
    var install: @Sendable (_ xip: URL, _ progress: @escaping @Sendable (Double) -> Void) async throws -> InstalledSDK
    /// Downloads the compiler that an Xcode version's SDK needs, unless it's here or part of the app.
    var getCompiler: @Sendable (_ version: String?) async throws -> Void

    /// Newest first
    @concurrent
    static func installed() async -> [InstalledSDK] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let folders = [support] + names.filter { $0 != newName }.map {
            folder.appendingPathComponent($0, isDirectory: true)
        }
        return folders.compactMap(installed(in:)).sorted {
            $0.id.compare($1.id, options: .numeric) == .orderedDescending
        }
    }

    /// What an SDK's folder is called until it's complete
    static let newName = "new"

    static func installed(in folder: URL) -> InstalledSDK? {
        let bundle = InstalledSDK.bundle(in: folder)
        guard FileManager.default.fileExists(atPath: bundle.path) else { return nil }
        var size = 0
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        let files = FileManager.default.enumerator(at: bundle, includingPropertiesForKeys: Array(keys))
        while let file = files?.nextObject() as? URL {
            size += (try? file.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0
        }
        return InstalledSDK(xcodeVersion: xcodeVersion(of: bundle), size: size, folder: folder)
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
            getCompiler: { _ in }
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
