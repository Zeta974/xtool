import Dependencies
import Foundation
import Observation

/// Has an app built with real Xcode by GitHub Actions, for Parity to compare with.
@MainActor
@Observable
final class XcodeBuildController {
    struct Run: Codable, Hashable {
        /// Where it runs, and where the release goes
        var repo: String
        var id: Int
        var url: URL
        var plan: XcodeBuildPlan
        var startedAt = Date.now
    }

    enum Failure: LocalizedError {
        case notFound

        var errorDescription: String? {
            String(localized: "GitHub took the build, but xtool can't find it. Look at the repo's Actions page.")
        }
    }

    private static let runKey = "parity.xcodeRun"

    /// The last one, also after xtool was closed
    private(set) var run: Run?
    private(set) var outcome: Outcome = .queued
    private(set) var step: String?
    private(set) var isStarting = false
    var error: String?
    /// GitHub's page to add the workflow by hand, if xtool isn't allowed to
    private(set) var workflowPage: URL?

    @ObservationIgnored @Dependency(\.gitHub) private var gitHub

    init() {
        run = UserDefaults.standard.data(forKey: Self.runKey).flatMap { try? JSONDecoder().decode(Run.self, from: $0) }
    }

    var isRunning: Bool { run != nil && (outcome == .queued || outcome == .running) }

    /// - Returns: The build, if there's one already. No Mac is started then.
    func start(_ plan: XcodeBuildPlan, in repo: GitHubRepo) async throws -> GitHubRelease? {
        isStarting = true
        error = nil
        workflowPage = nil
        defer { isStarting = false }
        if let release = try await gitHub.release(repo.fullName, tag: plan.tag) { return release }
        try await addWorkflow(to: repo)

        let start = Date.now
        let started = try await dispatch(plan, in: repo)
        var run = started.map { Run(repo: repo.fullName, id: $0.id, url: $0.url, plan: plan) }
        // Servers that don't answer with the run need a moment to list it.
        for _ in 0..<10 where run == nil {
            try await Task.sleep(for: .seconds(2))
            let runs = try await gitHub.runs(repo.fullName, workflowFile: XcodeWorkflow.file)
            run = runs.first { ($0.createdAt ?? .distantPast) > start.addingTimeInterval(-30) && $0.displayTitle == plan.title }
                .map { Run(repo: repo.fullName, id: $0.id, url: $0.htmlURL, plan: plan) }
        }
        guard let run else { throw Failure.notFound }
        outcome = .queued
        step = nil
        set(run)
        return nil
    }

    private func addWorkflow(to repo: GitHubRepo) async throws {
        let old = try await gitHub.existingFile(repo.fullName, path: XcodeWorkflow.path, ref: repo.defaultBranch)
        guard !XcodeWorkflow.isCurrent(old?.decodedText) else { return }
        do {
            try await gitHub.commitFile(
                repo.fullName, path: XcodeWorkflow.path, text: XcodeWorkflow.text, sha: old?.sha,
                branch: repo.defaultBranch, message: "Add xtool's Xcode build workflow"
            )
        } catch let failure as GitHubError where [403, 404, 409, 422].contains(failure.status) {
            // The GitHub app may not have the "Workflows" permission, or the branch is protected.
            workflowPage = Self.page(for: repo, exists: old != nil)
            throw failure
        }
    }

    private static func page(for repo: GitHubRepo, exists: Bool) -> URL? {
        let action = exists ? "edit" : "new"
        let path = exists ? "/\(XcodeWorkflow.path)" : ""
        guard var page = URLComponents(string: "https://github.com/\(repo.fullName)") else { return nil }
        page.path += "/\(action)/\(repo.defaultBranch)\(path)"
        if !exists { page.queryItems = [URLQueryItem(name: "filename", value: XcodeWorkflow.path)] }
        return page.url
    }

    /// GitHub needs a few seconds to know a workflow that was just added.
    private func dispatch(_ plan: XcodeBuildPlan, in repo: GitHubRepo) async throws -> (id: Int, url: URL)? {
        for _ in 0..<8 {
            do {
                return try await gitHub.dispatch(
                    repo.fullName, workflowFile: XcodeWorkflow.file, ref: repo.defaultBranch, inputs: plan.inputs
                )
            } catch let failure as GitHubError where [404, 422].contains(failure.status) {
                try await Task.sleep(for: .seconds(2))
            }
        }
        return try await gitHub.dispatch(
            repo.fullName, workflowFile: XcodeWorkflow.file, ref: repo.defaultBranch, inputs: plan.inputs
        )
    }

    /// Follows the build while the Parity page is open.
    func watch() async {
        while !Task.isCancelled, let run, isRunning {
            if let state = try? await gitHub.run(run.repo, id: run.id), !Task.isCancelled, run == self.run {
                let jobs = try? await gitHub.jobs(run.repo, run: run.id)
                let steps = jobs?.first?.steps ?? []
                step = steps.first { $0.outcome == (state.outcome == .failure ? .failure : .running) }?.name
                outcome = state.outcome
                if !isRunning { return }
            }
            try? await Task.sleep(for: .seconds(15))
        }
    }

    func stop() async {
        guard let run else { return }
        do { try await gitHub.cancel(run.repo, run: run.id) } catch { self.error = error.userMessage }
    }

    func clear() { set(nil) }

    private func set(_ run: Run?) {
        self.run = run
        UserDefaults.standard.set(run.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.runKey)
    }
}
