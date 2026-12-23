import Dependencies
import SwiftBuild

/// The kinds of work in a build that take time. Several can go on at once.
public enum BuildPhase: String, Sendable, CaseIterable {
    case scripts, compile, resources, link, sign

    public enum State: String, Sendable { case started, finished, failed }

    /// - Parameter rule: What SwiftBuild calls the task, e.g. "Ld /path/to/MyApp normal"
    init?(rule: String) {
        switch rule.prefix(while: { $0 != " " }) {
        case "PhaseScriptExecution", "RuleScriptExecution":
            self = .scripts
        case "Ld", "Libtool", "CreateUniversalBinary", "MetalLink", "GenerateDSYMFile", "Strip":
            self = .link
        case "CodeSign", "ProcessProductPackaging", "ProcessProductPackagingDER":
            self = .sign
        case "CompileAssetCatalog", "CompileAssetCatalogVariant", "GenerateAssetSymbols", "LinkAssetCatalog",
             "CompileStoryboard", "LinkStoryboards", "CompileXIB", "CompileXCStrings", "CopyStringsFile",
             "CopyPlistFile", "CopyPNGFile", "DataModelCompile", "DataModelCodegen", "MappingModelCompile",
             "IntentDefinitionCompile", "IntentDefinitionCodegen", "ProcessInfoPlistFile", "CpResource",
             "ExtractAppIntentsMetadata", "AppIntentsSSUTraining":
            self = .resources
        case let name where name.hasPrefix("Swift") || name.hasPrefix("Compile") || name == "ScanDependencies"
            || name == "PrecompileModule" || name.hasPrefix("ProcessPCH"):
            self = .compile
        default:
            return nil
        }
    }
}

public typealias BuildPhaseHandler = @Sendable (BuildPhase, BuildPhase.State) -> Void

private enum BuildPhaseKey: DependencyKey {
    static let liveValue: BuildPhaseHandler = { _, _ in }
    static let testValue: BuildPhaseHandler = { _, _ in }
}

extension DependencyValues {
    /// Hears when a build's phases start and stop. A phase can start again.
    public var buildPhaseHandler: BuildPhaseHandler {
        get { self[BuildPhaseKey.self] }
        set { self[BuildPhaseKey.self] = newValue }
    }
}

/// Tells when the first task of a phase starts, and when the last one that's running ends.
struct BuildPhaseTracker {
    private var tasks: [Int: BuildPhase] = [:]
    private var running: [BuildPhase: Int] = [:]
    private var failed: Set<BuildPhase> = []

    mutating func handle(_ event: SwiftBuildMessage) -> (BuildPhase, BuildPhase.State)? {
        switch event {
        case .taskStarted(let info): start(info.taskID, rule: info.ruleInfo)
        case .taskComplete(let info): finish(info.taskID, hasFailed: info.result == .failed)
        default: nil
        }
    }

    mutating func start(_ task: Int, rule: String) -> (BuildPhase, BuildPhase.State)? {
        guard let phase = BuildPhase(rule: rule) else { return nil }
        tasks[task] = phase
        running[phase, default: 0] += 1
        return running[phase] == 1 ? (phase, .started) : nil
    }

    mutating func finish(_ task: Int, hasFailed: Bool) -> (BuildPhase, BuildPhase.State)? {
        guard let phase = tasks.removeValue(forKey: task) else { return nil }
        if hasFailed { failed.insert(phase) }
        running[phase, default: 1] -= 1
        return running[phase] == 0 ? (phase, failed.contains(phase) ? .failed : .finished) : nil
    }
}
