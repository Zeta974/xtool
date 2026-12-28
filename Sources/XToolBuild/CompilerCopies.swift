#if canImport(Android)
import Android
#endif
import Foundation

/// How a compiler library is loaded more than once, which needs a file for each time.
struct CompilerCopies: Sendable {
    /// How many tools may run at the same time
    var limit: Int
    var folder: URL
    /// iOS only loads libraries that are signed like the app.
    var sign: @Sendable (_ file: String) throws -> Void
    var log: @Sendable (String) -> Void

    fileprivate func load(_ library: String) throws -> CompilerPool.Run {
        let files = FileManager.default
        let copy = folder.appendingPathComponent(UUID().uuidString)
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            // Takes no space where the file system can share it. Loaded files stay after their removal.
            try files.copyItem(at: URL(fileURLWithPath: library).resolvingSymlinksInPath(), to: copy)
            defer { try? files.removeItem(at: copy) }
            let handle: UnsafeMutableRawPointer
            do {
                handle = try CompilerLibrary.open(copy.path)
            } catch {
                // The signature of the app's own library is good for a copy. Other ones may not be.
                try sign(copy.path)
                handle = try CompilerLibrary.open(copy.path)
            }
            return try CompilerPools.function(in: handle, of: library)
        } catch {
            log("warning: Can't use more compilers at the same time: \(error)")
            throw error
        }
    }
}

/// Keeps the loaded copies for later builds, because libraries stay in memory.
final class CompilerPools: @unchecked Sendable {
    static let shared = CompilerPools()

    private let lock = NSLock()
    private var pools: [String: CompilerPool] = [:]

    func pool(for library: String, handle: UnsafeMutableRawPointer, copies: CompilerCopies?) throws -> CompilerPool {
        let first = try Self.function(in: handle, of: library)
        let pool = lock.withLock {
            let pool = pools[library] ?? CompilerPool(first: first)
            pools[library] = pool
            return pool
        }
        // Older libraries share more than the current folder.
        if let copies, Self.interface(of: handle) >= 2 {
            pool.configure(limit: copies.limit, spares: 4) { try copies.load(library) }
        } else {
            pool.configure(limit: 1, spares: 0) { first }
        }
        return pool
    }

    fileprivate static func function(in handle: UnsafeMutableRawPointer, of library: String) throws -> CompilerPool.Run {
        guard let run = dlsym(handle, "xtool_compiler_run") else {
            throw CompilerLibrary.LoadError(description: "\(library) isn't xtool's compiler")
        }
        // Prepares what the first run would: callers ask for the version first.
        if let version = dlsym(handle, "xtool_compiler_version") {
            typealias Version = @convention(c) () -> UnsafePointer<CChar>
            _ = unsafeBitCast(version, to: Version.self)()
        }
        return unsafeBitCast(run, to: CompilerPool.Run.self)
    }

    private static func interface(of handle: UnsafeMutableRawPointer) -> Int32 {
        guard let interface = dlsym(handle, "xtool_compiler_interface") else { return 1 }
        typealias Interface = @convention(c) () -> Int32
        return unsafeBitCast(interface, to: Interface.self)()
    }
}
