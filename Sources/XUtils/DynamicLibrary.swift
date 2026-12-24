#if canImport(Darwin)
import Darwin
#elseif canImport(Android)
import Android
#elseif canImport(Glibc)
import Glibc
#endif
import Foundation

/// A library that's loaded with `dlopen` rather than linked, so xtool builds and runs without
/// it: only some features need it. It stays loaded.
///
/// Search order: the path in `environmentKey`, `<exe>/../lib`, `$PREFIX/lib` (Termux), then the
/// dynamic linker's default search path.
package struct DynamicLibrary: @unchecked Sendable {
    package struct NotFound: Swift.Error {
        package var tried: [String]
        package var lastError: String?
    }

    private let handle: UnsafeMutableRawPointer

    /// - Parameter name: The library's name, without `lib` and the extension.
    package init(_ name: String, environmentKey: String) throws(NotFound) {
        #if canImport(Darwin)
        let fileName = "lib\(name).dylib"
        #else
        let fileName = "lib\(name).so"
        #endif
        let env = ProcessInfo.processInfo.environment
        let exe = URL(fileURLWithPath: CommandLine.arguments.first ?? "").resolvingSymlinksInPath()
        var candidates = [
            exe.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lib/\(fileName)").path,
        ]
        if let path = env[environmentKey], !path.isEmpty { candidates.insert(path, at: 0) }
        if let prefix = env["PREFIX"], !prefix.isEmpty { candidates.append("\(prefix)/lib/\(fileName)") }
        candidates.append(fileName)

        var lastError: String?
        for candidate in candidates {
            if candidate.contains("/"), !FileManager.default.fileExists(atPath: candidate) { continue }
            if let handle = dlopen(candidate, RTLD_NOW | RTLD_LOCAL) {
                self.handle = handle
                return
            }
            lastError = dlerror().map { String(cString: $0) }
        }
        throw NotFound(tried: candidates, lastError: lastError)
    }

    /// The function called `name`, as a `T`, which must be a matching `@convention(c)` type.
    package func symbol<T>(_ name: String, as type: T.Type = T.self) -> T? {
        dlsym(handle, name).map { unsafeBitCast($0, to: T.self) }
    }
}
