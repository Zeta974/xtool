import Foundation
import os

/// SwiftBuild and the compilers, in the frameworks that come with the app (see iOS/BuildEngine and
/// iOS/CompilerEngine). They are only loaded for the first build: they are large.
struct BuildLibrary: Sendable {
    /// What `DeviceBuild` in Sources/XToolBuild reads.
    struct Request: Encodable, Sendable {
        var project: String
        var root: String
        var scheme: String?
        var configuration: String
        var triple = "arm64-apple-ios"
        var output: String
        var configurationDirectory = URL.applicationSupportDirectory.path
        var compiler = BuildLibrary.file("XToolCompiler").path
        var macros: String? = BuildLibrary.file("XToolMacros").path
        var metalRunner: String? = BuildLibrary.file("XMetal").path
        /// Apple's `metal`, if the project needs it
        var metal: String?
        var manifests: String? = BuildLibrary.file("XToolManifests").path
        var cache: String? = URL.cachesDirectory.appendingPathComponent("SwiftPackages").path
        var resources: String
        /// How many compilers may run at the same time
        var jobs: Int?
    }

    struct Product: Decodable, Sendable {
        var app: String
        var teamID: String?
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
    }

    private typealias Start = @convention(c) (
        UnsafePointer<CChar>, UnsafeMutableRawPointer?,
        @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?,
        @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<UInt8>, Int) -> Void,
        @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void
    ) -> UnsafeMutableRawPointer
    private typealias Use = @convention(c) (UnsafeMutableRawPointer) -> Void

    private let start: Start
    private let cancel: Use
    private let release: Use

    static let isIncluded = ["XToolBuild", "XToolCompiler", "XToolManifests"].allSatisfy {
        FileManager.default.fileExists(atPath: file($0).path)
    }

    /// Clang's own headers, which have to fit the compiler and not Xcode's.
    static var clangHeaders: URL? {
        let headers = file("XToolCompiler").deletingLastPathComponent().appendingPathComponent("clang/include")
        return FileManager.default.fileExists(atPath: headers.path) ? headers : nil
    }

    /// Where SwiftBuild's own files are
    static var resources: URL { file("XToolBuild").deletingLastPathComponent() }

    static func file(_ name: String) -> URL {
        (Bundle.main.privateFrameworksURL ?? Bundle.main.bundleURL)
            .appendingPathComponent("\(name).framework/\(name)")
    }

    /// The compiler that this app has loaded: swift-driver keeps the first one until the app is closed.
    private static let loadedCompiler = OSAllocatedUnfairLock<String?>(initialState: nil)

    static func checkCompiler(_ compiler: String) throws {
        let isSame = loadedCompiler.withLock { loaded in
            if loaded == nil { loaded = compiler }
            return loaded == compiler
        }
        guard isSame else {
            throw Failure(errorDescription: String(localized: """
            This SDK needs another compiler than the last build. \
            Close xtool in the app switcher, open it again and build.
            """))
        }
    }

    init() throws {
        guard let library = dlopen(Self.file("XToolBuild").path, RTLD_NOW | RTLD_LOCAL),
              let start = dlsym(library, "xtool_build_start"),
              let cancel = dlsym(library, "xtool_build_cancel"),
              let release = dlsym(library, "xtool_build_release")
        else { throw Failure(errorDescription: dlerror().map { String(cString: $0) }) }
        self.start = unsafeBitCast(start, to: Start.self)
        self.cancel = unsafeBitCast(cancel, to: Use.self)
        self.release = unsafeBitCast(release, to: Use.self)
    }

    /// What the C functions get back as `context`.
    private final class Callbacks: Sendable {
        let sign: @Sendable (URL) throws -> Void
        let log: @Sendable (Data) -> Void
        let finished: AsyncStream<Result<Product, any Error>>.Continuation

        init(
            sign: @escaping @Sendable (URL) throws -> Void,
            log: @escaping @Sendable (Data) -> Void,
            finished: AsyncStream<Result<Product, any Error>>.Continuation
        ) {
            self.sign = sign
            self.log = log
            self.finished = finished
        }
    }

    private struct Build: @unchecked Sendable { var pointer: UnsafeMutableRawPointer }

    /// - Parameter sign: Signs a library that the app is about to load, on any thread
    func build(
        _ request: Request,
        sign: @escaping @Sendable (URL) throws -> Void,
        log: @escaping @Sendable (Data) -> Void
    ) async throws -> Product {
        let request = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        let (results, finished) = AsyncStream.makeStream(of: Result<Product, any Error>.self)
        let callbacks = Unmanaged.passRetained(Callbacks(sign: sign, log: log, finished: finished))
        let build = Build(pointer: start(request, callbacks.toOpaque(), { context, file in
            guard let context else { return nil }
            let callbacks = Unmanaged<Callbacks>.fromOpaque(context).takeUnretainedValue()
            do {
                try callbacks.sign(URL(fileURLWithPath: String(cString: file)))
                return nil
            } catch {
                // XToolBuild frees it.
                return strdup(error.localizedDescription)
            }
        }, { context, text, size in
            guard let context else { return }
            Unmanaged<Callbacks>.fromOpaque(context).takeUnretainedValue().log(Data(bytes: text, count: size))
        }, { context, result, error in
            guard let context else { return }
            // The last call: this gives back what passRetained took.
            let callbacks = Unmanaged<Callbacks>.fromOpaque(context).takeRetainedValue()
            callbacks.finished.yield(Result {
                if let error { throw Failure(errorDescription: String(cString: error)) }
                guard let result else { throw CancellationError() }
                return try JSONDecoder().decode(Product.self, from: Data(String(cString: result).utf8))
            })
            callbacks.finished.finish()
        }))
        defer { release(build.pointer) }
        // In a task of its own: a cancelled task would stop waiting before the build has stopped.
        let waiting = Task { await results.first { _ in true } }
        let result = await withTaskCancellationHandler {
            await waiting.value
        } onCancel: {
            cancel(build.pointer)
        }
        guard let result else { throw CancellationError() }
        return try result.get()
    }
}
