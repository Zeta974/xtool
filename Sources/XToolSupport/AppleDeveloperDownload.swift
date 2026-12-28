import Foundation
import Subprocess
import XCLIUtils
import XKit
import XUtils

/// ``AppleDownloads`` with the Apple ID xtool is logged in with, and curl.
struct AppleDeveloperDownload {
    let appleID: String
    let downloads: AppleDownloads
    private let log: @Sendable (String) -> Void

    /// Throws if xtool isn't logged in with an Apple ID (App Store Connect keys can't download).
    init(log: @escaping @Sendable (String) -> Void = { d.out.print($0) }) throws {
        guard let token = try AuthToken.savedIfPresent(), case .xcode(let login) = token else {
            throw Console.Error("not logged in with an Apple ID (xtool auth login)")
        }
        appleID = login.appleID
        downloads = AppleDownloads(
            login: .init(adsid: login.adsid, token: login.token, expiry: login.expiry), log: log
        )
        self.log = log
    }

    /// Downloads a `https://download.developer.apple.com/...` file to `destination`, with
    /// curl's progress bar (these files are large: Xcode is several GB). Resumes a partial file.
    func download(_ url: URL, to destination: URL) async throws {
        let cookies = try await downloads.cookies(for: url)
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        log("Downloading \(destination.lastPathComponent)")
        let result = try await Subprocess.run(
            .name("curl"),
            arguments: [
                "-fL", "--retry", "3", "--progress-bar", "-C", "-",
                "--cookie", cookies,
                "-o", destination.path,
                url.absoluteString,
            ],
            output: .currentStandardError,
            error: .currentStandardError
        )
        guard result.terminationStatus.isSuccess else {
            throw Console.Error("downloading \(url.lastPathComponent) failed (\(result.terminationStatus))")
        }
    }
}
