import Dependencies
import Foundation

/// What to build: one project, at one branch.
struct BuildRequest: Sendable, Hashable {
    var project: Project
    var configuration: Configuration = .debug
    var sdk: InstalledSDK

    enum Configuration: String, Sendable, Hashable, CaseIterable {
        case debug = "Debug"
        case release = "Release"
    }
}

/// One step of a build, as the Build tab lists them.
struct BuildStep: Sendable, Hashable, Identifiable {
    enum State: Sendable, Hashable { case running, done, failed }
    var id: String
    var title: String
    var state: State
    var detail: String?
    var time = StepTime()
}

enum BuildEvent: Sendable {
    case step(BuildStep)
    /// How far SwiftBuild is, and what it's doing
    case progress(BuildProgress)
    /// Text for the log: whole lines
    case log(String)
    /// The repo has several projects, so the person has to pick one.
    case choices([String])
    /// The project has several apps, so the person has to pick one.
    case targets([AppTarget.Summary])
    /// The app, not signed yet
    case built(URL)
}

/// An app that was built here, not signed yet
struct BuiltApp: Hashable, Sendable {
    var url: URL
    /// The commit of the code that's here now
    var commit: String?
}

/// Builds apps on this iPhone.
///
/// The engine runs in-process: SwiftBuild plans the build like Xcode, and its tools (swiftc,
/// clang, ld, actool, …) run as in-process emulated tools, since iOS can't start processes.
struct BuildEngine: Sendable {
    var isAvailable: @Sendable () -> Bool
    /// What can be built in a repo, once its code is on this iPhone. Empty before the first build.
    var projectFiles: @Sendable (Project) async -> [String]
    /// The apps in the project that was picked
    var targets: @Sendable (Project) async -> [AppTarget.Summary]
    /// The newest app that was built from a project here
    var builtApp: @Sendable (Project) async -> BuiltApp?
    /// The commit of a project's code that's here
    var commit: @Sendable (Project) -> String?
    /// Whether a build of the project can use what the last one left
    var canContinue: @Sendable (Project) async -> Bool
    var build: @Sendable (BuildRequest) -> AsyncThrowingStream<BuildEvent, any Error>
}

extension BuildEngine {
    /// The newest Xcode whose SDK the app's own compiler can read. Newer ones need `DownloadedCompiler`.
    private static let newestXcode = "26.3"

    static func needsOtherCompiler(_ sdk: InstalledSDK) -> Bool { needsOtherCompiler(xcode: sdk.xcodeVersion) }

    static func needsOtherCompiler(xcode version: String?) -> Bool {
        version?.compare(newestXcode, options: .numeric) == .orderedDescending
    }
}

extension BuildEngine: DependencyKey {
    static let liveValue: BuildEngine = {
        #if canImport(XKit)
        .swiftBuild
        #else
        BuildEngine(
            isAvailable: { false },
            projectFiles: { _ in [] },
            targets: { _ in [] },
            builtApp: { _ in nil },
            commit: { _ in nil },
            canContinue: { _ in false },
            build: { _ in AsyncThrowingStream { $0.finish(throwing: SigningUnavailable()) } }
        )
        #endif
    }()
}

extension DependencyValues {
    var buildEngine: BuildEngine {
        get { self[BuildEngine.self] }
        set { self[BuildEngine.self] = newValue }
    }
}
