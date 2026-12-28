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
/// 1. With the Apple ID xtool is logged in with (see ``AppleDeveloperDownload``). If Apple
///    doesn't accept it, xtool says so and goes to step 2.
/// 2. In the browser: xtool uses an installer already in the Downloads folder, or opens the
///    download page and waits for the installer to appear there,
///    then installs it.
struct MetalInstallerDownload {
    static let pageURL = "https://developer.apple.com/download/all/?q=metal%20developer%20tools%20for%20windows"

    var log: @Sendable (String) -> Void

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

    func fetchWithAppleID(into directory: URL) async throws -> URL {
        let session = try AppleDeveloperDownload(log: log)
        log("Looking up Metal Developer Tools for Windows with your Apple ID (\(session.appleID))")
        let candidates = try await session.downloads.list().filter {
            $0.name.localizedCaseInsensitiveContains("metal developer tools")
                && $0.name.localizedCaseInsensitiveContains("windows")
        }
        guard let newest = candidates.max(by: { Self.version(in: $0.name).lexicographicallyPrecedes(Self.version(in: $1.name)) }),
              let file = newest.files?.first(where: { $0.remotePath?.lowercased().hasSuffix(".exe") == true }),
              let remotePath = file.remotePath else {
            throw Console.Error("no Metal Developer Tools for Windows installer in Apple's download list")
        }
        log("Found \(newest.name)")
        let name = file.filename ?? URL(fileURLWithPath: remotePath).lastPathComponent
        let destination = directory.appendingPathComponent(name)
        try await session.download(
            URL(string: "https://download.developer.apple.com" + remotePath)!,
            to: destination
        )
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
