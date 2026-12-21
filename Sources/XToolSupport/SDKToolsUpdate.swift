import Foundation
import PackLib
import XUtils

extension SDKBuilder {
    /// What `installToolset` and `installMacros` put at the top of an SDK bundle.
    static let toolItems = ["toolset", "OpenAppleMacrosServer", "OpenAppleMacrosPlugins"]

    /// Replaces the linker and macros of the installed SDKs that have other versions of them
    /// than this xtool uses. Works for slim SDKs too, since Xcode isn't needed.
    static func updateTools() async throws {
        let outdated = try DarwinSDK.installed().filter { $0.hasOutdatedTools() }
        guard !outdated.isEmpty else { return }
        d.out.print("Updating the linker and macros of \(outdated.map(\.displayName).joined(separator: ", "))...")

        let staging = try TemporaryDirectory(name: "sdk-tools")
        let builder = try SDKBuilder(
            input: .app(""), // not read: no part of Xcode is installed
            output: staging.url,
            arch: ArchSelection.auto.sdkBuilderArch,
            mode: .update
        )
        try await builder.installMacros(in: staging.url)
        try await builder.installToolset(in: staging.url)
        for sdk in outdated {
            try replaceTools(of: sdk.bundle, with: staging.url)
        }
    }

    /// The version file is written last, so an interrupted update is done again.
    static func replaceTools(of bundle: URL, with staging: URL) throws {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: bundle.appending(path: toolsVersionFileName))
        for item in toolItems {
            // copy next to the old item first, so it's only missing for a moment
            let new = bundle.appending(path: ".\(item).new")
            let destination = bundle.appending(path: item)
            try? fileManager.removeItem(at: new)
            try fileManager.copyItem(at: staging.appending(path: item), to: new)
            try? fileManager.removeItem(at: destination)
            try fileManager.moveItem(at: new, to: destination)
        }
        try Data("\(currentToolsVersion)\n".utf8)
            .write(to: bundle.appending(path: toolsVersionFileName), options: .atomic)
    }
}
