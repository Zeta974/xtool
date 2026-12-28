import Dependencies
import Foundation
import Observation
import UIKit

/// Signs an app and installs it on the selected device.
@MainActor
@Observable
final class InstallController {
    enum Source: Hashable {
        /// An .ipa copied into the app's temporary folder.
        case file(URL)
        case release(repo: String, asset: GitHubRelease.Asset)
    }

    enum Phase: Hashable {
        case ready
        case working(stage: String, progress: Double?)
        case installed(bundleID: String)
        case failed(String)
    }

    private(set) var source: Source? {
        didSet { if source != oldValue { info = nil } }
    }
    /// What the app says about itself. A release says it once it's downloaded.
    private(set) var info: AppInfo?
    private(set) var phase: Phase = .ready {
        didSet { showProgress() }
    }
    private(set) var hint: String?
    private(set) var time = StepTime()
    /// Entitlements that the installed app was signed without
    private(set) var leftOut: [String] = []
    private(set) var warning: String?
    /// This app is about to be replaced by a new version of itself.
    private(set) var replacesThisApp = false
    @ObservationIgnored private var hasLeftScreen = false
    /// Whether the app gets the device's pairing file. Only for apps the person trusts, so it's asked each time.
    var givesAccess = false
    /// Certificates that must be revoked before going on; the sheet asks about them.
    private(set) var certificatesToRevoke: [SigningAsset] = []
    var isPresented = false

    @ObservationIgnored @Dependency(\.devices) private var client
    @ObservationIgnored @Dependency(\.gitHub) private var gitHub
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var wasStopped = false
    /// For the Dynamic Island
    @ObservationIgnored private var background = BackgroundProgress()
    /// How far `background` was when this began, after a build
    @ObservationIgnored private var firstFraction = 0.0
    @ObservationIgnored private var stages: [String] = []
    /// The build whose log this goes on with
    @ObservationIgnored private var build: BuildController?
    @ObservationIgnored private var lastLine = ""
    @ObservationIgnored private var revocationReply: CheckedContinuation<Bool, Never>?

    var isWorking: Bool {
        if case .working = phase { true } else { false }
    }

    /// What's being done, in a word or two
    var stage: String? {
        if case .working(let stage, _) = phase { stage } else { nil }
    }

    var appName: String {
        switch source {
        case .file(let url): url.deletingPathExtension().lastPathComponent
        case .release(_, let asset): asset.name
        case nil: ""
        }
    }

    /// Opens the sheet, empty or for an app.
    func present(_ source: Source? = nil) {
        if !isWorking {
            if let source, source != self.source { givesAccess = false }
            self.source = source ?? self.source
            phase = .ready
            hint = nil
        }
        isPresented = true
    }

    /// Takes an app that was just built. The Build tab shows how it goes, without the sheet.
    func prepare(built app: URL) {
        guard !isWorking else { return }
        source = .file(app)
        givesAccess = false
        phase = .ready
        hint = nil
    }

    /// Copies an .ipa picked in Files (or shared to the app) into the app, and opens the sheet for it.
    func open(_ url: URL) {
        guard !isWorking else {
            isPresented = true
            return
        }
        do {
            let copy = try Self.emptyDirectory().appending(path: url.lastPathComponent)
            try url.readingSecurityScoped { try FileManager.default.copyItem(at: $0, to: copy) }
            present(.file(copy))
        } catch {
            present()
            phase = .failed(error.userMessage)
        }
    }

    /// Reads the app's name, version and icon, for the sheet.
    func loadInfo() async {
        guard info == nil, case .file(let url) = source else { return }
        // Without it, the file's name has to do. Installing says what's wrong with the file.
        let found = try? await client.describe(url)
        if source == .file(url) { info = found }
    }

