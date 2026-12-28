import Dependencies
import Foundation
import Testing
@testable import XToolSwiftBuild

@Suite struct MetalLibraryToolTests {
    @Test func linkingNamesTheSDK() {
        let link = ["-o", "default.metallib", "Shaders.air"]
        #expect(MetalLibraryTool.arguments(link, sdk: "/SDK") == link + ["-isysroot", "/SDK"])
        #expect(MetalLibraryTool.arguments(link + ["-isysroot", "/Other"], sdk: "/SDK") == link + ["-isysroot", "/Other"])
        #expect(MetalLibraryTool.arguments(link, sdk: "iphoneos") == link)
        #expect(MetalLibraryTool.arguments(link, sdk: nil) == link)
    }

    @Test func devicesWithoutProgramsUseTheRunner() async throws {
        let result = try await withDependencies {
            $0.toolRunner = ToolRunner { command in
                #expect(command.name == "metal")
                #expect(command.arguments == ["-c", "Shaders.metal", "-isysroot", "/SDK"])
                return .result(status: .exit(3), stdout: Data(), stderr: Data())
            }
        } operation: {
            @Dependency(\.emulatedTools) var tools
            return try await tools.execute(
                commandLine: ["/toolchain/usr/bin/metal", "-c", "Shaders.metal"],
                workingDirectory: nil, environment: ["SDKROOT": "/SDK"]
            )
        }
        guard case .result(.exit(3), _, _) = result else { return #expect(Bool(false), "\(result)") }
    }
}
