import Dependencies
import Foundation
import Observation

/// Runs a build on this iPhone through ``BuildEngine`` and keeps its steps and log.
@MainActor
@Observable
final class BuildController {
    private(set) var project: Project?
    var configuration: BuildRequest.Configuration = .debug
    private(set) var steps: [BuildStep] = []
    private(set) var log: String = ""
    private(set) var isRunning = false
    private(set) var succeeded: Bool?
    var error: String?

    @ObservationIgnored @Dependency(\.buildEngine) private var engine
    @ObservationIgnored private var task: Task<Void, Never>?

    var canBuild: Bool { engine.isAvailable() }

    var progress: Double {
        guard !steps.isEmpty else { return isRunning ? 0.02 : 0 }
        let done = steps.filter { $0.state == .done || $0.state == .failed }.count
        return Double(done) / Double(steps.count)
    }

    var currentStepName: String? {
        steps.first { $0.state == .running }?.title
    }

    func select(_ project: Project) {
        guard project.id != self.project?.id, !isRunning else { return }
        self.project = project
        steps = []
        log = ""
        succeeded = nil
        error = nil
    }

    func start() {
        guard let project, !isRunning else { return }
        steps = []
        log = ""
        succeeded = nil
        error = nil
        isRunning = true
        let stream = engine.build(BuildRequest(project: project, configuration: configuration))
        task = Task {
            do {
                for try await event in stream {
                    switch event {
                    case .step(let step):
                        if let index = steps.firstIndex(where: { $0.id == step.id }) {
                            steps[index] = step
                        } else {
                            steps.append(step)
                        }
                    case .log(let text):
                        log += text
                    case .finished(let ok):
                        succeeded = ok
                    }
                }
            } catch is CancellationError {
                error = String(localized: "Stopped.")
            } catch {
                self.error = error.localizedDescription
                succeeded = false
            }
            isRunning = false
            task = nil
        }
    }

    func stop() {
        task?.cancel()
    }
}