    /// - Parameter build: The one that just made the app. Its log and its progress on the Lock Screen go on.
    func start(signer: AppSigner, devices: DeviceController, after build: BuildController? = nil) {
        guard let source, !isWorking else { return }
        wasStopped = false
        self.build = build
        lastLine = ""
        background = build?.background ?? BackgroundProgress()
        firstFraction = background.isRunning ? background.fraction : 0
        stages = []
        let name = info?.name ?? appName
        let onStop = { [weak self] in
            self?.stop()
            Notice.show(
                .build, title: String(localized: "The install stopped"), body: String(localized: "Open xtool to try again.")
            )
        }
        if background.isRunning {
            background.goOn(onStop: onStop)
        } else {
            background.start(name, detail: String(localized: "Installing"), onStop: onStop)
            Task { await Notice.requestPermission() }
        }
        phase = .working(stage: String(localized: "Looking for the device"), progress: nil)
        hint = nil
        time = StepTime()
        time.start()
        leftOut = []
        warning = nil
        replacesThisApp = false
        hasLeftScreen = false
        // Faster while the app is on the screen.
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            var udid: String?
            do {
                let target = try await devices.prepareSelected()
                udid = target
                let app = try await file(for: source)
                if info == nil { info = try? await client.describe(app) }
                let events = client.install(InstallRequest(
                    app: app, udid: target, isThisDevice: devices.isThisDeviceSelected, signer: signer, givesAccess: givesAccess,
                    confirmRevocation: { await self.askToRevoke($0) }
                ))
                for try await event in events { handle(event) }
                try Task.checkCancellation()
                if replacesThisApp { await makeWay() }
            } catch {
                if let udid { devices.markLost(udid) }
                Notice.schedule(.update, at: nil, title: "", body: "")
                phase = .failed(error.userMessage)
                log("error: \(error.userMessage)")
            }
            answerRevocation(false)
            hint = nil
            time.stop()
            endBackground(name: name)
            UIApplication.shared.isIdleTimerDisabled = false
            task = nil
        }
    }

    private func handle(_ event: InstallEvent) {
        switch event {
        case .stage(let stage, let progress):
            phase = .working(stage: stage, progress: progress)
            log(stage)
            if replacesThisApp { announceUpdate(after: 20) }
        case .hint(let text):
            hint = text
            if let text { log(text) }
        case .leftOut(let entitlements):
            leftOut = entitlements
            log("warning: Signed without \(entitlements.joined(separator: ", "))")
        case .warning(let text):
            warning = text
            log("warning: \(text)")
        case .replacesThisApp: replacesThisApp = true
        case .deviceStatus(let status):
            log("The device says: \(status)")
            if replacesThisApp { leaveScreen() }
        case .installed(let bundleID):
            phase = .installed(bundleID: bundleID)
            log("Installed as \(bundleID)")
        }
    }

    /// Writes to the build's log, each line once: a stage comes again whenever its progress changes.
    private func log(_ line: String) {
        guard line != lastLine else { return }
        lastLine = line
        build?.add(log: line)
    }

    /// Goes to the Home Screen. iOS doesn't replace an app while it's on the screen: the install just waits.
    /// There's no public way to do this.
    private func leaveScreen() {
        guard !hasLeftScreen else { return }
        hasLeftScreen = true
        log("Going to the Home Screen, so that iOS can replace xtool")
        Task {
            // Long enough to see why it closes
            try? await Task.sleep(for: .seconds(1))
            let suspend = Selector(("suspend"))
            guard UIApplication.shared.responds(to: suspend) else { return }
            UIApplication.shared.perform(suspend)
        }
    }

    /// iOS ends this app without a word, so the message is on its way before. Each call puts it off.
    private func announceUpdate(after seconds: TimeInterval) {
        Notice.schedule(
            .update, at: .now.addingTimeInterval(seconds),
            title: String(localized: "xtool was replaced"), body: String(localized: "Tap to open the new version.")
        )
    }

    /// The new version is installed, but iOS left this one running, without its files.
    private func makeWay() async {
        announceUpdate(after: 2)
        background.end(succeeded: true)
        try? await Task.sleep(for: .seconds(1))
        exit(0)
    }

    private func showProgress() {
        guard case .working(let stage, let progress) = phase else { return }
        if stages.last != stage { stages.append(stage) }
        // How many stages there'll be isn't known, so each one takes half of what's left.
        let left = pow(0.5, Double(stages.count - 1)) * (1 - 0.5 * (progress ?? 0))
        background.update(1 - (1 - firstFraction) * left, detail: stage)
    }

    private func endBackground(name: String) {
        let wasRunning = background.isRunning
        let error: String? = if case .failed(let message) = phase { message } else { nil }
        background.end(succeeded: error == nil)
        guard wasRunning, !wasStopped else { return }
        Notice.ended(
            .build, succeeded: error == nil,
            title: error == nil ? String(localized: "\(name) is installed") : String(localized: "\(name) wasn't installed"),
            body: error ?? String(localized: "You can open it now.")
        )
    }

    func stop() {
        wasStopped = isWorking
        answerRevocation(false)
        task?.cancel()
    }

    private func file(for source: Source) async throws -> URL {
        switch source {
        case .file(let url):
            return url
        case .release(let repo, let asset):
            phase = .working(stage: String(localized: "Downloading \(asset.name)"), progress: nil)
            return try await gitHub.download(asset, from: repo, into: Self.emptyDirectory())
        }
    }

    private static func emptyDirectory() throws -> URL {
        let directory = URL.temporaryDirectory.appending(path: "ipa")
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func askToRevoke(_ certificates: [SigningAsset]) async -> Bool {
        await withCheckedContinuation { continuation in
            revocationReply?.resume(returning: false)
            revocationReply = continuation
            certificatesToRevoke = certificates
            Notice.show(
                .build, title: String(localized: "xtool has a question"),
                body: String(localized: "Open it to go on with the install.")
            )
        }
    }

    func answerRevocation(_ allowed: Bool) {
        certificatesToRevoke = []
        revocationReply?.resume(returning: allowed)
        revocationReply = nil
    }
}
