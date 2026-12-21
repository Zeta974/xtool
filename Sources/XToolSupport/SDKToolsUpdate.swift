import Foundation
import PackLib
import XUtils

extension SDKBuilder {
    /// What `installToolset` and `installMacros` put at the top of an SDK bundle.
    static let toolItems = ["toolset", "OpenAppleMacrosServer", "OpenAppleMacrosPlugins"]

    /// Replaces the linker and macros of every installed SDK that differs from what this xtool
    /// builds only in those. Works for slim SDKs too, since Xcode isn't needed.
    static func updateTools() async throws {
        let outdated = try DarwinSDK.installed().filter { $0.hasOutdatedToolsOnly() }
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
        for item in toolItems {
            // copy next to the old item first, so it's only missing for a moment
            let new = bundle.appending(path: ".\(item).new")
            let destination = bundle.appending(path: item)
            try? fileManager.removeItem(at: new)
            try fileManager.copyItem(at: staging.appending(path: item), to: new)
            try? fileManager.removeItem(at: destination)
            try fileManager.moveItem(at: new, to: destination)
        }
        try Data("\(currentSDKVersion)\n".utf8)
            .write(to: bundle.appending(path: "darwin-sdk-version.txt"), options: .atomic)
    }
}
