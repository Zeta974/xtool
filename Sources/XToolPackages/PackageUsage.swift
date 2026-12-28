import Basics
import Dispatch
import Foundation

/// What happens until the packages are known, and where the time goes.
final class PackageUsage: @unchecked Sendable {
    /// SwiftPM's parts have no other way to the build, and an app has one at a time.
    nonisolated(unsafe) static var current: PackageUsage?

    /// How long one thing may take before the log says so, and how often it does then
    private static let patience: TimeInterval = 20

    /// Something that takes time
    struct Activity {
        fileprivate let id: UUID
        fileprivate let usage: PackageUsage

        func end() { usage.end(id) }
    }

    private struct Running {
        var name: String
        var start = Date()
    }

    private enum Part { case compiling, running, unpacking }

    private let lock = NSLock()
    private let log: @Sendable (String) -> Void
    private let start = Date()
    private var running: [UUID: Running] = [:]
    private var manifests = 0
    private var times: [Part: TimeInterval] = [:]
    private let timer: any DispatchSourceTimer

    init(log: @escaping @Sendable (String) -> Void) {
        self.log = log
        timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "sh.xtool.packages"))
        timer.schedule(deadline: .now() + Self.patience, repeating: Self.patience)
        timer.setEventHandler { [weak self] in self?.report() }
        timer.resume()
    }

    deinit { timer.cancel() }

    // MARK: - Activities

    func begin(_ name: String) -> Activity {
        let id = UUID()
        lock.withLock { running[id] = Running(name: name) }
        return Activity(id: id, usage: self)
    }

    private func end(_ id: UUID) { _ = lock.withLock { running.removeValue(forKey: id) } }

    private func report() {
        let text = slowActivities(at: Date())
        if !text.isEmpty { log("Still " + text.joined(separator: ", ")) }
    }

    /// What has been going on for long, the longest first
    func slowActivities(at now: Date) -> [String] {
        lock.withLock { running.values.sorted { $0.start < $1.start } }.compactMap {
            let time = now.timeIntervalSince($0.start)
            return time < Self.patience / 2 ? nil : "\($0.name) (\(Int(time)) s)"
        }
    }

    func measure<Result>(_ command: ProcessStandIn.Command, _ work: () -> Result) -> Result {
        guard let (part, name) = Self.describe(command.arguments) else { return work() }
        let activity = begin(name)
        let start = Date()
        defer {
            activity.end()
            lock.withLock {
                if part == .compiling { manifests += 1 }
                times[part, default: 0] += Date().timeIntervalSince(start)
            }
        }
        return work()
    }

    private static func describe(_ arguments: [String]) -> (Part, String)? {
        let program = URL(fileURLWithPath: arguments[0]).lastPathComponent
        // SwiftPM calls the program that it makes from one `<package>-manifest`.
        func package(_ file: String) -> String {
            let name = URL(fileURLWithPath: file).lastPathComponent
            return name.hasSuffix("-manifest") ? String(name.dropLast(9)) : name
        }
        if let manifest = ManifestCommand(Array(arguments.dropFirst())) {
            return (.compiling, "compiling the Package.swift of \(package(manifest.output))")
        }
        if arguments.contains("-fileno") { return (.running, "running the Package.swift of \(package(program))") }
        guard program == "unzip", let file = arguments.first(where: { $0.hasSuffix(".zip") }) else { return nil }
        return (.unpacking, "unpacking \(URL(fileURLWithPath: file).lastPathComponent)")
    }

    // MARK: - Log

    /// Tells about downloads, which SwiftPM itself only does in debug messages.
    func read(_ message: String) {
        if let file = Self.download(in: message) { log("Downloading \(file)") }
    }

    /// The library that a debug message is about, when its download starts
    static func download(in message: String) -> String? {
        guard let match = message.wholeMatch(of: /downloading (https:\S+) to .*/) else { return nil }
        return URL(string: String(match.1))?.lastPathComponent
    }

    /// Some of it happens at the same time, so the parts can be more than the whole.
    func finish() {
        timer.cancel()
        let text = lock.withLock {
            func seconds(_ time: TimeInterval) -> String { String(format: "%.1f s", time) }
            func time(_ part: Part) -> String { seconds(times[part] ?? 0) }
            return "Packages: \(seconds(Date().timeIntervalSince(start))), "
                + "\(manifests) Package.swift files compiled (\(time(.compiling))) "
                + "and run (\(time(.running))), libraries unpacked (\(time(.unpacking)))"
        }
        log(text)
    }
}
