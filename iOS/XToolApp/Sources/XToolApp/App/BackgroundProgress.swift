import BackgroundTasks
import UIKit

/// Shows how far some long work is in the Dynamic Island and on the Lock Screen, and lets it go on
/// while another app is on the screen.
///
/// iOS draws it. The work doesn't wait for it, and also runs if iOS doesn't start it.
@MainActor
final class BackgroundProgress {
    private static let units: Int64 = 1000

    private let keepAwake = KeepAwake()
    private var title = ""
    private var detail = ""
    private(set) var fraction = 0.0
    private var onStop: (() -> Void)?
    /// The request that iOS got last
    private var identifier: String?
    private var task: BGContinuedProcessingTask?
    private var lastUpdate: ContinuousClock.Instant?

    var isRunning: Bool { onStop != nil }

    /// Call this while the app is on the screen. `onStop` runs if the person or iOS stops it.
    func start(_ title: String, detail: String, onStop: @escaping () -> Void) {
        end(succeeded: false)
        self.title = title
        self.detail = detail
        fraction = 0
        lastUpdate = nil
        self.onStop = onStop
        // Some versions of iOS 26 stop the task while the iPhone is locked, unless it plays something.
        keepAwake.start()
        submit()
    }

    /// Goes on with the next part of the work, such as installing what was built.
    func goOn(onStop: @escaping () -> Void) {
        guard isRunning else { return }
        self.onStop = onStop
    }

    private func submit() {
        // iOS only takes these with the app's own ID in front, which signing with a free account changes.
        let info = Bundle.main.infoDictionary
        let permitted = info?["BGTaskSchedulerPermittedIdentifiers"] as? [String] ?? []
        guard let bundleID = Bundle.main.bundleIdentifier, permitted.contains("\(bundleID).progress.*") else { return }
        // An identifier can only be registered once each time that the app runs.
        let identifier = "\(bundleID).progress.\(UUID().uuidString)"
        let scheduler = BGTaskScheduler.shared
        let isRegistered = scheduler.register(forTaskWithIdentifier: identifier, using: .main) { @Sendable [weak self] started in
            nonisolated(unsafe) let task = started
            MainActor.assumeIsolated {
                guard let self, let task = task as? BGContinuedProcessingTask, self.identifier == identifier else {
                    // It ended before iOS got to it.
                    task.setTaskCompleted(success: true)
                    return
                }
                self.show(task)
            }
        }
        guard isRegistered else { return }
        self.identifier = identifier
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: detail)
        do { try scheduler.submit(request) } catch { self.identifier = nil }
    }

    private func show(_ task: BGContinuedProcessingTask) {
        self.task = task
        let identifier = identifier
        task.expirationHandler = { @Sendable [weak self] in
            Task { @MainActor in self?.stopped(identifier) }
        }
        task.progress.totalUnitCount = Self.units
        task.progress.completedUnitCount = Int64(fraction * Double(Self.units))
        task.updateTitle(title, subtitle: detail)
    }

    /// Can be called often: iOS gets it once a second.
    func update(_ fraction: Double, detail: String) {
        guard isRunning, lastUpdate.map({ .now - $0 > .seconds(1) }) ?? true else { return }
        lastUpdate = .now
        // iOS stops tasks that don't get any further, so it never goes back.
        self.fraction = max(self.fraction, min(fraction, 1))
        task?.progress.completedUnitCount = Int64(self.fraction * Double(Self.units))
        guard detail != self.detail else { return }
        self.detail = detail
        task?.updateTitle(title, subtitle: detail)
    }

    private func stopped(_ identifier: String?) {
        guard task != nil, identifier == self.identifier else { return }
        let onStop = onStop
        end(succeeded: false)
        onStop?()
    }

    func end(succeeded: Bool) {
        guard isRunning else { return }
        onStop = nil
        if let task {
            if succeeded { task.progress.completedUnitCount = Self.units }
            task.setTaskCompleted(success: succeeded)
        } else if let identifier {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        }
        task = nil
        identifier = nil
        keepAwake.stop()
    }
}
