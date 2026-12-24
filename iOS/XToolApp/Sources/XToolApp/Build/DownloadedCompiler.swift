import CryptoKit
import Dependencies
import Foundation
#if canImport(XKit)
import XKit

/// The second compiler, for SDKs that the one in the app can't read. It comes from this repo's
/// releases (iOS/CompilerEngine/versions-6.4.env), and this app signs it so that iOS loads it.
struct DownloadedCompiler: Sendable {
    /// Raise these together with a new release.
    static let version = "2.0.0"
    private static let checksum = "7b78c598637df212115d0b0c441a7e33e257b7532991ddd8fe4521650f9c3883"
    private static let release = URL(string: "https://github.com/Zeta974/xtool/releases/download")!
        .appendingPathComponent("compiler-engine-\(version)/XToolCompiler.xcframework.zip")

    /// The newest Xcode whose SDK the app's own compiler can read
    private static let newestIncluded = "26.3"

    static func isNeeded(forXcode version: String) -> Bool {
        version.compare(newestIncluded, options: .numeric) == .orderedDescending
    }

    private static let folder = URL.applicationSupportDirectory
        .appendingPathComponent("Compilers", isDirectory: true).appendingPathComponent(version, isDirectory: true)
    private static let framework = folder.appendingPathComponent("XToolCompiler.framework", isDirectory: true)

    static var library: URL { framework.appendingPathComponent("XToolCompiler") }
    static var isInstalled: Bool { FileManager.default.fileExists(atPath: library.path) }

    // MARK: - Download

    @concurrent
    static func download() async throws {
        guard !isInstalled else { return }
        @Dependency(\.zipCompressor) var zip
        let files = FileManager.default
        let (archive, response) = try await URLSession.shared.download(from: release)
        defer { try? files.removeItem(at: archive) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard status == 200 else { throw BackgroundDownload.Refused(status: status) }
        let digest = SHA256.hash(data: try Data(contentsOf: archive, options: .mappedIfSafe))
        guard digest.map({ String(format: "%02x", $0) }).joined() == checksum else {
            throw BuildLibrary.Failure(
                errorDescription: String(localized: "The downloaded compiler is damaged. Try again.")
            )
        }

        try? files.removeItem(at: folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var all = folder.deletingLastPathComponent()
        try all.setResourceValues(values)
        let unpacked = folder.appendingPathComponent("unpacked", isDirectory: true)
        defer { try? files.removeItem(at: unpacked) }
        try await zip.decompress(file: archive, in: unpacked) { _ in }
        try files.moveItem(
            at: unpacked.appendingPathComponent("XToolCompiler.xcframework/ios-arm64/XToolCompiler.framework"),
            to: framework
        )
    }

    // MARK: - Use

    /// Makes the compiler and the SDK ready for each other.
    @concurrent
    static func prepare(certificates: [Data]) async throws {
        try await download()
        try sign(certificates: certificates)
        try installHeaders()
    }

    /// Only once for each installation of xtool, whose certificate may be a new one.
    private static func sign(certificates: [Data]) throws {
        guard let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let current = try? Data(contentsOf: profile) else { throw RunningAppSigner.Error.noProfile }
        let signedFor = folder.appendingPathComponent("signed-for.mobileprovision")
        guard (try? Data(contentsOf: signedFor)) != current else { return }
        try RunningAppSigner(certificates: certificates).sign(library: library)
        try current.write(to: signedFor, options: .atomic)
    }

    /// Clang's own headers have to fit the compiler. The SDK comes with those of the app's compiler.
    private static func installHeaders() throws {
        let files = FileManager.default
        let marker = SDKClient.bundle.appendingPathComponent("compiler-version.txt")
        guard (try? String(contentsOf: marker, encoding: .utf8)) != version else { return }
        let include = SDKClient.bundle.appendingPathComponent(
            "Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/clang/include", isDirectory: true
        )
        try? files.removeItem(at: include)
        try files.copyItem(at: framework.appendingPathComponent("clang/include"), to: include)
        try Data(version.utf8).write(to: marker, options: .atomic)
    }
}
#endif
