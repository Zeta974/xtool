import Dependencies
import Foundation
import Observation

/// Streams the selected device's log. A phone logs hundreds of lines a second, so they're
/// collected and shown a few times a second, keeping the newest ones.
@MainActor
@Observable
final class ConsoleController {
    struct Line: Identifiable, Hashable {
        var id: Int
        var text: String
    }

    private(set) var lines: [Line] = []
    private(set) var isRunning = false
    var error: String?
    /// Only this process, e.g. "MyApp". Applies to lines as they arrive.
    var process = "" {
        didSet { if process != oldValue { lines = [] } }
    }

    @ObservationIgnored @Dependency(\.devices) private var client
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var pending: [Line] = []
    @ObservationIgnored private var nextID = 0
    @ObservationIgnored private var flushTask: Task<Void, Never>?

    private static let limit = 3000

    func start(devices: DeviceController) {
        guard task == nil else { return }
        error = nil
        isRunning = true
        task = Task {
            var udid: String?
            do {
                let target = try await devices.prepareSelected()
                udid = target
                for try await line in try await client.console(target) { receive(line) }
            } catch is CancellationError {
                // stopped
            } catch {
                self.error = error.userMessage
                if let udid { devices.markLost(udid) }
            }
            flush()
            isRunning = false
            task = nil
        }
    }

    func stop() { task?.cancel() }

    func clear() {
        lines = []
        pending = []
    }

    var text: String { lines.map(\.text).joined(separator: "\n") }

    private func receive(_ line: String) {
        let process = process.trimmingCharacters(in: .whitespaces)
        if !process.isEmpty, !line.contains(" \(process)["), !line.contains(" \(process)(") { return }
        pending.append(Line(id: nextID, text: line))
        nextID += 1
        guard flushTask == nil else { return }
        flushTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            flushTask = nil
            flush()
        }
    }

    private func flush() {
        guard !pending.isEmpty else { return }
        lines.append(contentsOf: pending)
        pending = []
        if lines.count > Self.limit { lines.removeFirst(lines.count - Self.limit) }
    }
}
