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
        getCompiler: {
            guard let version = xcodeVersion(), DownloadedCompiler.isNeeded(forXcode: version) else { return }
            try await DownloadedCompiler.download()
        }
    )

    @concurrent
    private static func unpack(_ xip: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try prepareFolder()
        try DeviceSDK.install(
            xip: xip, bundle: bundle, headers: BuildLibrary.clangHeaders, version: "iphone=1",
            decompressor: .system, progress: progress
        )
    }

    static func xcodeVersion() -> String? { DeviceSDK.xcodeVersion(of: bundle) }
}
#else
extension SDKClient {
    static func xcodeVersion() -> String? { nil }
}
#endif
