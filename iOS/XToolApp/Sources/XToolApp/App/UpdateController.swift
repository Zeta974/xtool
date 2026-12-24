import Dependencies
import Foundation
import Observation
import UIKit

/// Builds xtool's newest version on this iPhone, and installs it over this one.
@MainActor
@Observable
final class UpdateController {
    enum Goal: Hashable {
        case install
        /// An .ipa to keep, or to install with another tool
        case ipa
    }

    static let repo = "Zeta974/xtool"
    private static let projectFile = "iOS/XToolApp/Package.swift"
    /// Where updates come from unless the person picks another branch: the first of these that exists.
    /// Building on the iPhone is only in the first one until its pull request is merged, which deletes it.
    private static let defaultBranches = ["claude/project-thread-w6pw9r", "main"]
    private static let branchKey = "update.branch"
    private static let sdkKey = "update.sdk"

    private(set) var branches: [String] = []
    private(set) var isLoading = false
    /// The newest commits of the branch, newest first
    private(set) var commits: [GitHubCommitSummary] = []
    private(set) var project: Project?
    private(set) var goal: Goal?
    private(set) var isPacking = false
    private(set) var ipa: URL?
    /// The commits' numbers, by hash, as far as they're known
    private var numbers: [String: Int] = [:]
    var error: String?

    @ObservationIgnored @Dependency(\.gitHub) private var gitHub
    @ObservationIgnored @Dependency(\.buildEngine) private var engine

    /// The commit that this app was built from. Only known if xtool built it here.
    let installedCommit = Bundle.main.object(forInfoDictionaryKey: XToolArchive.commitKey) as? String

    var installedVersion: String? { installedCommit.map { version(of: $0) } }
    var newestVersion: String? { commits.first.map { version(of: $0.sha) } }

    private func version(of commit: String) -> String {
        guard let number = numbers[commit] else { return String(commit.prefix(7)) }
        return XToolArchive.version(number: number)
    }

    var isUpToDate: Bool { installedCommit != nil && installedCommit == commits.first?.sha }

    /// What this app doesn't have yet, as far as that's known
    var news: ArraySlice<GitHubCommitSummary> {
        let new = commits.firstIndex { $0.sha == installedCommit } ?? commits.endIndex
        return commits[..<min(new, 10)]
    }

    /// - Parameter devices: Searched if it isn't known yet which of them is this iPhone
    func load(devices: DeviceController) async {
        if devices.thisDevice == nil { Task { await devices.search() } }
        await load()
    }

    private func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let repo = try await gitHub.repo(Self.repo)
            branches = try await gitHub.branches(Self.repo).map(\.name)
            let saved = UserDefaults.standard.string(forKey: Self.branchKey)
            let branch = ([saved].compactMap { $0 } + Self.defaultBranches).first { branches.contains($0) }
            var project = Project(repo: repo, branch: branch, source: .link)
            project.projectFile = Self.projectFile
            project.sdk = UserDefaults.standard.string(forKey: Self.sdkKey)
            commits = try await gitHub.commits(Self.repo, branch: project.branch)
            self.project = project
            error = nil
            for commit in Set([installedCommit, commits.first?.sha].compactMap { $0 }) where numbers[commit] == nil {
                // The page shows the commits themselves without it.
                numbers[commit] = try? await gitHub.commitCount(Self.repo, upTo: commit)
            }
        } catch {
            guard !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            self.error = error.userMessage
        }
    }

    func use(branch: String) async {
        UserDefaults.standard.set(branch, forKey: Self.branchKey)
        commits = []
        await load()
    }

    func use(sdk: InstalledSDK.ID?) {
        UserDefaults.standard.set(sdk, forKey: Self.sdkKey)
        project?.sdk = sdk
    }

    /// Whether the Build tab is working on xtool, or did so last.
    func isShown(in build: BuildController) -> Bool {
        goal != nil && build.project?.id == project?.id && build.project?.projectFile == Self.projectFile
    }

    func start(_ goal: Goal, model: AppModel) {
        let build = model.build
        guard let project, let sdk = model.sdk.sdk(for: project), !build.isRunning, !model.install.isWorking, !isPacking
        else { return }
        self.goal = goal
        error = nil
        ipa = nil
        build.select(project)
        // As `xtool dev` does. Optimizing xtool takes much longer, and more memory.
        let configuration = build.configuration
        build.configuration = .debug
        defer { build.configuration = configuration }
        // Building goes on in the background, but iOS then gives it less.
        UIApplication.shared.isIdleTimerDisabled = true
        build.start(sdk: sdk, installs: goal == .install) { [weak self] app in
            self?.finish(app, of: project, for: goal, model: model) ?? false
        } onEnd: {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    /// Returns whether the install goes on with the build's progress.
    private func finish(_ app: URL, of project: Project, for goal: Goal, model: AppModel) -> Bool {
        do {
            let commit = engine.commit(project)
            try XToolArchive.mark(app, commit: commit, number: commit.flatMap { numbers[$0] })
        } catch {
            self.error = error.userMessage
            return false
        }
        switch goal {
        case .ipa:
            pack(app)
            return false
        case .install:
            guard let signer = model.account.signer, let device = model.devices.thisDevice else { return false }
            model.devices.selectedUDID = device.udid
            model.install.prepare(built: app)
            model.install.start(signer: signer, devices: model.devices, after: model.build)
            return model.install.isWorking
        }
    }

    private func pack(_ app: URL) {
        isPacking = true
        Task {
            defer { isPacking = false }
            do {
                ipa = try await XToolArchive.ipa(of: app)
            } catch {
                self.error = error.userMessage
            }
        }
    }
}
