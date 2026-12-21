import XCLIUtils
import PackLib
import Foundation
import XPIF

struct BuildDescription {
    var directory: URL
    var pif: XPIF.Container
    var configuration: BuildConfiguration
    var triple: String
    var hotReloadable = false

    struct TargetSelection {
        var application: XPIF.GUID
        var buildTargets: [XPIF.GUID]
        var buildImplicitDependencies: Bool
    }

    var targetSelection: TargetSelection?
}

/// The project the SwiftBuild path builds (xtool 2.0's `XToolProject`).
enum XToolProject {
    struct Base {
        let rootDirectory: URL
    }

    struct SwiftPM {
        let base: Base
        let schema: PackSchema
        let manifest: URL
    }

    struct Xcode {
        let base: Base
        /// The `.xcworkspace` or `.xcodeproj` to build.
        let container: URL
    }
}
