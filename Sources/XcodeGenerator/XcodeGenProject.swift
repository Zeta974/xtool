import Foundation
import PathKit
import ProjectSpec
import Version
import XCLIUtils
import XUtils
import XcodeGenKit

/// Turns an XcodeGen spec into its `.xcodeproj` with XcodeGen itself (Vendor/XcodeGen), like
/// running `xcodegen generate` on a Mac before opening the project in Xcode.
public enum XcodeGenProject {
    /// The XcodeGen release vendored in Vendor/XcodeGen.
    public static let version = Version(2, 49, 1)

    /// Writes `<name>.xcodeproj` next to the spec, as `xcodegen generate` does, and returns it.
    public static func generate(spec url: URL) throws -> URL {
        let specPath = Path(url.absoluteURL.standardizedFileURL.path)
        let loader = SpecLoader(version: version)
        let project: Project
        do {
            project = try loader.loadProject(
                path: specPath,
                projectRoot: nil,
                variables: ProcessInfo.processInfo.environment
            )
        } catch {
            throw Console.Error("XcodeGen could not read \(url.lastPathComponent): \(error)")
        }
        do {
            try loader.validateProjectDictionaryWarnings()
        } catch let error as SpecValidationError {
            for validationError in error.errors {
                d.out.print("warning: \(url.lastPathComponent): \(validationError)")
            }
        } catch {
            d.out.print("warning: \(url.lastPathComponent): \(error)")
        }
        do {
            try project.validateMinimumXcodeGenVersion(version)
            try project.validate()
        } catch {
            throw Console.Error("XcodeGen: \(url.lastPathComponent) is not valid: \(error)")
        }
        for (name, command) in [("preGenCommand", project.options.preGenCommand),
                                ("postGenCommand", project.options.postGenCommand)] {
            if let command {
                d.out.print("warning: skipping XcodeGen's \(name) (\(command)); run it yourself if it's needed")
            }
        }

        let directory = specPath.parent()
        let projectPath = directory + "\(project.name).xcodeproj"
        d.out.print("Generating \(projectPath.lastComponent) with XcodeGen \(version)...")
        let writer = FileWriter(project: project)
        try writer.writePlists()
        let userName = ProcessInfo.processInfo.environment["USER"] ?? "xtool"
        let xcodeProject = try ProjectGenerator(project: project)
            .generateXcodeProject(in: directory, userName: userName)
        try writer.writeXcodeProject(xcodeProject, to: projectPath)
        return URL(fileURLWithPath: projectPath.string)
    }
}
