import Foundation
import PackLib
import XCLIUtils
import XUtils

extension PackOperation {
    /// Builds an Xcode project with SwiftBuild, like Xcode does (xtool 2.0's path), instead of
    /// converting it into a Swift package.
    func runXcodeProjectWithSwiftBuild(_ url: URL) async throws -> Output {
        var url = url
        if ["yml", "yaml"].contains(url.pathExtension) {
            url = try XcodeGenProject.generate(spec: url)
        }
        guard ["xcodeproj", "xcworkspace"].contains(url.pathExtension) else {
            throw Console.Error("""
            --swiftbuild builds .xcodeproj, .xcworkspace and XcodeGen project.yml projects, \
            not \(url.lastPathComponent).
            """)
        }
        if buildOptions.target != nil {
            throw Console.Error("--swiftbuild selects the app with --scheme; --target isn't supported yet.")
        }
        try await EnsureSDKOperation(quiet: true).run()

        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let xtoolDir = root.appendingPathComponent("xtool", isDirectory: true)
        try FileManager.default.createDirectory(at: xtoolDir, withIntermediateDirectories: true)
        let gitignore = xtoolDir.appendingPathComponent(".gitignore")
        if !FileManager.default.fileExists(atPath: gitignore.path) {
            try? Data("*\n".utf8).write(to: gitignore)
        }

        d.out.print("Reading \(url.lastPathComponent) for SwiftBuild...")
        let project = XToolProject.Xcode(base: .init(rootDirectory: root), container: url.absoluteURL)
        let (pif, targetSelection) = try await XcodeBuildDescriber(
            project: project,
            scheme: buildOptions.scheme
        ).describe()
        let description = BuildDescription(
            directory: root,
            pif: pif,
            configuration: buildOptions.configuration,
            triple: triple ?? Self.defaultTriple,
            targetSelection: targetSelection
        )

        let coordinator = try await BuildCoordinator(description: description)
        let result: ProjectBuildResult
        do {
            result = try await ProjectBuildOperation(
                buildCoordinator: coordinator,
                verbose: ProcessInfo.processInfo.environment["XTL_VERBOSE"] == "1",
                outputDirectory: xtoolDir
            ).run()
        } catch {
            await coordinator.close()
            throw error
        }
        let teamID = try? await coordinator.mainProductSetting("DEVELOPMENT_TEAM")
        await coordinator.close()
        return Output(url: result.url, teamID: teamID.flatMap { $0.isEmpty ? nil : $0 })
    }
}
