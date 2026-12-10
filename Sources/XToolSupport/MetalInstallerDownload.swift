import Foundation
import Dependencies
import PackLib
import Subprocess
import XCLIUtils
import XKit
import XUtils

/// Gets Apple's "Metal Developer Tools for Windows" installer when `xtool metal-toolchain install`
/// is given no path.
///
/// 1. With the Apple ID xtool is logged in with (`xtool auth`): Apple's downloads site normally
///    wants a web login (the `myacinfo` cookie, then `ADCDownloadAuth`), which is a separate
///    sign-in with its own 2FA. Xcode's own login token (GrandSlam, what xtool signs with) is
///    tried in its place: it lists the downloads, asks for the download cookie and fetches the
///    newest installer. If Apple doesn't accept that token, xtool says so and goes to step 2.
/// 2. In the browser: xtool uses an installer already in the Downloads folder, or opens the
///    download page and waits for the installer to appear there,
///    then installs it.
struct MetalInstallerDownload {
    static let pageURL = "https://developer.apple.com/download/all/?q=metal%20developer%20tools%20for%20windows"

    var log: (String) -> Void

    func fetch(into directory: URL, useAppleID: Bool) async throws -> URL {
        if useAppleID {
            do {
                return try await fetchWithAppleID(into: directory)
            } catch {
                log("""
                Couldn't download it with your xtool Apple ID login: \(error)
                Falling back to the browser.
                """)
            }
        }
        return try await waitForBrowserDownload()
    }

    // MARK: - Apple ID

    private struct Download: Decodable {
        var name: String
        var dateModified: String?
        var files: [File]?
        struct File: Decodable {
            var filename: String?
            var remotePath: String?
        }
    }

    private struct DownloadList: Decodable {
        var downloads: [Download]?
        var resultCode: Int?
        var resultString: String?
    }

