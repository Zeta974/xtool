import Dependencies
import Foundation
import Observation
import UIKit

/// Downloads Xcode and keeps their iPhone SDKs, for Settings › SDK.
@MainActor
@Observable
final class SDKController {
    enum Activity: Equatable {
        case preparing
        case downloading(received: Int64, total: Int64?)
        case unpacking(Double)
        case gettingCompiler

        var text: String {
            switch self {
            case .preparing: String(localized: "Asking Apple for Xcode…")
            case .downloading(let received, let total?):
                String(localized: "Downloading: \(Int(received).byteCount) of \(Int(total).byteCount)")
            case .downloading: String(localized: "Downloading…")
            case .unpacking(let done):
                String(localized: "Unpacking: \(done.formatted(.percent.precision(.fractionLength(0))))")
            case .gettingCompiler: String(localized: "Downloading the compiler for this SDK…")
            }
        }

        /// Nil if that isn't known
        var fraction: Double? {
            switch self {
            case .downloading(let received, let total?): Double(received) / Double(total)
            case .unpacking(let done): done
            case .preparing, .downloading, .gettingCompiler: nil
            }
        }
    }

    /// Newest first
    private(set) var installed: [InstalledSDK] = []
    private(set) var activity: Activity? {
        didSet { showProgress() }
    }
    /// What `activity` is about, such as "Xcode 26.3"
    private(set) var name = UserDefaults.standard.string(forKey: "sdk.name") ?? "Xcode" {
        didSet { UserDefaults.standard.set(name, forKey: "sdk.name") }
    }
    /// Xcode is downloaded, but its SDK isn't unpacked, for example because the app was closed.
    private(set) var hasDownload = false
    /// Not the newest: most projects still get built with this one.
    var version = "26.3"
    var error: String?
    /// The Xcode version that the person wants the Metal compiler for too, once its SDK is here
    private var metalVersion: String? {
        get { UserDefaults.standard.string(forKey: "sdk.metal") }
        set { UserDefaults.standard.set(newValue, forKey: "sdk.metal") }
    }
    /// Gets an SDK's Metal compiler
    @ObservationIgnored var getMetal: ((InstalledSDK) -> Void)?

    @ObservationIgnored @Dependency(\.sdks) private var client
    @ObservationIgnored private let download = BackgroundDownload(destination: SDKClient.download)
    @ObservationIgnored private var session: URLSession?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// What a stopped download needs to go on
    @ObservationIgnored private var resume: (name: String, data: Data)?
    @ObservationIgnored private let progress = BackgroundProgress()
    /// Whether this went from the download to the unpacking, which then has the last part of the progress
    @ObservationIgnored private var hasDownloaded = false

    /// Xcode arrived while iOS had closed the app, so it gets unpacked once the app is open.
    private var waitsForApp: Bool {
        get { UserDefaults.standard.bool(forKey: "sdk.waits") }
        set { UserDefaults.standard.set(newValue, forKey: "sdk.waits") }
    }

    var isAvailable: Bool { client.isAvailable }

    /// Finds the SDK, and a download from before the app was closed. Runs until the app ends.
    func start() async {
        guard session == nil, isAvailable else { return }
        let session = download.makeSession()
        self.session = session
        await refresh()
        if let running = await session.allTasks.first {
            activity = .downloading(received: running.countOfBytesReceived, total: nil)
        }
        if UIApplication.shared.applicationState != .background { appBecameActive() }
        for await event in download.events { handle(event) }
    }

    /// Goes on with what needs the app on the screen.
    func appBecameActive() {
        guard session != nil else { return }
        Notice.clear(.sdk)
        if waitsForApp {
            waitsForApp = false
            if hasDownload { unpack() }
        } else if case .downloading = activity, !progress.isRunning {
            startProgress()
        }
    }

    private func refresh() async {
        hasDownload = FileManager.default.fileExists(atPath: SDKClient.download.path)
        installed = await SDKClient.installed()
    }

    /// The one that was picked for a project. Otherwise the newest that works with the app's own
    /// compiler, since only one compiler works each time that the app is opened.
    func sdk(for project: Project?) -> InstalledSDK? {
        installed.first { $0.id == project?.sdk }
            ?? installed.first { !BuildEngine.needsOtherCompiler($0) }
            ?? installed.first
    }

    // MARK: - Progress

    private func startProgress() {
        progress.start(
            String(localized: "SDK of \(name)"), detail: activity?.text ?? ""
        ) { [weak self] in
            self?.cancel()
            Notice.show(
                .sdk, title: String(localized: "The SDK isn't finished"), body: String(localized: "Open xtool to go on.")
            )
        }
    }

