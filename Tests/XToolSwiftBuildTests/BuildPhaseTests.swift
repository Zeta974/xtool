import Testing
@testable import XToolSwiftBuild

@Suite struct BuildPhaseTests {
    @Test func findsThePhaseOfATask() {
        #expect(BuildPhase(rule: "SwiftDriver Compilation App normal arm64") == .compile)
        #expect(BuildPhase(rule: "CompileC /tmp/a.o /tmp/a.c") == .compile)
        #expect(BuildPhase(rule: "CompileAssetCatalogVariant thinned /tmp") == .resources)
        #expect(BuildPhase(rule: "Ld /tmp/App normal") == .link)
        #expect(BuildPhase(rule: "MkDir /tmp") == nil)
    }

    @Test func phasesLastUntilTheirLastTaskEnds() {
        var tracker = BuildPhaseTracker()
        #expect(tracker.start(1, rule: "CompileC a")?.1 == .started)
        #expect(tracker.start(2, rule: "CompileC b") == nil)
        #expect(tracker.start(3, rule: "Ld App")?.0 == .link)
        #expect(tracker.finish(1, hasFailed: true) == nil)
        #expect(tracker.finish(2, hasFailed: false)?.1 == .failed)
        #expect(tracker.finish(3, hasFailed: false)?.1 == .finished)
        #expect(tracker.finish(3, hasFailed: false) == nil)
    }
}
