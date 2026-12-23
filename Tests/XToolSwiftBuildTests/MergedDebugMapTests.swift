#if !os(macOS)
import Foundation
import Testing
@testable import XToolSwiftBuild

/// The fixture is main.c linked with Merged.o, which `ld64.lld -r` made from first.c and
/// second.c (darwin-tools 1.4.0, `clang -g`, `-map app.map`).
struct MergedDebugMapTests {
    private let fixture = URL(filePath: #filePath)
        .deletingLastPathComponent().appending(path: "Fixtures/MergedDebugMap")

    private func load(_ name: String) throws -> Data {
        try Data(contentsOf: fixture.appending(path: name))
    }

    private func restored() throws -> Data {
        let merged = try #require(MergedDebugMap(object: load("Merged.o")))
        let map = LinkMap(try load("app.map"), wanted: ["Merged.o"])
        return try #require(MergedDebugMap.restore(
            in: load("app.dylib"), linkMap: map, objects: ["Merged.o": merged]
        ))
    }

    @Test func mergedCodeKeepsItsDebugMap() throws {
        let symbols = try #require(MachOSymbols(restored())).symbols()
        var functions: [String: [String: UInt64]] = [:]
        var object = ""
        for symbol in symbols {
            if symbol.type == StabType.object {
                object = URL(filePath: symbol.name).lastPathComponent
                functions[object] = [:]
            } else if symbol.type == StabType.function, !symbol.name.isEmpty {
                functions[object]?[symbol.name] = symbol.value
            }
        }
        // both files have a `helper`; `shared` is weak and comes from main.o
        #expect(functions == [
            "main.o": ["_main": 0x4008, "_shared": 0x4000],
            "first.o": ["_first": 0x4054, "_helper": 0x40b4],
            "second.o": ["_second": 0x40cc, "_helper": 0x40f0],
        ])
        #expect(symbols.contains { $0.type == StabType.staticSymbol && $0.name == "_counter" && $0.value == 0xc000 })
    }

    @Test func otherSymbolsStayAsTheyWere() throws {
        let before = try #require(MachOSymbols(load("app.dylib"))).symbols()
        let after = try #require(MachOSymbols(restored())).symbols()
        func plain(_ symbols: [MergedDebugMap.Stab]) -> [String] {
            symbols.filter { $0.type & StabType.mask == 0 }.map { "\($0.name) \($0.type) \($0.section) \($0.value)" }
        }
        #expect(plain(before) == plain(after))
        // adding them again keeps the ones that are there
        #expect(after.count > before.count)
    }

    @Test func onlyMergedObjectsHaveADebugMap() throws {
        #expect(try MergedDebugMap(object: load("app.dylib")) == nil)
        #expect(MergedDebugMap(object: Data("not an object".utf8)) == nil)
        let path = fixture.appending(path: "Merged.o").path
        #expect(LinkerTool.mergedObjects(in: ["-o", "app", path], workingDirectory: nil).keys.sorted() == [path])
        #expect(LinkerTool.mergedObjects(in: ["Merged.o"], workingDirectory: fixture.path).count == 1)
        #expect(LinkerTool.mergedObjects(in: ["-r", "-o", "all.o", path], workingDirectory: nil).isEmpty)
    }
}
#endif
