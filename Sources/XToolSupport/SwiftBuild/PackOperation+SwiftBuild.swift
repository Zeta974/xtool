import Foundation
import Subprocess
import PackLib
import XCLIUtils
import XUtils
import XcodeGenerator

extension PackOperation {
    /// Builds an Xcode project with SwiftBuild, like Xcode does (xtool 2.0's path), instead of
    /// converting it into a Swift package. Also builds a package's app, given its Package.swift.
    func runWithSwiftBuild(_ url: URL) async throws -> Output {
        var url = url
        if ["yml", "yaml"].contains(url.pathExtension) {
            url = try XcodeGenProject.generate(spec: url)
        }
        guard ["xcodeproj", "xcworkspace"].contains(url.pathExtension) || url.lastPathComponent == "Package.swift" else {
            throw Console.Error("""
            --swiftbuild builds .xcodeproj, .xcworkspace, XcodeGen project.yml and Package.swift \
            projects, not \(url.lastPathComponent).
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
        // SwiftBuild runs in the xtool-swb helper (see XToolSwiftBuild/SwiftBuildHelper.swift).
        let helper = try Self.swiftBuildHelper()
        let resultFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("xtool-swb-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: resultFile) }
        var arguments = [
            "build",
            "--project", url.absoluteURL.path,
            "--root", root.path,
            "--configuration", buildOptions.configuration.rawValue,
            "--triple", triple ?? Self.defaultTriple,
            "--output", xtoolDir.path,
            "--result", resultFile.path,
        ]
        if let scheme = buildOptions.scheme {
            arguments += ["--scheme", scheme]
        }
        var environment: [Environment.Key: String?] = [:]
        // xtool-swb runs `xtool _emulate codesign` for signing (see EmulateToolCommand).
        if let xtool = Self.xtoolExecutable() {
            environment["XTL_XTOOL_PATH"] = xtool.path
        }
        _ = try await StepTimer.measure("Build with SwiftBuild") {
            try await Subprocess.run(
                .path(FilePath(helper.path)),
                arguments: Arguments(arguments),
                environment: .inherit.updating(environment),
                input: .currentStandardInput,
                output: .currentStandardOutput,
                error: .currentStandardError,
            ).checkSuccess()
        }
        let result = try JSONDecoder().decode(
            SwiftBuildResult.self,
            from: Data(contentsOf: resultFile)
        )
        return Output(url: URL(fileURLWithPath: result.app), teamID: result.teamID)
    }

    /// `xtool-swb`, installed next to xtool. `XTL_SWB_PATH` overrides it.
    static func swiftBuildHelper() throws -> URL {
        if let path = ProcessInfo.processInfo.environment["XTL_SWB_PATH"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        if let xtool = xtoolExecutable() {
            let helper = xtool.resolvingSymlinksInPath()
                .deletingLastPathComponent()
                .appendingPathComponent("xtool-swb")
            if FileManager.default.isExecutableFile(atPath: helper.path) {
                return helper
            }
        }
        throw Console.Error("""
        --swiftbuild needs xtool-swb next to xtool (or XTL_SWB_PATH). \
        Update xtool to a build that ships it.
        """)
    }
}

/// What `xtool-swb build --result` writes (`SwiftBuildHelper.Result`).
private struct SwiftBuildResult: Decodable {
    var app: String
    var teamID: String?
}
