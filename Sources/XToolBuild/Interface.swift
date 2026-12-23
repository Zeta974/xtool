import Foundation

// What the iPhone app calls. The app gets this library ready-made, so it doesn't have to compile
// SwiftBuild, and a Swift library's own interface only fits the compiler that made it.

private final class RunningBuild: Sendable {
    let task: Task<Void, Never>
    init(task: Task<Void, Never>) { self.task = task }
}

private struct Context: @unchecked Sendable {
    var pointer: UnsafeMutableRawPointer?
}

/// Starts a build.
///
/// - Parameters:
///   - request: A ``DeviceBuild`` as JSON
///   - sign: Signs a library so that the app may load it. Returns an error message to `free`, or nil
///   - log: Called with each piece of output, on any thread
///   - finished: Called once, with the result as JSON, or with an error message
/// - Returns: The build, for `xtool_build_release`
@_cdecl("xtool_build_start")
public func startBuild(
    _ request: UnsafePointer<CChar>,
    _ context: UnsafeMutableRawPointer?,
    _ sign: @escaping @Sendable @convention(c) (
        UnsafeMutableRawPointer?, _ file: UnsafePointer<CChar>
    ) -> UnsafeMutablePointer<CChar>?,
    _ log: @escaping @Sendable @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<UInt8>, Int) -> Void,
    _ finished: @escaping @Sendable @convention(c) (
        UnsafeMutableRawPointer?, _ result: UnsafePointer<CChar>?, _ error: UnsafePointer<CChar>?
    ) -> Void
) -> UnsafeMutableRawPointer {
    let request = Data(String(cString: request).utf8)
    let context = Context(pointer: context)
    let task = Task {
        do {
            let build = try JSONDecoder().decode(DeviceBuild.self, from: request)
            let result = try await build.run(sign: { file in
                guard let message = sign(context.pointer, file) else { return }
                defer { free(message) }
                throw DeviceBuild.Failure(description: String(cString: message))
            }, log: { data in
                data.withUnsafeBytes { bytes in
                    guard let start = bytes.bindMemory(to: UInt8.self).baseAddress else { return }
                    log(context.pointer, start, bytes.count)
                }
            })
            finished(context.pointer, String(decoding: try JSONEncoder().encode(result), as: UTF8.self), nil)
        } catch is CancellationError {
            finished(context.pointer, nil, nil)
        } catch {
            finished(context.pointer, nil, String(describing: error))
        }
    }
    return Unmanaged.passRetained(RunningBuild(task: task)).toOpaque()
}

/// Stops a build. `finished` still gets called.
@_cdecl("xtool_build_cancel")
public func cancelBuild(_ build: UnsafeMutableRawPointer) {
    Unmanaged<RunningBuild>.fromOpaque(build).takeUnretainedValue().task.cancel()
}

/// Forgets a build. It has to be the last use of what `xtool_build_start` returned.
@_cdecl("xtool_build_release")
public func releaseBuild(_ build: UnsafeMutableRawPointer) {
    Unmanaged<RunningBuild>.fromOpaque(build).release()
}
