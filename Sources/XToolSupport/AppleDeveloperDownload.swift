import Foundation
import Dependencies
import Subprocess
import XCLIUtils
import XKit
import XUtils

/// Downloads from Apple's developer downloads site (`download.developer.apple.com`, what
/// developer.apple.com/download/all links to) with the Apple ID xtool is logged in with.
///
/// The site normally wants a web login (the `myacinfo` cookie, then `ADCDownloadAuth`), which is
/// a separate sign-in with its own 2FA; that's how xcodes does it. Here Xcode's own login token
/// (GrandSlam: what xtool signs apps with, from `xtool auth login`) is sent in its place, on the
/// same endpoints. Whether Apple accepts it is not verified yet: every step throws a clear
/// error when Apple refuses, so callers can fall back to the browser.
struct AppleDeveloperDownload {
    struct Download: Decodable, Sendable {
        var name: String
        var dateModified: String?
        var files: [File]?
        struct File: Decodable, Sendable {
            var filename: String?
            var remotePath: String?
        }
    }

    private struct DownloadList: Decodable {
        var downloads: [Download]?
    }

    let appleID: String
    private let login: AuthToken.Xcode
    var log: (String) -> Void

    /// Throws if xtool isn't logged in with an Apple ID (App Store Connect keys can't download).
    init(log: @escaping (String) -> Void = { d.out.print($0) }) throws {
        guard let token = try AuthToken.savedIfPresent(), case .xcode(let login) = token else {
            throw Console.Error("not logged in with an Apple ID (xtool auth login)")
        }
        self.login = login
        self.appleID = login.appleID
        self.log = log
    }

    private func request(_ method: HTTPRequest.Method, _ url: URL) async throws -> HTTPRequest {
        @Dependency(\.anisetteDataProvider) var anisetteProvider
        let anisette = try await anisetteProvider.fetchAnisetteData()
        var request = HTTPRequest(method: method, url: url)
        request.headerFields[.userAgent] = "Xcode"
        request.headerFields[.accept] = "application/json, text/plain, */*"
        request.headerFields[.init(DeviceInfo.xcodeVersionKey)!] = DeviceInfo.xcodeVersion
        request.headerFields[.init("X-Apple-App-Info")!] = AppTokenKey.xcode.rawValue
        request.headerFields[.init("X-Apple-I-Identity-Id")!] = login.adsid
        request.headerFields[.init("X-Apple-GS-Token")!] = login.token
        for (key, value) in anisette.dictionary {
            request.headerFields[.init(key)!] = value
        }
        return request
    }

    /// Everything developer.apple.com/download/all lists (Xcode, Command Line Tools, Metal, ...).
    func listDownloads() async throws -> [Download] {
        @Dependency(\.httpClient) var httpClient
        let url = URL(string: "https://developer.apple.com/services-account/QH65B2/downloadws/listDownloads.action")!
        let (response, body) = try await httpClient.makeRequest(
            try await request(.post, url), body: Data(), requireHTTPSuccess: false
        )
        guard response.status.kind == .successful,
              let downloads = (try? JSONDecoder().decode(DownloadList.self, from: body))?.downloads else {
            throw Console.Error("Apple's download list refused the Apple ID login token (HTTP \(response.status.code))")
        }
        return downloads
    }

    /// The `ADCDownloadAuth` cookie for a file, e.g. `/Developer_Tools/Xcode_26.3/Xcode_26.3.xip`.
    func downloadCookie(forPath path: String) async throws -> String {
        @Dependency(\.httpClient) var httpClient
        var components = URLComponents(string: "https://developerservices2.apple.com/services/download")!
        components.queryItems = [URLQueryItem(name: "path", value: path)]
        let (response, _) = try await httpClient.makeRequest(
            try await request(.get, components.url!), requireHTTPSuccess: false
        )
        let cookie = response.headerFields[values: .setCookie].lazy
            .compactMap { $0.split(separator: ";").first }
            .first { $0.hasPrefix("ADCDownloadAuth=") }
        guard let cookie else {
            throw Console.Error("Apple didn't give a download cookie for the Apple ID login token (HTTP \(response.status.code))")
        }
        return String(cookie)
    }

    /// Downloads a `https://download.developer.apple.com/...` file to `destination`, with
    /// curl's progress bar (these files are large: Xcode is several GB). Resumes a partial file.
    func download(_ url: URL, to destination: URL) async throws {
        guard url.host == "download.developer.apple.com" else {
            throw Console.Error("not a download.developer.apple.com URL: \(url)")
        }
        let cookie = try await downloadCookie(forPath: url.path)
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        log("Downloading \(destination.lastPathComponent)")
        let result = try await Subprocess.run(
            .name("curl"),
            arguments: [
                "-fL", "--retry", "3", "--progress-bar", "-C", "-",
                "--cookie", cookie,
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
