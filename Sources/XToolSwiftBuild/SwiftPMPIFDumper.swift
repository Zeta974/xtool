import XCLIUtils
import PackLib
import XPIF
import Foundation
import XUtils
#if canImport(Subprocess)
import Subprocess
#endif
import Dependencies

/// Uses the installed SwiftPM to resolve a package graph and generate its PIF.
public struct SwiftPMPIFDumper: DependencyKey, Sendable {
    public static var liveValue: Self { Self() }
    public static var testValue: Self { liveValue }

    var disableManifestSandbox = false

    func dump(packagePath: URL) async throws -> XPIF.Container {
        guard let packagePIF = d.packagePIF else { return try await runSwiftPM(packagePath: packagePath) }
        return try await XPIF.Container(data: packagePIF(packagePath)).relocatingPluginTools()
    }

    #if canImport(Subprocess)
    private func runSwiftPM(packagePath: URL) async throws -> XPIF.Container {
        var arguments = ["package", "--package-path", packagePath.path]
        if disableManifestSandbox {
            arguments.append("--disable-sandbox")
        }
        // Termux's SwiftPM defaults to the native build system, which can't make PIF.
        arguments += ["--build-system", "swiftbuild"]
        arguments += ["dump-pif", "--experimental-build-dylibs-as-frameworks"]

        let pif = try await Subprocess.run(
            .path(d.toolchain.swiftTool),
            arguments: Arguments(arguments),
            environment: .inherit.updating([
                // xcrun passes an SDKROOT that messes with our sdk configuration
                "SDKROOT": nil,
            ]),
            platformOptions: .withGracefulShutDown,
            input: .none,
            output: .data(limit: .max),
            error: .sequence,
        ) { execution in
            for try await line in execution.standardError.strings() where !Self.isUnusedDependencyWarning(line) {
                d.out.print(line, stream: .stderr)
            }
        }
        .checkSuccess()
        .standardOutput

        Signposter.track("Dumped PIF")

        return try XPIF.Container(data: pif).relocatingPluginTools()
    }
    #else
    // SwiftPM compiles and runs each Package.swift, which iOS doesn't allow like this.
    private func runSwiftPM(packagePath: URL) async throws -> XPIF.Container {
        throw Console.Error("Projects with Swift packages can't be built on this device yet.")
    }
    #endif

    // Matches SwiftPM's `warning: '<package>': dependency '<dependency>' is not used by any target`.
    // When resolving Xcode package dependencies, we generate a package with no targets, so SwiftPM
    // emits this warning and we need to hide it.
    public static func isUnusedDependencyWarning(_ line: String) -> Bool {
        line.hasPrefix("warning: '") && line.contains("': dependency '") && line.hasSuffix("' is not used by any target")
    }
}

extension XPIF.Container {
    /// Fixes up build tool plugin command paths.
    /// 
    /// `swift package dump-pif` hardcodes absolute paths in ./.build/out, but our DerivedData
    /// is actually in ./xtool. Rewrite accordingly.
    func relocatingPluginTools() -> Self {
        let products = URL(filePath: workspace.path, directoryHint: .isDirectory)
            .appending(path: ".build/out/Products/Debug")
            .path

        func relocate(_ value: String) -> String {
            // the directory is the configuration + the host's suffix, which is empty on macOS
            // (e.g. `Debug`, `Debug-linux-x86_64`)
            value
                .replacing("\(products)/", with: "$(BUILD_DIR)/$(CONFIGURATION)/")
                .replacing("\(products)-", with: "$(BUILD_DIR)/$(CONFIGURATION)-")
        }

        var container = self
        container.workspace.projects = workspace.projects.map { project in
            var project = project
            project.targets = project.targets.map { target in
                var target = target
                target.common.customTasks = target.common.customTasks.map { task in
                    var task = task
                    task.commandLine = task.commandLine.map(relocate)
                    task.environment = task.environment.map { .init(relocate($0.first), relocate($0.second)) }
                    task.workingDirectory = task.workingDirectory.map(relocate)
                    task.inputFilePaths = task.inputFilePaths.map(relocate)
                    task.outputFilePaths = task.outputFilePaths.map(relocate)
                    return task
                }
                return target
            }
            return project
        }
        return container
    }
}

/// Describes a package and all that it uses, as `swift package dump-pif` does.
public typealias PackagePIF = @Sendable (_ package: URL) async throws -> Data

private enum PackagePIFKey: DependencyKey {
    static let liveValue: PackagePIF? = nil
    static let testValue: PackagePIF? = nil
}

extension DependencyValues {
    /// Takes the place of SwiftPM's program, where there is none.
    public var packagePIF: PackagePIF? {
        get { self[PackagePIFKey.self] }
        set { self[PackagePIFKey.self] = newValue }
    }

    var swiftPMPIFDumper: SwiftPMPIFDumper {
        get { self[SwiftPMPIFDumper.self] }
        set { self[SwiftPMPIFDumper.self] = newValue }
    }
}
