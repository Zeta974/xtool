import Dependencies
import Foundation
import Observation

/// Runs a project's build on GitHub Actions and follows it.
///
/// v1 builds in the cloud: a `workflow_dispatch` workflow of the project (for example one that
/// runs xtool or xcodebuild on a macOS runner). Building on this iPhone, or on a paired Android or
/// Mac builder, plugs in here later.
@MainActor
@Observable
final class BuildController {
    private(set) var project: Project?
    private(set) var workflows: [GitHubWorkflow] = []
    var workflowID: Int?
    private(set) var run: GitHubRun?
    private(set) var jobs: [GitHubJob] = []
    private(set) var artifacts: [GitHubArtifact] = []
    private(set) var isStarting = false
    var error: String?

    /// The log shown in the Debug view.
    private(set) var logJob: GitHubJob?
    private(set) var log: String = ""
    private(set) var isLoadingLog = false

    @ObservationIgnored @Dependency(\.gitHub) private var gitHub
    @ObservationIgnored private var polling: Task<Void, Never>?

    var isRunning: Bool { run?.isRunning ?? false }

    var selectedWorkflow: GitHubWorkflow? {
        workflows.first { $0.id == workflowID }
    }

    /// Steps of every job, in order, for the progress list.
    var steps: [(job: GitHubJob, step: GitHubJob.Step)] {
        jobs.flatMap { job in (job.steps ?? []).map { (job, $0) } }
    }

    var progress: Double {
        let all = steps
        guard !all.isEmpty else { return isRunning ? 0.02 : 0 }
        let finished: Set<Outcome> = [.success, .failure, .cancelled, .skipped]
        let done = all.filter { finished.contains($0.step.outcome) }.count
        return Double(done) / Double(all.count)
    }

    var currentStepName: String? {
        steps.first { $0.step.outcome == .running }?.step.name
    }

    func select(_ project: Project) {
        guard project.id != self.project?.id else { return }
        polling?.cancel()
        self.project = project
        workflows = []
        workflowID = project.buildWorkflowID
        run = nil
        jobs = []
        artifacts = []
        log = ""
        logJob = nil
        error = nil
        Task { await loadWorkflows() }
    }

    func loadWorkflows() async {
        guard let project else { return }
        do {
            workflows = try await gitHub.workflows(project.fullName)
            if workflowID == nil || selectedWorkflow == nil {
                workflowID = workflows.first { Self.looksLikeBuild($0) }?.id ?? workflows.first?.id
            }
            await loadLatestRun()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private static func looksLikeBuild(_ workflow: GitHubWorkflow) -> Bool {
        let text = (workflow.name + " " + workflow.path).lowercased()
        return ["build", "ios", "xtool", "ipa"].contains { text.contains($0) }
    }

    /// Shows the newest run of the chosen workflow on the project's branch.
    func loadLatestRun() async {
        guard let project, let workflowID else { return }
        do {
            let runs = try await gitHub.runs(project.fullName, workflow: workflowID, branch: project.branch, count: 1)
            run = runs.first
            await refreshRun()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func start() async {
        guard let project, let workflowID else { return }
        isStarting = true
        error = nil
        defer { isStarting = false }
        let previous = run?.id
        do {
            try await gitHub.dispatch(project.fullName, workflow: workflowID, ref: project.branch)
            // The new run shows up in the list after a few seconds.
            for _ in 0..<10 {
                try await Task.sleep(for: .seconds(2))
                let runs = try await gitHub.runs(project.fullName, workflow: workflowID, branch: project.branch, count: 1)
                if let newest = runs.first, newest.id != previous {
                    run = newest
                    jobs = []
                    artifacts = []
                    break
                }
            }
            follow()
        } catch let error as GitHubError where error.status == 422 {
            self.error = "This workflow can't be started from the app. Add `workflow_dispatch:` to its `on:` triggers."
        } catch {
            self.error = error.localizedDescription
        }
    }

    func stop() async {
        guard let project, let run else { return }
        do {
            try await gitHub.cancel(project.fullName, run: run.id)
            await refreshRun()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func rerun() async {
        guard let project, let run else { return }
        do {
            try await gitHub.rerun(project.fullName, run: run.id)
            try await Task.sleep(for: .seconds(2))
            follow()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func refreshRun() async {
        guard let project, let current = run else { return }
        do {
            run = try await gitHub.run(project.fullName, id: current.id)
            jobs = try await gitHub.jobs(project.fullName, run: current.id)
            if run?.isRunning == false {
                artifacts = (try? await gitHub.artifacts(project.fullName, run: current.id)) ?? []
            } else {
                follow()
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Polls the run every few seconds until it ends.
    private func follow() {
        guard polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled else { return }
                guard let project = self.project, let current = self.run else { break }
                do {
                    let fresh = try await self.gitHub.run(project.fullName, id: current.id)
                    self.run = fresh
                    self.jobs = try await self.gitHub.jobs(project.fullName, run: current.id)
                    if !fresh.isRunning {
                        self.artifacts = (try? await self.gitHub.artifacts(project.fullName, run: current.id)) ?? []
                        break
                    }
                } catch {
                    self.error = error.localizedDescription
                }
            }
            self?.polling = nil
        }
    }

    func loadLog(for job: GitHubJob) async {
        guard let project else { return }
        logJob = job
        isLoadingLog = true
        defer { isLoadingLog = false }
        do {
            log = try await gitHub.log(project.fullName, job: job.id)
        } catch let error as GitHubError where error.status == 404 {
            log = job.status == "completed" ? "This log has expired." : "The log is ready once the job ends."
        } catch {
            log = error.localizedDescription
        }
    }
}
