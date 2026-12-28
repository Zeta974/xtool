import Foundation
import Testing
@testable import XToolBuild

@Suite struct CurrentFolderTests {
    private let folder: String

    init() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("folder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("include"), withIntermediateDirectories: true)
        try Data("/a/b.o\n/a/c.o\n".utf8).write(to: url.appendingPathComponent("whole.txt"))
        try Data("b.o\n".utf8).write(to: url.appendingPathComponent("relative.txt"))
        try Data("-I/usr/include\n'-Iinclude'\n".utf8).write(to: url.appendingPathComponent("args.resp"))
        folder = url.path
    }

    private func independent(_ arguments: [String], _ tool: String = "clang") -> [String]? {
        CurrentFolder.independent(arguments, tool: tool, folder: folder)
    }

    @Test func tellsClangTheFolder() {
        let compile = ["-x", "c", "-I/usr/include", "-c", "/a/b.c", "-o", "/a/b.o"]
        #expect(independent(compile) == compile + ["-fdebug-compilation-dir=\(folder)"])
        #expect(independent(compile + ["-ffile-compilation-dir=/x"]) == compile + ["-ffile-compilation-dir=/x"])
        #expect(independent(["/a/b.o", "-o", "/a/App"]) == ["/a/b.o", "-o", "/a/App"])
        #expect(independent(compile + ["-fprofile-instr-generate"]) == nil)
    }

    @Test(arguments: [
        ["-Iinclude"], ["-I", "include"], ["-I."], ["-fmodule-map-file=include"], ["-working-directory", "/x"],
    ])
    func seesRelativePaths(option: [String]) {
        #expect(independent(option + ["-c", "/a/b.c", "-o", "/a/b.o"]) == nil)
    }

    @Test func seesRelativeOutputsAndLists() {
        #expect(independent(["-c", "/a/b.c", "-o", "b.o"]) == nil)
        #expect(independent(["@\(folder)/args.resp", "-c", "/a/b.c", "-o", "/a/b.o"]) == nil)
        #expect(independent(["-static", "-filelist", "\(folder)/whole.txt", "-o", "/a/l.a"], "libtool") != nil)
        #expect(independent(["-static", "-filelist", "\(folder)/relative.txt", "-o", "/a/l.a"], "libtool") == nil)
    }

    @Test func swiftNeedsItsOptionForDebugInformation() {
        let compile = ["-frontend", "-c", "-primary-file", "/a/b.swift", "-o", "/a/b.o"]
        #expect(independent(compile, "swift-frontend") == compile)
        #expect(independent(compile + ["-g"], "swift-frontend") == nil)
        let named = compile + ["-g", "-file-compilation-dir", folder]
        #expect(independent(named, "swift-frontend") == named)
    }

    @Test func countsWhatCompilersDoAndWaitFor() {
        var usage = CompilerUsage()
        let start = ContinuousClock.now
        #expect(usage.description == nil)
        usage.count(running: 1, hold: nil, at: start)
        usage.count(running: 4, hold: nil, at: start + .seconds(10))
        usage.count(running: 1, hold: .folder, at: start + .seconds(20))
        usage.count(running: 0, hold: nil, at: start + .seconds(24))
        usage.count(running: 1, hold: nil, at: start + .seconds(30))
        usage.count(running: 0, hold: nil, at: start + .seconds(31))
        usage.count(running: 0, hold: nil, at: start + .seconds(60))
        #expect(usage.description == """
        Compilers: 55 s of work in 25 s, 4 at the same time at most, 2.2 on average. \
        Others had to wait 4 s for tools in another folder. In between, none ran for 6 s.
        """)
    }
}
