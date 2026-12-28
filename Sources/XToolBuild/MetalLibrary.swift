#if canImport(Android)
import Android
#endif
import Foundation

/// Runs Apple's Metal compiler, which isn't part of the app: see iOS/MetalEngine.
struct MetalLibrary: Sendable {
    typealias Run = @convention(c) @Sendable (
        _ program: UnsafePointer<CChar>, _ argc: Int32, _ argv: UnsafePointer<UnsafePointer<CChar>?>?,
        _ directory: UnsafePointer<CChar>?, _ output: Int32
    ) -> Int32

    /// The path of `metal`, converted and signed. The linker is next to it.
    let program: String
    let run: Run

    /// - Parameter library: The file of XMetal
    init(library: String, program: String) throws {
        self.program = program
        guard let run = dlsym(try CompilerLibrary.open(library), "xtool_metal_run") else {
            throw CompilerLibrary.LoadError(description: "\(library) can't run Metal's compiler")
        }
        self.run = unsafeBitCast(run, to: Run.self)
    }
}
