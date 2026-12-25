import Dependencies
import Foundation
import Observation

/// An app on a device that can be debugged: one signed for development.
struct DebugTarget: Codable, Hashable, Sendable {
    var name: String
    var bundleID: String
    /// The app that was built here, below the home folder. It tells which code is where.
    var build: String?
}

/// Runs an app under the debugger, and collects what it prints and how much it uses.
@MainActor
@Observable
final class DebugController {
    enum State: Hashable {
        case idle
        case starting(String, progress: Double?)
        case running
        case paused
    }

    private(set) var state: State = .idle
    private(set) var target: DebugTarget? {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(target), forKey: Self.targetKey) }
    }
    private(set) var log: [LogEntry] = []
    private(set) var cpu: Double?
    private(set) var memory: Double?
    /// How often the app crashed since it was chosen
    private(set) var crashes = 0
    /// The apps on the device that a debugger can open
    private(set) var apps: [DebugTarget] = []
    private(set) var isLoadingApps = false
    var error: String?

    @ObservationIgnored @Dependency(\.devices) private var client
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var commands: AsyncStream<DebugCommand>.Continuation?
    @ObservationIgnored private var lineCount = 0
    @ObservationIgnored private let keepAwake = KeepAwake()

    private static let targetKey = "debug.target"
    private static let limit = 3000

    init() {
        target = UserDefaults.standard.data(forKey: Self.targetKey)
            .flatMap { try? JSONDecoder().decode(DebugTarget.self, from: $0) }
    }

    var isActive: Bool { state != .idle }

    func choose(_ target: DebugTarget) {
        guard !isActive else { return }
        if target.bundleID != self.target?.bundleID {
            log = []
            crashes = 0
        }
        self.target = target
        error = nil
    }

    /// Takes the app that was just built and installed.
    func choose(built app: URL, bundleID: String) {
        let home = URL.homeDirectory.path + "/"
        choose(DebugTarget(
            name: app.deletingPathExtension().lastPathComponent, bundleID: bundleID,
            build: app.path.hasPrefix(home) ? String(app.path.dropFirst(home.count)) : nil
        ))
    }

    func loadApps(devices: DeviceController) async {
        guard !isLoadingApps else { return }
        isLoadingApps = true
        defer { isLoadingApps = false }
        do {
            let udid = try await devices.prepareSelected()
            let found = try await client.debuggableApps(udid)
            // Keep what's known about the ones built here.
            apps = found.filter { !isXTool($0, on: devices) }.map { $0.bundleID == target?.bundleID ? target ?? $0 : $0 }
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.userMessage }
        }
    }

    /// Whether it's the app this code runs in.
    private func isXTool(_ app: DebugTarget, on devices: DeviceController) -> Bool {
        app.bundleID == Bundle.main.bundleIdentifier && devices.isThisDeviceSelected
    }

    func start(devices: DeviceController) {
        guard let target, task == nil else { return }
        guard !isXTool(target, on: devices) else {
            error = String(localized: """
            xtool can't debug itself: pausing it would also stop the debugger. Pick another iPhone, or debug \
            it with xtool on a computer.
            """)
            return
        }
        error = nil
        log = []
        (cpu, memory) = (nil, nil)
        state = .starting(String(localized: "Looking for the device"), progress: nil)
        let (stream, commands) = AsyncStream.makeStream(of: DebugCommand.self)
        self.commands = commands
        // The app that opens may be on this iPhone, which puts xtool in the background.
        keepAwake.start()
        task = Task {
            var udid: String?
            do {
                let device = try await devices.prepareSelected()
                udid = device
                for try await event in client.debug(DebugRequest(target: target, udid: device), stream) { handle(event) }
            } catch {
                if !Task.isCancelled, !(error is CancellationError) {
                    self.error = error.userMessage
                    if let udid { devices.markLost(udid) }
                }
            }
            state = .idle
            self.commands = nil
            task = nil
            keepAwake.stop()
        }
    }

    func send(_ command: DebugCommand) {
        if case .line(let text) = command { add("(lldb) \(text)", source: "", kind: .success) }
        commands?.yield(command)
    }

    /// Ends the app, or what's being done to open it.
    func stop() {
        switch state {
        case .running, .paused: send(.stop)
        case .starting: task?.cancel()
        case .idle: break
        }
    }

    func clear() { log = [] }

    var text: String { log.map(\.line).joined(separator: "\n") }

    private func handle(_ event: DebugEvent) {
        switch event {
        case .stage(let title, let progress):
            state = .starting(title, progress: progress)
        case .started(let pid):
            state = .running
            add(String(localized: "Opened \(target?.name ?? "") (process \(Int(pid)))"), kind: .success)
        case .output(let text):
            for line in text.split(whereSeparator: \.isNewline) {
                add(String(line), channel: .app, kind: line.contains("Fatal error:") ? .error : LogEntry.kind(of: String(line)))
            }
        case .system(var entry):
            entry.id = lineCount
            entry.channel = entry.library.hasPrefix("CFNetwork") || entry.library == "Network" ? .network : .system
            append([entry])
        case .metrics(let cpu, let memory):
            self.cpu = cpu ?? self.cpu
            self.memory = memory ?? self.memory
        case .paused(let pause):
            state = .paused
            if pause.isCrash { crashes += 1 }
            let place = pause.frames.first { $0.isInApp }.map { "\n    \($0.place)" } ?? ""
            add(pause.title + place, kind: pause.isCrash ? .error : .warning)
        case .resumed:
            state = .running
        case .answer(let text):
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) { add(String(line)) }
        case .ended(let text):
            add(text, kind: .warning)
        }
    }

    private func add(_ text: String, source: String = "", channel: LogEntry.Channel = .debugger, kind: LogEntry.Kind = .plain) {
        append([LogEntry(
            id: lineCount, time: LogEntry.time(of: .now), source: source, text: text, kind: kind, channel: channel
        )])
    }

    private func append(_ entries: [LogEntry]) {
        lineCount += entries.count
        log += entries
        if log.count > Self.limit { log.removeFirst(log.count - Self.limit) }
    }
}
