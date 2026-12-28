#if XTL_SWIFT_PACKAGES
import Testing
@testable import XToolBuild

@Suite struct ManifestToolsTests {
    @Test func compilesTheManifestItself() {
        #expect(ManifestTools.compilerArguments(["-swift-version", "6", "/p/Package.swift"]) == [
            "-frontend", "-c", "-module-name", "main", "-swift-version", "6", "-primary-file", "/p/Package.swift",
        ])
    }
}
#endif
