import Foundation
import Testing
@testable import PackLib

private func code(_ words: [UInt32]) -> Data {
    var data = Data()
    for word in words {
        withUnsafeBytes(of: word.littleEndian) { data.append(contentsOf: $0) }
    }
    return data
}

private func words(_ data: Data) -> [UInt32] {
    stride(from: 0, to: data.count, by: 4).map { offset in
        data[offset..<offset + 4].enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * $1.offset) }
    }
}

@Test func patchesAndroidSpareBitsMask() {
    let nop: UInt32 = 0xD503_201F
    var data = code([
        0xD280_00E2, // mov x2, #7
        nop,
        0xF2E0_1E02, // movk x2, #0xf0, lsl #48
        0xB240_0BE8, // orr x8, xzr, #7
        0xF2E0_1E08, // movk x8, #0xf0, lsl #48
    ])
    #expect(DarwinFrontend.patchSpareBitsMask(in: &data) == 2)
    #expect(words(data) == [
        0xD280_00E2,
        nop,
        0xF2FE_0002, // movk x2, #0xf000, lsl #48
        0xB240_0BE8,
        0xF2FE_0008, // movk x8, #0xf000, lsl #48
    ])
}

@Test func leavesUnrelatedMovkAlone() {
    var data = code([
        0xD280_00E3, // mov x3, #7
        0xF2E0_1E02, // movk x2, #0xf0, lsl #48 (different register)
        0xF2E0_1E04, // movk x4, #0xf0, lsl #48 (no mov #7 before it)
    ])
    let original = data
    #expect(DarwinFrontend.patchSpareBitsMask(in: &data) == 0)
    #expect(data == original)
}

@Test func readsProbeSizeFromIR() {
    let ir = """
    define swiftcc i64 @"$s5probe0A4SizeBwyF"() #0 {
    entry:
      ret i64 9
    }
    """
    #expect(DarwinFrontend.probeSize(fromIR: ir) == 9)
}
