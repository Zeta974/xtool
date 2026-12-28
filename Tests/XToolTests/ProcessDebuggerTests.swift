import Foundation
import Testing
@testable import XKit

@Suite struct ProcessDebuggerTests {
    @Test func readsPackets() {
        var reader = DebugPacketReader()
        #expect(reader.append(Array("+$OK#9".utf8)).isEmpty)
        #expect(reader.append(Array("a$a}]b0* #00".utf8)) == [Array("OK".utf8), Array("a}b0000".utf8)])
        #expect(DebugPacketReader.encode("c") == Data("$c#63".utf8))
        #expect(DebugPacketReader.encode("{}") == Data("${}]#55".utf8))
    }

    @Test func saysWhyAProcessStopped() throws {
        let trap = try #require(DebugStop(packet: "T05thread:1f03;metype:6;mecount:2;medata:1;medata:1a2b;reason:exception;"))
        #expect(trap.title == "EXC_BREAKPOINT (code=1, subcode=0x1a2b)")
        #expect(trap.isCrash)
        #expect(trap.thread == 0x1f03)
        let access = try #require(DebugStop(packet: "T0bthread:1;metype:1;mecount:2;medata:1;medata:10;"))
        #expect(access.title == "EXC_BAD_ACCESS (code=1, address=0x10)")
        let pause = try #require(DebugStop(packet: "T11thread:1;reason:signal;"))
        #expect(!pause.isCrash)
        #expect(DebugStop(packet: "OK") == nil)
    }

    /// two.c, built with `clang -target arm64-apple-ios17 -O0 -gline-tables-only -gdwarf-4` and `-gdwarf-5`.
    @Test(arguments: ["dwarf4.o", "dwarf5.o"]) func findsLines(file: String) throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/LineTable/\(file)")
        let object = try #require(MachOFile(contentsOf: url))
        let start = try #require(object.symbols.first { $0.name == "_g" && $0.isDefined }).value
        let table = LineTable(object)
        let call = try #require(table.addresses(ofLine: 5, in: "two.c").first)
        #expect(call > start)
        let row = try #require(table.row(at: call + 4))
        #expect(row.line == 5)
        #expect(row.file.hasSuffix("two.c"))
        #expect(table.row(at: 0)?.line == 1)
        #expect(table.row(at: 0x10000) == nil)
    }
}
