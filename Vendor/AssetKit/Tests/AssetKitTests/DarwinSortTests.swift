import Testing
@testable import AssetKit

@Suite("DarwinSort")
struct DarwinSortTests {
    @Test("Equal elements: the first and last trade places, as in Xcode's palettes")
    func allEqual() {
        #expect(DarwinSort.sorted(Array(0..<20)) { _ in 0 } == [19] + Array(1..<19) + [0])
        #expect(DarwinSort.sorted(Array(0..<6)) { _ in 0 } == Array(0..<6))
    }

    @Test("Orders the 100 colors of a palette like Xcode 26.6")
    func palette() {
        // The hash of each color, by color value, then where Xcode puts the colors.
        let hashes = [
            34, 43, 92, 101, 96, 9, 39, 241, 18, 148, 83, 249, 219, 228, 116, 78, 42, 96, 56, 248, 40, 196,
            218, 207, 158, 43, 42, 191, 89, 88, 37, 201, 68, 237, 228, 106, 231, 224, 85, 116, 92, 35, 167,
            24, 95, 35, 179, 86, 209, 115, 107, 248, 31, 67, 186, 61, 26, 116, 82, 105, 184, 195, 210, 4,
            97, 179, 187, 114, 159, 72, 141, 129, 68, 122, 248, 107, 41, 42, 123, 194, 45, 98, 71, 171, 12,
            124, 65, 80, 67, 51, 153, 55, 54, 216, 61, 153, 222, 117, 121, 132,
        ]
        let xcode = [
            63, 5, 84, 8, 43, 56, 52, 0, 41, 45, 30, 6, 20, 76, 77, 26, 16, 25, 1, 80, 89, 92, 91, 18, 55,
            94, 86, 53, 88, 32, 72, 82, 69, 15, 87, 58, 10, 38, 47, 29, 28, 2, 40, 44, 17, 4, 64, 81, 3, 59,
            35, 75, 50, 67, 49, 39, 57, 14, 97, 98, 73, 78, 85, 71, 99, 70, 9, 90, 95, 24, 68, 42, 83, 46,
            65, 60, 54, 66, 27, 79, 61, 21, 31, 23, 48, 62, 93, 22, 12, 96, 37, 34, 13, 36, 33, 7, 74, 19,
            51, 11,
        ]
        #expect(DarwinSort.sorted(Array(hashes.indices)) { hashes[$0] } == xcode)
    }
}
