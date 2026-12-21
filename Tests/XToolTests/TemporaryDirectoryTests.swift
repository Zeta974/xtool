import Foundation
import Testing
import XUtils

@Suite struct TemporaryDirectoryTests {
    private let caches = FileManager.default.temporaryDirectory
        .appending(path: "TemporaryDirectoryTests-\(UUID().uuidString)")

    @Test func prunesDirectoriesOfExitedProcesses() throws {
        defer { try? FileManager.default.removeItem(at: caches) }
        let root = caches
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        // a directory whose owner exited
        let exited = root.appending(path: "pid-1-0")
        try FileManager.default.createDirectory(at: exited, withIntermediateDirectories: true)
        _ = FileManager.default.createFile(atPath: exited.path + ".lock", contents: nil)

        // a directory whose owner is still running
        let running = root.appending(path: "pid-2-0")
        try FileManager.default.createDirectory(at: running, withIntermediateDirectories: true)
        let lock = try FileDescriptor.open(
            FilePath(running.path + ".lock"), .readWrite, options: [.create, .closeOnExec],
            permissions: .ownerReadWrite
        )
        defer { try? lock.close() }
        #expect(try lock.tryLock(mode: .exclusive))

        try TemporaryDirectory.claimRoot(in: caches)

        #expect(!FileManager.default.fileExists(atPath: exited.path))
        #expect(!FileManager.default.fileExists(atPath: exited.path + ".lock"))
        #expect(running.dirExists)
        #expect(FileManager.default.fileExists(atPath: running.path + ".lock"))
    }

    @Test func childProcessesDoNotInheritTheLock() throws {
        defer { try? FileManager.default.removeItem(at: caches) }
        try TemporaryDirectory.claimRoot(in: caches)

        let pid = ProcessInfo.processInfo.processIdentifier
        let lockPath = caches.appending(path: "pid-\(pid)-0.lock").path
        var lockStat = stat()
        try #require(stat(lockPath, &lockStat) == 0)

        let descriptors = (0..<getdtablesize()).filter { fd in
            var fdStat = stat()
            return fstat(fd, &fdStat) == 0 && fdStat.st_dev == lockStat.st_dev && fdStat.st_ino == lockStat.st_ino
        }
        try #require(!descriptors.isEmpty)
        for fd in descriptors {
            #expect(fcntl(fd, F_GETFD) & FD_CLOEXEC != 0)
        }
    }
}
