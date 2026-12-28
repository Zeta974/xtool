import Foundation
import os

/// How many compilers a build runs at the same time (see Sources/XToolBuild/CompilerPool.swift).
enum CompileJobs {
    static let key = "compile.jobs"
    /// The setting's value for ``automatic``
    static let automatically = 0
    static let choices = 1...4

    static var count: Int {
        let chosen = UserDefaults.standard.integer(forKey: key)
        return choices.contains(chosen) ? chosen : automatic
    }

    /// Each needs up to about 700 MB, and the app and SwiftBuild some as well. More than four would
    /// only get the slower cores.
    private static var automatic: Int {
        let memory = os_proc_available_memory() / (800 << 20)
        return min(max(memory, 1), choices.upperBound, ProcessInfo.processInfo.activeProcessorCount)
    }
}
