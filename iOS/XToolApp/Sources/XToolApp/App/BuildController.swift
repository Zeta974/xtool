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
    private(set) var log: [LogEntry] = []
    /// How long the whole build has taken
    private(set) var time = StepTime()
    private(set) var progress: Double = 0
    /// Seconds until the build ends, if it goes like the last one
    private(set) var timeLeft: TimeInterval?
    /// How many things are done, and of how many if that's known
    private(set) var count: String?
    /// What SwiftBuild is doing
    private(set) var activity: String?
    private(set) var isRunning = false
    private(set) var succeeded: Bool?
    /// The repo's projects, when the person has to pick one to build
    private(set) var choices: [String] = []
    /// The project's apps, when the person has to pick one to build
    private(set) var targetChoices: [AppTarget.Summary] = []
    /// All of the picked project's apps, as far as they're known
    private(set) var targets: [AppTarget.Summary] = []
    /// All of the repo's projects, as far as they're known
    private(set) var projectFiles: [String] = []
    /// The app of the last build, not signed yet
    private(set) var app: URL?
    var error: String?

    @ObservationIgnored @Dependency(\.buildEngine) private var engine
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var wasStopped = false
    /// What the engine sent since `log` last changed: a build has thousands of lines.
    @ObservationIgnored private var newLog: [LogEntry] = []
    @ObservationIgnored private var lineCount = 0
    @ObservationIgnored private var estimate = BuildEstimate()
    /// For the Dynamic Island. Goes to the install that follows, if there's one.
    @ObservationIgnored let background = BackgroundProgress()

    var canBuild: Bool { engine.isAvailable() }

    var currentStepName: String? {
        steps.first { $0.state == .running }?.title
    }

    /// What happens now, for the person
    var status: String {
        let activity = activity ?? currentStepName ?? String(localized: "Starting…")
        let left = timeLeft.map {
            // Without the tenths that StepTime shows for a few seconds
            let time = $0 < 9.5 ? String(localized: "\(Int($0.rounded())) s") : StepTime.text($0)
            return String(localized: "about \(time) left")
        }
        return [activity, count, left].compactMap { $0 }.joined(separator: " · ")
    }

    func select(_ project: Project) {
        guard !isRunning else { return }
        if project.id != self.project?.id {
            reset()
            projectFiles = []
        }
        if project.id != self.project?.id || project.projectFile != self.project?.projectFile { targets = [] }
        self.project = project
    }

    /// Looks for the projects in the code that's already here.
    func findProjectFiles() async {
        guard let project else { return }
        let files = await engine.projectFiles(project)
        let targets = await engine.targets(project)
        guard project.id == self.project?.id, project.projectFile == self.project?.projectFile else { return }
        projectFiles = files
        self.targets = targets
    }

    private func reset() {
        steps = []
        log = []
        newLog = []
        lineCount = 0
        time = StepTime()
        progress = 0
        timeLeft = nil
        count = nil
        estimate = BuildEstimate()
        activity = nil
        succeeded = nil
        choices = []
        targetChoices = []
        app = nil
        error = nil
        wasStopped = false
    }

    /// - Parameters:
    ///   - installs: Whether the app is likely to be installed right after this
    ///   - onBuilt: Returns whether it goes on with `background`.
    func start(
        sdk: InstalledSDK, installs: Bool, onBuilt: @escaping (URL) -> Bool, onEnd: @escaping () -> Void
    ) {
        guard let project, !isRunning else { return }
        reset()
        isRunning = true
        time.start()
        let request = BuildRequest(project: project, configuration: configuration, sdk: sdk)
        background.start(project.name, detail: status) { [weak self] in
            self?.stop()
            Notice.show(
                .build, title: String(localized: "The build stopped"), body: String(localized: "Open xtool to go on.")
            )
        }
        Task { await Notice.requestPermission() }
        task = Task {
            // Another SDK means that everything is built again.
            let canContinue = await engine.canContinue(project)
            let isFirst = !canContinue || BuildPace.last(for: request, isFirst: true) == nil
            estimate = BuildEstimate(last: .last(for: request, isFirst: isFirst))
            let stream = engine.build(request)
            let logging = Task {
                while !Task.isCancelled {
                    showNewLog()
                    showProgress()
                    // Installing takes a small part of the time.
                    background.update(progress * (installs ? 0.9 : 1), detail: status)
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
            do {
                for try await event in stream { handle(event) }
                try Task.checkCancellation()
                if choices.isEmpty, targetChoices.isEmpty { succeeded = app != nil }
            } catch {
                self.error = Task.isCancelled || error is CancellationError
                    ? String(localized: "Stopped.") : error.userMessage
                succeeded = false
            }
            logging.cancel()
            showNewLog()
            time.stop()
            timeLeft = nil
            count = nil
            if succeeded == true {
                var pace = estimate.pace
                pace.finish(at: time.seconds(at: .now))
                pace.save(for: request, isFirst: isFirst)
            }
            // The engine doesn't tell about its steps any more once it's stopped.
            for index in steps.indices where steps[index].state == .running {
                steps[index].state = .failed
                steps[index].time.stop()
            }
            activity = nil
            isRunning = false
            task = nil
            onEnd()
            if succeeded == true, let app, onBuilt(app) { return }
            endBackground(of: project)
        }
    }

    private func endBackground(of project: Project) {
        // It isn't running any more if the person stopped it there.
        let wasRunning = background.isRunning
        background.end(succeeded: succeeded != false)
        guard wasRunning, !wasStopped else { return }
        if succeeded == nil {
            Notice.show(
                .build, title: String(localized: "What do you want to build?"),
                body: String(localized: "\(project.name) has several apps or projects. Pick one in xtool.")
            )
        } else {
            Notice.ended(
                .build, succeeded: succeeded == true,
                title: succeeded == true
                    ? String(localized: "\(project.name) is built") : String(localized: "\(project.name) wasn't built"),
                body: error ?? String(localized: "It took \(StepTime.text(time.seconds(at: .now))).")
            )
        }
    }

    private func handle(_ event: BuildEvent) {
        switch event {
        case .step(let step):
            var step = step
            let index = steps.firstIndex { $0.id == step.id }
            // A step can go on after a pause.
            if let index { step.time = steps[index].time }
            if step.state == .running { step.time.start() } else { step.time.stop() }
            if let index { steps[index] = step } else { steps.append(step) }
        case .progress(let progress):
            estimate.update(progress, at: time.seconds(at: .now))
            activity = progress.target.map { String(localized: "Building \($0)") } ?? activity
        case .log(let text):
            let now = LogEntry.time(of: .now)
            // The library also writes for terminals, where this clears the line.
            let text = text.replacing("\u{1B}[2K", with: "")
            for line in text.split(whereSeparator: \.isNewline) where !line.allSatisfy(\.isWhitespace) {
                let line = String(line)
                newLog.append(LogEntry(id: lineCount, time: now, text: line, kind: LogEntry.kind(of: line)))
                lineCount += 1
            }
        case .choices(let choices):
            self.choices = choices
        case .targets(let targets):
            targetChoices = targets
        case .built(let app):
            progress = 1
            self.app = app
        }
    }

    private func showProgress() {
        estimate.advance(to: time.seconds(at: .now))
        progress = max(progress, estimate.fraction)
        timeLeft = estimate.secondsLeft
        count = if estimate.started == 0 {
            nil
        } else if let total = estimate.expectedTotal {
            String(localized: "\(estimate.started) of \(total)")
        } else {
            String(localized: "\(estimate.started) done")
        }
    }

    /// Goes on with the log of the build, for the install that follows it.
    func add(log text: String) {
        handle(.log(text))
        showNewLog()
    }

    private func showNewLog() {
        guard !newLog.isEmpty else { return }
        log += newLog
        newLog = []
    }

    func stop() {
        wasStopped = isRunning
        task?.cancel()
    }
}
