import Foundation
import XUtils
import Dependencies
import XCLIUtils
import PackLib
import Subprocess
import ArgumentParser

/// Where to get an Xcode release from Apple, and waiting for its download to finish.
enum XcodeDownload {
    /// Apple's direct link to an Xcode release, e.g. ".../Xcode_26.3/Xcode_26.3.xip".
    /// It needs an Apple ID sign-in in the browser (Apple's download site sets a cookie).
    static func url(forXcode version: String) -> URL {
        URL(string: "https://download.developer.apple.com/Developer_Tools/Xcode_\(version)/Xcode_\(version).xip")!
    }

    /// Apple's list of every Xcode release, as a fallback when the direct link isn't right
    /// (betas and release candidates have other names).
    static func searchURL(forXcode version: String) -> URL {
        URL(string: "https://developer.apple.com/download/all/?q=Xcode%20\(version)")!
    }

    /// The folder browsers download to.
    static var defaultDownloadsDirectory: URL {
        #if os(Android)
        URL(fileURLWithPath: "/storage/emulated/0/Download", isDirectory: true)
        #else
        FileManager.default.xtoolHomeDirectory.appendingPathComponent("Downloads", isDirectory: true)
        #endif
    }

    /// Opens `url` in the browser, if there's a way to; returns whether it did.
    @discardableResult
    static func open(_ url: URL) async -> Bool {
        #if os(Android)
        let openers = ["termux-open-url"]
        #elseif os(macOS)
        let openers = ["open"]
        #else
        let openers = ["xdg-open"]
        #endif
        for opener in openers {
            let result = try? await Subprocess.run(
                .name(opener), arguments: [url.absoluteString], output: .discarded, error: .discarded
            )
            if result?.terminationStatus.isSuccess == true { return true }
        }
        return false
    }

    /// Whether `name` is the finished download of Xcode `version`: "Xcode_26.3.xip", or
    /// "Xcode_26.3 (1).xip" / "Xcode_26.3-1.xip" when a browser kept an older copy.
    static func isDownload(_ name: String, ofXcode version: String) -> Bool {
        let stem = "Xcode_\(version)"
        guard name.hasPrefix(stem), name.hasSuffix(".xip") else { return false }
        let rest = name.dropFirst(stem.count).dropLast(".xip".count)
        return rest.isEmpty || rest.hasPrefix(" (") || rest.hasPrefix("-")
    }

    /// Waits until a complete download of Xcode `version` is in `directory`: the file exists,
    /// no partial download sits next to it, and its size stopped changing.
    static func waitForDownload(ofXcode version: String, in directory: URL) async throws -> URL {
        var lastSize: [String: Int64] = [:]
        while true {
            try Task.checkCancellation()
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            let partial = names.contains { name in
                name.contains("Xcode_\(version)") && (
                    name.hasSuffix(".crdownload") || name.hasSuffix(".part") || name.hasPrefix(".pending-")
                        || name.hasSuffix(".download") || name.hasSuffix(".tmp")
                )
            }
            if !partial {
                for name in names.sorted() where isDownload(name, ofXcode: version) {
                    let file = directory.appendingPathComponent(name)
                    let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
                    let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
                    if size > 0, lastSize[name] == size { return file }
                    lastSize[name] = size
                }
            }
            try await Task.sleep(for: .seconds(3))
        }
    }
}

struct DevSDKGetCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "get",
        abstract: "Download Xcode from Apple and install its SDK",
        discussion: """
        Shows Apple's download link for the Xcode version and opens it in the browser (signing \
        in with your Apple ID is needed). When the download is complete, installs the SDK as \
        `xtool sdk install` does. Without a version, uses the Xcode version of the project in \
        the current directory, so its apps build like that Xcode's.
        """
    )

    @Argument(help: "Xcode version, e.g. 26.3")
    var version: String?

    @Option(help: "Folder the browser downloads to")
    var downloads: String?

    @Flag(help: "Only show the link, don't wait for the download")
    var noWait = false

    @Flag(help: "Install a slim SDK (uses less disk space). Slim SDKs cannot be updated in place.")
    var slim = false

    func run() async throws {
        let xcode: String
        if let version {
            xcode = version
        } else if let (request, source) = await PackOperation.projectSDKRequest(), let version = request.xcodeVersion {
            xcode = version
            d.out.print("This project is built with Xcode \(version) (from \(source)).")
        } else {
            throw Console.Error("""
            Name the Xcode version to get, e.g. `xtool sdk get 26.3` (no project here says which).
            """)
        }

        let sdk = SDKVersionOverride.iOSSDKVersion(forXcode: xcode)
        if let installed = try DarwinSDK.installed(matching: sdk), installed.iOSVersion == sdk {
            d.out.print("The SDK \(installed.displayName) is already installed (see `xtool sdk list`).")
            return
        }

        let url = XcodeDownload.url(forXcode: xcode)
        d.out.print("""
        Xcode \(xcode) has the iOS \(sdk) SDK. Download it from Apple (sign in with your Apple ID):
          \(url.absoluteString)
        If that link doesn't work (betas have other names), find it here:
          \(XcodeDownload.searchURL(forXcode: xcode).absoluteString)
        """)
        if noWait { return }
        if await XcodeDownload.open(url) {
            d.out.print("Opened the link in the browser.")
        }

        let directory = downloads.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? XcodeDownload.defaultDownloadsDirectory
        guard (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) != nil else {
            #if os(Android)
            let fix = "Run `termux-setup-storage` once so Termux can read it, then try again."
            #else
            let fix = "Pass the folder with --downloads."
            #endif
            throw Console.Error("""
            Can't read \(directory.path). \(fix) Or, once downloaded: xtool sdk install <path to Xcode_\(xcode).xip>
            """)
        }

        d.out.print("""

        Waiting for Xcode_\(xcode).xip in \(directory.path)... (Ctrl-C to stop; you can \
        also run `xtool sdk install <file>` later)
        """)
        let file = try await XcodeDownload.waitForDownload(ofXcode: xcode, in: directory)
        d.out.print("Found \(file.lastPathComponent). Installing the SDK...")
        try await InstallSDKOperation(path: file.path, slim: slim).run()
        d.out.print("Done. You can delete \(file.path) now.")
    }
}
