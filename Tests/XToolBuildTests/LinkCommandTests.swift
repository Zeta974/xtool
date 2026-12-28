import Testing
@testable import XToolBuild

@Suite struct LinkCommandTests {
    @Test func onlyLinkingNamesALinker() throws {
        #expect(LinkCommand(["-c", "main.c", "-o", "main.o"]) == nil)
        let link = try #require(LinkCommand(["-fuse-ld=lld", "--ld-path=/sdk/ld64.lld", "main.o", "-o", "App"]))
        #expect(link.linker == "/sdk/ld64.lld")
        #expect(link.query == ["-###", "main.o", "-o", "App"])
    }

    @Test func readsTheCommandThatClangPrints() {
        let output = #"""
        clang version 19.1.5
        InstalledDir: /usr/bin
         "/usr/bin/ld" "-o" "/tmp/My \"App\"/\$A\\b" "" "-lobjc"
        """#
        #expect(LinkCommand.linkerArguments(in: output) == ["-o", #"/tmp/My "App"/$A\b"#, "", "-lobjc"])
        #expect(LinkCommand.linkerArguments(in: "clang: error: no input files") == nil)
    }
}
