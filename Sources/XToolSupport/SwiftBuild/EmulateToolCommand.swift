import ArgumentParser
import Foundation
import XEmulatedTools

/// Build tools that the `xtool-swb` SwiftBuild helper runs through xtool, because they need
/// parts of xtool that the helper doesn't link (codesign uses XKit's signer).
/// The helper emulates every other tool itself (see `XToolSwiftBuild`).
struct EmulateToolCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "_emulate",
        abstract: "Emulate a build tool",
        shouldDisplay: false,
    )

    static let tools = EmulatedTools([
        CodesignTool(),
    ])

    @Argument(help: "The name of the tool to emulate")
    var toolName: String

    @Argument(
        parsing: .captureForPassthrough,
        help: "The arguments to pass to the emulated tool",
    )
    var arguments: [String] = []

    func run() async throws {
        try await Self.tools.runAsCommand(toolName: toolName, arguments: arguments)
    }
}
