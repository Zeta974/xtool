import Foundation

public enum BuildConfiguration: String, CaseIterable, Sendable {
    case debug
    case release

    var swiftBuildValue: String {
        switch self {
        case .debug: "Debug"
        case .release: "Release"
        }
    }
}

public enum BuildSystem: Sendable {
    case swiftPM
    case swiftBuild

    public static func `default`() async throws -> Self {
        // Escape hatch for hosts where one build system misbehaves (e.g. Android/Termux).
        switch ProcessInfo.processInfo.environment["XTL_BUILD_SYSTEM"] {
        case "native": return .swiftPM
        case "swiftbuild": return .swiftBuild
        default: break
        }
        #if os(Android) || !canImport(Subprocess)
        // Termux's SwiftPM has no swiftbuild support ("Unable to determine host platform").
        // Without processes (iOS) there is no SwiftPM to ask; the in-process build uses SwiftBuild.
        return .swiftPM
        #else
        if try await SwiftVersion.current.supportsSwiftBuild {
            return .swiftBuild
        } else {
            return .swiftPM
        }
        #endif
    }

    var pmName: String {
        switch self {
        case .swiftPM: "native"
        case .swiftBuild: "swiftbuild"
        }
    }
}
