import Foundation
import Testing
@testable import AssetKit

@Suite("NameIdentifiers")
struct NameIdentifiersTests {
    @Test("Names get the numbers Xcode 26.6 gives them")
    func xcodeNumbers() {
        #expect(NameIdentifiers.assign(to: ["AppIcon"]) == ["AppIcon": 6849])
        #expect(NameIdentifiers.assign(to: ["Flat"]) == ["Flat": 20465])
        #expect(NameIdentifiers.assign(to: ["Asset38", "Asset12"]) == ["Asset38": 55880, "Asset12": 24320])
    }

    @Test("A name whose number is taken gets another one, like in Xcode")
    func collision() {
        #expect(NameIdentifiers.assign(to: ["x6", "vx"]) == ["vx": 13936, "x6": 28111])
    }

    @Test("BITMAPKEYS lists the numbers in Xcode's order")
    func bitmapKeysOrder() {
        // From SymbolProbe, in the order of its renditions.
        #expect(BitmapKeys.order(of: [25212, 18043, 8703, 688, 53508, 53228]) == [53508, 53228, 8703, 25212, 688, 18043])
    }
}
