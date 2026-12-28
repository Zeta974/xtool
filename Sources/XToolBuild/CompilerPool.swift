import Foundation
#if canImport(os)
import os
#endif

/// Copies of the compiler library, each of which runs one tool at a time.
///
/// They share this process's current folder. So tools that need theirs to be the current one only run
/// at the same time if it's the same folder: see ``CurrentFolder``.
final class CompilerPool: @unchecked Sendable {
    typealias Run = @convention(c) (
        _ argc: Int32, _ argv: UnsafePointer<UnsafePointer<CChar>?>?,
        _ directory: UnsafePointer<CChar>?, _ output: Int32
    ) -> Int32

    /// What a tool may need, with some room for the ones that already run.
    private static let memoryForAnother = 700 << 20

    /// - Parameter directory: Set if the tool has to go there itself
    typealias Work = @Sendable (_ run: Run, _ directory: String?) -> Int32

    private struct Job {
        var directory: String?
        var alone: Bool
        var work: Work
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "sh.xtool.compiler", qos: .userInitiated, attributes: .concurrent)
    private let home = FileManager.default.currentDirectoryPath
    private var idle: [Run]
    private var load: @Sendable () throws -> Run
    private var spares = 0
    private var limit = 1
    private let availableMemory: @Sendable () -> Int
    private var running = 0
    /// The current folder, and how many of the running tools need it
    private var directory: String
    private var needingDirectory = 0
    private var isAlone = false
    private var waiting: [Job] = []
    private var usage = CompilerUsage()

    init(first: @escaping Run, availableMemory: @escaping @Sendable () -> Int = CompilerPool.availableMemory) {
        idle = [first]
        load = { first }
        self.availableMemory = availableMemory
        directory = home
    }

    /// Prepares a build.
    ///
    /// - Parameters:
    ///   - limit: How many tools may run at the same time
    ///   - spares: How many copies may take the place of ones that crashed
    ///   - load: Makes one more copy
    func configure(limit: Int, spares: Int, load: @escaping @Sendable () throws -> Run) {
        lock.withLock {
            self.limit = max(limit, 1)
            self.spares = max(self.limit - idle.count, 0) + spares
            self.load = load
            usage = CompilerUsage()
        }
    }

    /// How busy the compilers were since the last ``configure(limit:spares:load:)``.
    var summary: String? {
        lock.withLock {
            usage.count(running: running, hold: nil)
            return usage.description
        }
    }

    /// Runs `work` in `directory` on another thread, with a copy that nothing else uses meanwhile.
    ///
    /// - Parameters:
    ///   - directory: nil if any folder will do
    ///   - alone: Whether nothing else may run meanwhile
    ///   - work: Returns the tool's exit status, 128 or more if it crashed
    func run(in directory: String?, alone: Bool = false, _ work: @escaping Work) {
        lock.withLock {
            waiting.append(Job(directory: directory, alone: alone, work: work))
            startWaiting()
        }
    }

    private func startWaiting() {
        var hold: CompilerUsage.Hold?
        defer { usage.count(running: running, hold: hold) }
        while !waiting.isEmpty, running < limit {
            if running > 0 {
                if isAlone { return hold = .alone }
                if availableMemory() <= Self.memoryForAnother { return hold = .memory }
            }
            guard let index = waiting.firstIndex(where: canStart) else {
                return hold = waiting.contains { !$0.alone } ? .folder : .alone
            }
            guard let copy = idle.popLast() ?? loadCopy() else { return }
            let job = waiting.remove(at: index)
            running += 1
            isAlone = job.alone
            guard let folder = job.directory else {
                queue.async { self.start(job, with: copy, in: nil) }
                continue
            }
            directory = folder
            needingDirectory += 1
            // The library explains why it can't go to a folder.
            let isThere = FileManager.default.changeCurrentDirectoryPath(folder)
            queue.async { self.start(job, with: copy, in: isThere ? nil : folder) }
        }
    }

    private func canStart(_ job: Job) -> Bool {
        if running == 0 { return true }
        return !job.alone && (job.directory == nil || needingDirectory == 0 || job.directory == directory)
    }

    private func start(_ job: Job, with copy: @escaping Run, in directory: String?) {
        let status = job.work(copy, directory)
        lock.withLock {
            running -= 1
            if job.directory != nil { needingDirectory -= 1 }
            // After a crash a copy can be in any state. It's used again only if there's no other.
            if status < 128 {
                idle.append(copy)
            } else if idle.isEmpty, running == 0 {
                idle.append(loadCopy() ?? copy)
            }
            if running == 0, waiting.isEmpty { _ = FileManager.default.changeCurrentDirectoryPath(home) }
            startWaiting()
        }
    }

    private func loadCopy() -> Run? {
        guard spares > 0 else { return nil }
        spares -= 1
        guard let copy = try? load() else {
            spares = 0
            return nil
        }
        return copy
    }

    static let availableMemory: @Sendable () -> Int = {
        #if os(iOS)
        Int(os_proc_available_memory())
        #else
        .max
        #endif
    }
}
