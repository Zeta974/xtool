import Foundation
import Synchronization
import Testing
@testable import XToolBuild

@Suite(.serialized) struct CompilerPoolTests {
    private struct Record {
        var running: [String] = []
        var most = 0
        var mixedFolders = false
        var wrongFolder = false
        var copies = 0
        var hadCompany = false
    }

    /// Runs tools in turns of two folders, and returns what happened.
    private func run(
        _ count: Int, limit: Int, memory: Int = .max, status: @escaping @Sendable (Int) -> Int32 = { _ in 0 },
        alone: @escaping @Sendable (Int) -> Bool = { _ in false }
    ) async throws -> Record {
        let pool = CompilerPool(first: { _, _, _, _ in 0 }, availableMemory: { memory })
        final class Box: Sendable { let record = Mutex(Record()) }
        let box = Box()
        pool.configure(limit: limit, spares: 1) {
            box.record.withLock { $0.copies += 1 }
            return { _, _, _, _ in 0 }
        }
        let folders = try ["a", "b"].map { name in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pool-\(name)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder.resolvingSymlinksInPath().path
        }
        await withTaskGroup { group in
            for index in 0..<count {
                let folder = folders[index % 2]
                group.addTask {
                    await withCheckedContinuation { continuation in
                        pool.run(in: folder, alone: alone(index)) { _, _ in
                            box.record.withLock {
                                $0.running.append(folder)
                                $0.most = max($0.most, $0.running.count)
                                if Set($0.running).count > 1 { $0.mixedFolders = true }
                            }
                            Thread.sleep(forTimeInterval: 0.02)
                            box.record.withLock {
                                if alone(index), $0.running.count > 1 { $0.hadCompany = true }
                                if !FileManager.default.currentDirectoryPath.hasSuffix(folder) { $0.wrongFolder = true }
                                $0.running.remove(at: $0.running.firstIndex(of: folder)!)
                            }
                            continuation.resume()
                            return status(index)
                        }
                    }
                }
            }
        }
        return box.record.withLock { $0 }
    }

    @Test func runsSeveralToolsInOneFolder() async throws {
        let record = try await run(20, limit: 3)
        #expect(record.most == 3)
        #expect(record.copies == 2)
        #expect(!record.mixedFolders && !record.wrongFolder)
    }

    @Test func runsSomeToolsAlone() async throws {
        let record = try await run(24, limit: 3, alone: { $0 % 5 == 0 })
        #expect(record.most == 3)
        #expect(!record.hadCompany && !record.mixedFolders && !record.wrongFolder)
    }

    @Test func runsOneToolWithLittleMemory() async throws {
        let record = try await run(6, limit: 3, memory: 100 << 20)
        #expect(record.most == 1)
        #expect(record.copies == 0)
    }

    @Test func replacesCrashedCopies() async throws {
        let one = try await run(6, limit: 1) { $0 == 0 ? 139 : 0 }
        #expect(one.copies == 1)
        // More crashes than there are copies for
        let all = try await run(12, limit: 2) { _ in 139 }
        #expect(all.copies == 2)
        #expect(!all.mixedFolders)
    }

    @Test func runsToolsForAnyFolderWithOthers() async {
        let pool = CompilerPool(first: { _, _, _, _ in 0 }, availableMemory: { .max })
        pool.configure(limit: 2, spares: 0) { { _, _, _, _ in 0 } }
        // Each waits for the other, so this only ends if they run together.
        let started = [DispatchSemaphore(value: 0), DispatchSemaphore(value: 0)]
        await withTaskGroup { group in
            for (index, folder) in [FileManager.default.temporaryDirectory.path, nil].enumerated() {
                group.addTask {
                    await withCheckedContinuation { continuation in
                        pool.run(in: folder) { _, _ in
                            started[index].signal()
                            let result = started[1 - index].wait(timeout: .now() + 10)
                            #expect(result == .success)
                            continuation.resume()
                            return 0
                        }
                    }
                }
            }
        }
    }
}
