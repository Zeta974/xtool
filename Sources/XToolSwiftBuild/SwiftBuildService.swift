import Dependencies
import SwiftBuild
// we don't want to import SWB* in other places
private import SWBBuildService

extension SWBBuildServiceConnectionMode {
    static var xtool: Self {
        .inProcessStatic(swiftbuildServiceEntryPoint)
    }
}

private enum SwiftBuildResourcesKey: DependencyKey {
    static let liveValue: [String] = []
    static let testValue: [String] = []
}

extension DependencyValues {
    /// Folders with SwiftBuild's resource bundles (`SwiftBuild_SWBCore.bundle`, ...). SwiftPM's code
    /// for them only looks next to the executable, or where they were built.
    public var swiftBuildResources: [String] {
        get { self[SwiftBuildResourcesKey.self] }
        set { self[SwiftBuildResourcesKey.self] = newValue }
    }
}
