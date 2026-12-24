import Foundation
#if canImport(XcodeSDK) && canImport(XKit)
import XcodeSDK
import XKit

extension SDKClient {
    static let xcode = SDKClient(
        isAvailable: true,
        request: { version, account in
            let downloads = AppleDownloads(login: account.loginToken)
            let url = try await downloads.url(forXcode: version)
            var request = URLRequest(url: url)
            request.httpShouldHandleCookies = false
            request.setValue(try await downloads.cookies(for: url), forHTTPHeaderField: "Cookie")
            return request
        },
        install: { xip, progress in try await unpack(xip, progress: progress) },
        getCompiler: { version in
            guard BuildEngine.needsOtherCompiler(xcode: version) else { return }
            try await DownloadedCompiler.download()
        }
    )

    @concurrent
    private static func unpack(
        _ xip: URL, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> InstalledSDK {
        try prepareFolders()
        let files = FileManager.default
        let new = folder.appendingPathComponent(newName, isDirectory: true)
        try? files.removeItem(at: new)
        defer { try? files.removeItem(at: new) }
        try DeviceSDK.install(
            xip: xip, bundle: InstalledSDK.bundle(in: new), headers: BuildLibrary.clangHeaders, version: "iphone=1",
            decompressor: .system, progress: progress
        )

        let version = xcodeVersion(of: InstalledSDK.bundle(in: new))
        for old in await installed() where old.xcodeVersion == version { try files.removeItem(at: old.bundle) }
        let folder = folder.appendingPathComponent(version ?? "Xcode", isDirectory: true)
        try? files.removeItem(at: folder)
        try files.moveItem(at: new, to: folder)
        guard let sdk = installed(in: folder) else { throw CocoaError(.fileReadNoSuchFile) }
        return sdk
    }

    static func xcodeVersion(of bundle: URL) -> String? { DeviceSDK.xcodeVersion(of: bundle) }
}
#else
extension SDKClient {
    static func xcodeVersion(of bundle: URL) -> String? { nil }
}
#endif