    private func showProgress() {
        guard let activity else { return }
        let done = switch activity {
        case .preparing, .gettingCompiler: 0.0
        case .downloading: (activity.fraction ?? 0) * 0.8
        case .unpacking(let done): hasDownloaded ? 0.8 + done * 0.2 : done
        }
        progress.update(done, detail: activity.text)
    }

    private func finish() {
        activity = nil
        progress.end(succeeded: true)
        Notice.ended(
            .sdk, succeeded: true, title: String(localized: "The SDK is ready"),
            body: String(localized: "You can build with \(name) now.")
        )
    }

    // MARK: - Download

    func download(with account: AppleAccount, metal: Bool) {
        guard activity == nil, let session else { return }
        metalVersion = metal ? version : nil
        error = nil
        let version = version
        name = "Xcode \(version)"
        hasDownloaded = false
        activity = .preparing
        startProgress()
        task = Task {
            await Notice.requestPermission()
            do {
                try SDKClient.prepareFolders()
                if BuildEngine.needsOtherCompiler(xcode: version) {
                    // First, so that only the unpacking is left once Xcode is here. That tries again if this fails.
                    activity = .gettingCompiler
                    try? await client.getCompiler(version)
                    try Task.checkCancellation()
                    activity = .preparing
                }
                let next: URLSessionDownloadTask
                if let resume, resume.name == name {
                    next = session.downloadTask(withResumeData: resume.data)
                } else {
                    let request = try await client.request(version, account)
                    try Task.checkCancellation()
                    next = session.downloadTask(with: request)
                }
                resume = nil
                next.resume()
                activity = .downloading(received: 0, total: nil)
            } catch {
                fail(error)
            }
            task = nil
        }
    }

    private func handle(_ event: BackgroundDownload.Event) {
        switch event {
        case .progress(let received, let total):
            activity = .downloading(received: received, total: total)
        case .finished:
            hasDownload = true
            hasDownloaded = true
            activity = nil
            if UIApplication.shared.applicationState == .background, !progress.isRunning {
                // iOS only started the app for a moment.
                waitsForApp = true
                Notice.show(
                    .sdk, title: String(localized: "\(name) is downloaded"),
                    body: String(localized: "Open xtool to unpack its SDK.")
                )
            } else {
                unpack()
            }
        case .failed(let error):
            // What arrived so far is kept for the next try.
            resume = (error as? URLError)?.downloadTaskResumeData.map { (name, $0) }
            fail(error)
        }
    }

    // MARK: - Unpack

    /// Unpacks the downloaded Xcode, or one from Files.
    func unpack(_ file: URL? = nil) {
        guard activity == nil else { return }
        error = nil
        if let file {
            name = file.deletingPathExtension().lastPathComponent.replacing("_", with: " ")
            hasDownloaded = false
        }
        activity = .unpacking(0)
        if !progress.isRunning { startProgress() }
        let xip = file ?? SDKClient.download
        task = Task {
            if file != nil { await Notice.requestPermission() }
            let isScoped = xip.startAccessingSecurityScopedResource()
            do {
                let sdk = try await client.install(xip) { progress in
                    Task { @MainActor in
                        if case .unpacking(let last) = self.activity, last < progress {
                            self.activity = .unpacking(progress)
                        }
                    }
                }
                if file == nil { try? FileManager.default.removeItem(at: xip) }
                name = sdk.name
                // A build gets it too, if this fails.
                if BuildEngine.needsOtherCompiler(sdk) { activity = .gettingCompiler }
                try await client.getCompiler(sdk.xcodeVersion)
                finish()
            } catch {
                fail(error)
            }
            if isScoped { xip.stopAccessingSecurityScopedResource() }
            await refresh()
            task = nil
            if let version = metalVersion, let sdk = installed.first(where: { $0.xcodeVersion == version }) {
                metalVersion = nil
                getMetal?(sdk)
            }
        }
    }

    func cancel() {
        task?.cancel()
        // The error that this ends with has what the download needs to go on.
        session?.getTasksWithCompletionHandler { _, _, downloads in
            downloads.forEach { $0.cancel { _ in } }
        }
    }

    func removeDownload() {
        try? FileManager.default.removeItem(at: SDKClient.download)
        hasDownload = false
    }

    func remove(_ sdk: InstalledSDK) async {
        do {
            try FileManager.default.removeItem(at: sdk.bundle)
        } catch {
            self.error = error.userMessage
        }
        await refresh()
    }

    private func fail(_ error: any Error) {
        activity = nil
        progress.end(succeeded: false)
        guard !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        self.error = error.userMessage
        Notice.ended(
            .sdk, succeeded: false, title: String(localized: "The SDK isn't finished"), body: error.userMessage
        )
    }
}
