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

@Test func findsAndroidSpareBitsMaskSites() {
    let nop: UInt32 = 0xD503_201F
    let data = code([
        0xD280_00E2, // mov x2, #7
        nop,
        0xF2E0_1E02, // movk x2, #0xf0, lsl #48
        0xB240_0BE8, // orr x8, xzr, #7
        0xF2E0_1E08, // movk x8, #0xf0, lsl #48
    ])
    #expect(DarwinFrontend.spareBitsMaskSites(in: data) == [8, 16])
    #expect(words(DarwinFrontend.correctedWord(at: 8, in: data)) == [0xF2FE_0002]) // movk x2, #0xf000, lsl #48
    #expect(words(DarwinFrontend.correctedWord(at: 16, in: data)) == [0xF2FE_0008])
}

@Test func ignoresUnrelatedMovk() {
    let data = code([
        0xD280_00E3, // mov x3, #7
        0xF2E0_1E02, // movk x2, #0xf0, lsl #48 (different register)
        0xF2E0_1E04, // movk x4, #0xf0, lsl #48 (no mov #7 before it)
    ])
    #expect(DarwinFrontend.spareBitsMaskSites(in: data).isEmpty)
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

@Test func findsMinimalSubset() async throws {
    let all = Array(0..<322)
    var calls = 0
    let found = try await DarwinFrontend.minimalSubset(of: all) { subset in
        calls += 1
        return subset.contains(17) && subset.contains(200) && subset.contains(201)
    }
    #expect(found.map(Set.init) == [17, 200, 201])
    #expect(calls < 120)
}

@Test func minimalSubsetIsNilWhenNothingPasses() async throws {
    let found = try await DarwinFrontend.minimalSubset(of: [1, 2, 3]) { _ in false }
    #expect(found == nil)
}

@Test func toolsetUsesTheSDKsCXXHeaders() throws {
    let data = try DarwinFrontend.toolsetContents(binDirectory: URL(fileURLWithPath: "/usr/libexec/x/bin"))
    let toolset = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(toolset["schemaVersion"] as? String == "1.0")
    #expect(toolset["rootPath"] as? String == "/usr/libexec/x/bin")
    let cxx = try #require(toolset["cxxCompiler"] as? [String: [String]])
    #expect(cxx["extraCLIOptions"] == ["-nostdinc++", "-iwithsysroot/usr/include/c++/v1"])
}
