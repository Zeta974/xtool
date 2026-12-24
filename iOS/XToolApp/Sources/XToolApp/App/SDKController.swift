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
    }

    /// Newest first
    private(set) var installed: [InstalledSDK] = []
    private(set) var activity: Activity?
    /// Xcode is downloaded, but its SDK isn't unpacked, for example because the app was closed.
    private(set) var hasDownload = false
    /// Not the newest: most projects still get built with this one.
    var version = "26.3"
    var error: String?

    @ObservationIgnored @Dependency(\.sdks) private var client
    @ObservationIgnored private let download = BackgroundDownload(destination: SDKClient.download)
    @ObservationIgnored private var session: URLSession?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var resumeData: Data?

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
        for await event in download.events { handle(event) }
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

    // MARK: - Download

    func download(with account: AppleAccount) {
        guard activity == nil, let session else { return }
        error = nil
        activity = .preparing
        task = Task {
            do {
                try SDKClient.prepareFolders()
                let next: URLSessionDownloadTask
                if let resumeData {
                    next = session.downloadTask(withResumeData: resumeData)
                } else {
                    let request = try await client.request(version, account)
                    try Task.checkCancellation()
                    next = session.downloadTask(with: request)
                }
                resumeData = nil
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
            activity = nil
            unpack()
        case .failed(let error):
            // What arrived so far is kept for the next try.
            resumeData = (error as? URLError)?.downloadTaskResumeData
            fail(error)
        }
    }

    // MARK: - Unpack

    /// Unpacks the downloaded Xcode, or one from Files.
    func unpack(_ file: URL? = nil) {
        guard activity == nil else { return }
        error = nil
        activity = .unpacking(0)
        let xip = file ?? SDKClient.download
        task = Task {
            // This stops while the app is in the background, so the screen stays on.
            UIApplication.shared.isIdleTimerDisabled = true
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
                // A build gets it too, if this fails.
                activity = .gettingCompiler
                try await client.getCompiler(sdk)
                activity = nil
            } catch {
                fail(error)
            }
            if isScoped { xip.stopAccessingSecurityScopedResource() }
            UIApplication.shared.isIdleTimerDisabled = false
            await refresh()
            task = nil
        }
    }

    func cancel() {
        task?.cancel()
        session?.getAllTasks { $0.forEach { $0.cancel() } }
    }

    func removeDownload() {
        try? FileManager.default.removeItem(at: SDKClient.download)
        hasDownload = false
    }

    func remove(_ sdk: InstalledSDK) async {
        do {
            try FileManager.default.removeItem(at: sdk.bundle)
        } catch {
            fail(error)
        }
        await refresh()
    }

    private func fail(_ error: any Error) {
        activity = nil
        guard !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        self.error = error.userMessage
    }
}
