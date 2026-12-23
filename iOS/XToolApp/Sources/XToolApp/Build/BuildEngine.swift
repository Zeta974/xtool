import Dependencies
import Foundation

/// What to build: one project, at one branch.
struct BuildRequest: Sendable, Hashable {
    var project: Project
    var configuration: Configuration = .debug

    enum Configuration: String, Sendable, Hashable, CaseIterable {
        case debug = "Debug"
        case release = "Release"
    }
}

/// One step of a build, as the Build tab lists them (like Xcode's build log sections).
struct BuildStep: Sendable, Hashable, Identifiable {
    enum State: Sendable, Hashable { case waiting, running, done, failed }
    var id: String
    var title: String
    var state: State
    var detail: String?
}

enum BuildEvent: Sendable {
    case step(BuildStep)
    case log(String)
    case finished(succeeded: Bool)
}

struct BuildEngineUnavailable: LocalizedError {
    var errorDescription: String? {
        """
        This version of the app can't compile yet. Building on the iPhone needs SwiftBuild and \
        the Swift/Clang compiler engine inside the app, which are being added.
        """
    }
}

/// Builds apps on this iPhone.
///
/// The engine runs in-process: SwiftBuild plans the build like Xcode, and its tools (swiftc,
/// clang, ld, actool, …) run as in-process emulated tools, since iOS can't start processes.
struct BuildEngine: Sendable {
    var isAvailable: @Sendable () -> Bool
    var build: @Sendable (BuildRequest) -> AsyncThrowingStream<BuildEvent, any Error>
}

extension BuildEngine: DependencyKey {
    /// No engine is linked yet: the Build tab says so instead of building.
    static let liveValue = BuildEngine(
        isAvailable: { false },
        build: { _ in AsyncThrowingStream { $0.finish(throwing: BuildEngineUnavailable()) } }
    )
}

extension DependencyValues {
    var buildEngine: BuildEngine {
        get { self[BuildEngine.self] }
        set { self[BuildEngine.self] = newValue }
    }
}
