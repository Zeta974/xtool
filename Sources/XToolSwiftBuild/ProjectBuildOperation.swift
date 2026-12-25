import PackLib
import XCLIUtils
import Foundation
import SwiftBuild
import XUtils

struct ProjectBuildResult: Sendable {
    var url: URL
    var bundleID: String
}

struct ProjectBuildOperation {
    let buildCoordinator: BuildCoordinator
    let verbose: Bool
    /// Where the built product is copied (`<project>/xtool`). Not taken from the current
    /// directory, which can change while the build runs (it was `/` in `dev run` on Android).
    var outputDirectory: URL = URL(filePath: "xtool").absoluteURL

    func run() async throws -> ProjectBuildResult {
        let (_, bundleID, installedProduct) = try await buildCoordinator.mainProductDetails()

        Signposter.track("Starting build")

        let operation = try await buildCoordinator.createBuildOperation()
        let failures = FailedTaskReporter()
        var phases = BuildPhaseTracker()
        var timings = TaskTimings()
        try await withTaskCancellationHandler {
            for await event in try await operation.start() {
                printEvent(event)
                if let (phase, state) = phases.handle(event) { d.buildPhaseHandler(phase, state) }
                if StepTimer.isEnabled { timings.handle(event) }
                if !verbose, let report = failures.handle(event) {
                    d.out.print(report)
                }
            }
            await operation.waitForCompletion()
        } onCancel: {
            operation.cancel()
        }
        try Task.checkCancellation()
        if StepTimer.isEnabled { stderrPrint("\n\(timings.summary)") }
        switch operation.state {
        case .succeeded:
            break
        case .requested, .running:
            throw Console.Error("Internal error: build operation did not complete")
        case .aborted, .cancelled:
            throw CancellationError()
        case .failed:
            d.out.print()
            throw Console.Error("Build failed")
        }

        Signposter.track("Build completed")

        let xtoolDir = outputDirectory
        let output = xtoolDir.appending(path: installedProduct.lastPathComponent)
        let staging = xtoolDir.appending(path: ".xtool-tmp/copy-stage")
        try FileManager.default.atomicallyCopyItem(at: installedProduct, to: output, via: staging)

        if verbose {
            d.out.print("Build completed.")
        } else {
            printProgress(100, targetName: nil, message: "Build completed.\n")
        }

        return ProjectBuildResult(url: output, bundleID: bundleID)
    }

    private func printEvent(_ event: SwiftBuildMessage) {
        if verbose {
            d.out.print("\(event)")
        } else {
            switch event {
            case .diagnostic(let diagnostic):
                switch diagnostic.kind {
                case .note, .remark: return
                case .warning, .error: break
                }
                d.out.print("""
                \n\(diagnostic.kind.rawValue): \
                \(diagnostic.location.userDescription.map { "\($0): " } ?? "")\
                \(diagnostic.message)
                """)
            case .didUpdateProgress(let progress):
                printProgress(
                    progress.percentComplete,
                    targetName: progress.targetName ?? "Building",
                    message: progress.message,
                )
            default:
                break
            }
        }
    }

    private func printProgress(_ percentComplete: Double, targetName: String?, message: String) {
        let progress = percentComplete == -1 ? "0%" : "\(String(format: "%.2f", percentComplete))%"
        d.out.print("\u{1B}[2K\r[\(progress)] \(targetName.map { "\($0) " } ?? "")\(message)", terminator: "")
    }
}

fileprivate extension SwiftBuild.SwiftBuildMessage.DiagnosticInfo.Location {
    var userDescription: String? {
        switch self {
        case .path(let path, let fileLocation):
            switch fileLocation {
            case .textual(let line, let column):
                var description = "\(path):\(line)"
                if let column { description += ":\(column)" }
                return description
            case .object(let identifier):
                return "\(path):\(identifier)"
            case .none:
                return path
            }

        case .buildSettings(let names):
            return names.joined(separator: ", ")

        case .buildFiles(let buildFiles, let targetGUID):
            return "\(targetGUID): " + buildFiles.map { String(describing: $0) }.joined(separator: ", ")

        case .unknown:
            return nil
        }
    }
}

/// How long SwiftBuild's tasks took, added up by kind (for `XTL_TIMINGS=1`).
private struct TaskTimings {
    private var running: [Int: (kind: String, start: ContinuousClock.Instant)] = [:]
    private var totals: [String: (count: Int, duration: Duration)] = [:]
    private let start = ContinuousClock.now
    private var firstTask: ContinuousClock.Instant?
    private static let planningTasks: Set = [
        "ComputeTargetDependencyGraph", "GatherProvisioningInputs", "CreateBuildDescription",
    ]

    mutating func handle(_ event: SwiftBuildMessage) {
        let now = ContinuousClock.now
        switch event {
        case .taskStarted(let info):
            let kind = info.ruleInfo.split(separator: " ").first.map(String.init) ?? "Other"
            // SwiftBuild reports its planning as tasks, too.
            if !Self.planningTasks.contains(kind) { firstTask = firstTask ?? now }
            running[info.taskID] = (kind, now)
        case .taskComplete(let info):
            guard let task = running.removeValue(forKey: info.taskID) else { return }
            totals[task.kind, default: (0, .zero)].count += 1
            totals[task.kind, default: (0, .zero)].duration += now - task.start
        default:
            break
        }
    }

    /// Tasks run at the same time, so the times add up to more than the build took.
    var summary: String {
        let planning = StepTimer.format((firstTask ?? .now) - start)
        let kinds = totals.sorted { $0.value.duration > $1.value.duration }.prefix(15).map { kind, total in
            "[timing]   \(kind): \(StepTimer.format(total.duration)) in \(total.count) task(s)"
        }
        return (["[timing] SwiftBuild planned for \(planning), then ran:"] + kinds).joined(separator: "\n")
    }
}

/// Like xcodebuild, shows the command and output of each failed task (e.g. the linker's
/// errors), which the build otherwise only summarizes as "Linker command failed".
private final class FailedTaskReporter {
    private var tasks: [Int: (rule: String, command: String?)] = [:]
    private var output: [Int: String] = [:]

    func handle(_ event: SwiftBuildMessage) -> String? {
        switch event {
        case .taskStarted(let info):
            tasks[info.taskID] = (info.ruleInfo, info.commandLineDisplayString)
        case .taskOutput(let info):
            output[info.taskID, default: ""] += info.data
        case .taskComplete(let info):
            defer {
                tasks[info.taskID] = nil
                output[info.taskID] = nil
            }
            guard info.result == .failed, let task = tasks[info.taskID] else { return nil }
            var lines = ["", "\u{1B}[2K\r\(task.rule)"]
            if let command = task.command { lines.append("    \(command)") }
            if let text = output[info.taskID], !text.isEmpty { lines.append(text) }
            return lines.joined(separator: "\n")
        default:
            break
        }
        return nil
    }
}