    func fetchWithAppleID(into directory: URL) async throws -> URL {
        guard let token = try AuthToken.savedIfPresent(), case .xcode(let login) = token else {
            throw Console.Error("not logged in with an Apple ID (xtool auth login)")
        }
        @Dependency(\.httpClient) var httpClient
        @Dependency(\.anisetteDataProvider) var anisetteProvider
        let anisette = try await anisetteProvider.fetchAnisetteData()

        func request(_ method: HTTPRequest.Method, _ url: String) -> HTTPRequest {
            var request = HTTPRequest(method: method, url: URL(string: url)!)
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

        // 1. The list of downloads (what developer.apple.com/download/all shows).
        log("Looking up Metal Developer Tools for Windows with your Apple ID (\(login.appleID))")
        let (listResponse, listBody) = try await httpClient.makeRequest(
            request(.post, "https://developer.apple.com/services-account/QH65B2/downloadws/listDownloads.action"),
            body: Data(),
            requireHTTPSuccess: false
        )
        guard listResponse.status.kind == .successful,
              let list = try? JSONDecoder().decode(DownloadList.self, from: listBody),
              let downloads = list.downloads else {
            throw Console.Error("Apple's download list refused the login token (HTTP \(listResponse.status.code))")
        }
        let candidates = downloads.filter {
            $0.name.localizedCaseInsensitiveContains("metal developer tools")
                && $0.name.localizedCaseInsensitiveContains("windows")
        }
        guard let newest = candidates.max(by: { Self.version(in: $0.name) < Self.version(in: $1.name) }),
              let file = newest.files?.first(where: { $0.remotePath?.lowercased().hasSuffix(".exe") == true }),
              let remotePath = file.remotePath else {
            throw Console.Error("no Metal Developer Tools for Windows installer in Apple's download list")
        }
        log("Found \(newest.name)")

        // 2. The download cookie, as xcodes gets it (with Xcode's token instead of a web login).
        let encodedPath = remotePath.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? remotePath
        let (authResponse, _) = try await httpClient.makeRequest(
            request(.get, "https://developerservices2.apple.com/services/download?path=\(encodedPath)"),
            requireHTTPSuccess: false
        )
        let cookies = authResponse.headerFields[values: .setCookie]
        guard let cookie = cookies.lazy.compactMap({ $0.split(separator: ";").first })
            .first(where: { $0.hasPrefix("ADCDownloadAuth=") }) else {
            throw Console.Error("Apple didn't give a download cookie for the login token (HTTP \(authResponse.status.code))")
        }

        // 3. The installer itself (large: curl shows a progress bar).
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = file.filename ?? URL(fileURLWithPath: remotePath).lastPathComponent
        let destination = directory.appendingPathComponent(name)
        log("Downloading \(name)")
        let result = try await Subprocess.run(
            .name("curl"),
            arguments: [
                "-fL", "--retry", "3", "--progress-bar",
                "--cookie", String(cookie),
                "-o", destination.path,
                "https://download.developer.apple.com\(remotePath)",
            ],
            output: .currentStandardError,
            error: .currentStandardError
        )
        guard result.terminationStatus.isSuccess else {
            try? FileManager.default.removeItem(at: destination)
            throw Console.Error("download failed (\(result.terminationStatus))")
        }
        return destination
    }

    static func version(in name: String) -> [Int] {
        guard let match = name.firstMatch(of: /(\d+(?:\.\d+)*)/) else { return [] }
        return match.1.split(separator: ".").compactMap { Int($0) }
    }

    // MARK: - Browser

    /// Folders browsers save to: Android's Download (Termux: ~/storage/downloads), ~/Downloads.
    static func downloadFolders() -> [URL] {
        let home = FileManager.default.xtoolHomeDirectory
        let candidates = [
            URL(fileURLWithPath: "/sdcard/Download"),
            URL(fileURLWithPath: "/storage/emulated/0/Download"),
            home.appendingPathComponent("storage/downloads"),
            home.appendingPathComponent("Downloads"),
        ]
        var seen: Set<String> = []
        return candidates.filter {
            let resolved = $0.resolvingSymlinksInPath().path
            return FileManager.default.isReadableFile(atPath: $0.path) && seen.insert(resolved).inserted
        }
    }

    static func installers(in folders: [URL]) -> [URL: Date] {
        var found: [URL: Date] = [:]
        for folder in folders {
            let items = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.contentModificationDateKey]
            )) ?? []
            for item in items where item.pathExtension.lowercased() == "exe"
                && item.lastPathComponent.localizedCaseInsensitiveContains("metal") {
                found[item] = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
            }
        }
        return found
    }

    func waitForBrowserDownload() async throws -> URL {
        let folders = Self.downloadFolders()
        guard !folders.isEmpty else {
            throw Console.Error("""
            Download the installer from \(Self.pageURL) and run: xtool metal-toolchain install <path to .exe>
            (On Termux, run termux-setup-storage first so xtool can see your Download folder.)
            """)
        }
        let before = Self.installers(in: folders)
        if let existing = before.max(by: { $0.value < $1.value })?.key {
            log("Using \(existing.path)")
            return existing
        }
        log("""
        Opening Apple's download page. Sign in, download "Metal Developer Tools for Windows" (the .exe), \
        and xtool continues when it lands in \(folders.map(\.path).joined(separator: " or ")).
          \(Self.pageURL)
        Waiting (Ctrl-C to stop)...
        """)
        await Self.openInBrowser(Self.pageURL)

        let progress = ProgressLine(label: "Waiting for the download")
        let start = ContinuousClock.now
        var lastSize: [URL: Int] = [:]
        while true {
            try await Task.sleep(for: .seconds(2))
            progress.update(ProgressLine.format(ContinuousClock.now - start))
            for (url, date) in Self.installers(in: folders) where before[url].map({ date > $0 }) ?? true {
                // Wait until the browser has finished writing it.
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
                if size > 0, lastSize[url] == size {
                    progress.finish("found \(url.lastPathComponent)")
                    return url
                }
                lastSize[url] = size
            }
        }
    }

    static func openInBrowser(_ url: String) async {
        for opener in ["termux-open-url", "xdg-open", "open"] {
            if let result = try? await Subprocess.run(
                .name(opener), arguments: [url], output: .discarded, error: .discarded
            ), result.terminationStatus.isSuccess {
                return
            }
        }
    }
}
