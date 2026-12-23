import Foundation
#if canImport(Subprocess)
import Subprocess
#endif
import XcodeProjects
import XUtils

/// Runs the Run Script build phases of an Xcode project's targets like Xcode does: at their
/// place in the build, with the build settings in the environment, skipped when their
/// declared outputs are newer than their inputs.
///
/// Scripts placed before Compile Sources run before the Swift build (so they can generate
/// sources). Scripts placed after it run once the app is assembled, before it's signed.
public struct XcodeBuildScripts: Sendable {
    public typealias Stage = XcodeBuildGraph.ScriptPhase.Stage

    struct TargetScripts: Sendable {
        var target: XcodeBuildGraph.Target
        /// Swift module name, which names the target's product in the app.
        var moduleName: String
        /// Expanded build settings.
        var settings: [String: String]
    }

    /// Targets in build order: dependencies before the targets that use them.
    var targets: [TargetScripts]
    var projectName: String
    var configuration: String
    /// Where intermediate files go, like Xcode's `Build/Intermediates.noindex`.
    var intermediatesDirectory: URL
    var log: @Sendable (String) -> Void
    var warn: @Sendable (String) -> Void

    public var isEmpty: Bool {
        targets.allSatisfy { $0.target.scriptPhases.isEmpty }
    }

    /// What the build provides to scripts.
    public struct Context: Sendable {
        /// The Darwin SDK the app is built with.
        public var sdk: DarwinSDK?
        /// Where the built app goes (`BUILT_PRODUCTS_DIR`).
        public var builtProductsDirectory: URL
        /// The app's bundle, once it's assembled.
        public var appBundle: URL?
        /// Where SwiftPM left the compiled modules, once they're built.
        public var compiledModulesDirectory: URL?
        /// The xtool executable, for the `xcrun`, `PlistBuddy` and `ditto` stand-ins.
        public var xtoolExecutable: URL?

        public init(sdk: DarwinSDK?, builtProductsDirectory: URL, appBundle: URL? = nil, xtoolExecutable: URL? = nil) {
            self.sdk = sdk
            self.builtProductsDirectory = builtProductsDirectory
            self.appBundle = appBundle
            self.xtoolExecutable = xtoolExecutable
        }
    }

    /// Files that a target's scripts of `stage` declare as outputs, with build settings
    /// expanded (including the file lists that already exist).
    func declaredOutputs(of target: TargetScripts, stage: Stage, context: Context) -> [URL] {
        let environment = environment(for: target, context: context)
        func expand(_ value: String) -> String {
            self.expand(value, of: target, environment: environment)
        }
        func absolute(_ path: String) -> URL {
            Self.absolute(path, in: target.target.sourceRoot)
        }
        var outputs: [URL] = []
        for phase in target.target.scriptPhases where phase.stage == stage {
            outputs += phase.outputPaths.map { absolute(expand($0)) }
            for list in phase.outputFileListPaths {
                guard let contents = try? String(contentsOf: absolute(expand(list)), encoding: .utf8) else { continue }
                outputs += contents
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && !$0.hasPrefix("#") }
                    .map { absolute(expand($0)) }
            }
        }
        return outputs
    }

    /// Runs every target's scripts of `stage`, dependencies first.
    public func run(_ stage: Stage, context: Context) async throws {
        let toolsDirectory = try makeScriptTools(context: context)
        for target in targets {
            if stage == .afterCompile { try copyGeneratedHeader(of: target, context: context) }
            for (index, phase) in target.target.scriptPhases.enumerated() where phase.stage == stage {
                try await run(phase, index: index, of: target, context: context, toolsDirectory: toolsDirectory)
            }
        }
    }

    /// Puts the header the compiler wrote for Objective-C (`<Module>-Swift.h`) where Xcode does.
    private func copyGeneratedHeader(of target: TargetScripts, context: Context) throws {
        guard !target.target.scriptPhases.isEmpty, let modules = context.compiledModulesDirectory else { return }
        let header = modules.appendingPathComponent(
            "\(target.moduleName).build/include/\(target.moduleName)-Swift.h"
        )
        guard let contents = try? Data(contentsOf: header) else { return }
        let environment = environment(for: target, context: context)
        let name = expand("$(SWIFT_OBJC_INTERFACE_HEADER_NAME)", of: target, environment: environment)
        let directory = URL(fileURLWithPath: environment["DERIVED_FILE_DIR"]!, isDirectory: true)
        let destination = directory.appendingPathComponent(name)
        // Left alone when it's the same, so that scripts using it aren't run again.
        guard !name.isEmpty, (try? Data(contentsOf: destination)) != contents else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try contents.write(to: destination)
    }

    /// Expands build settings in a script's paths. These also know the settings that Xcode has
    /// but doesn't export to scripts.
    private func expand(_ value: String, of target: TargetScripts, environment: [String: String]) -> String {
        var settings = environment
        if target.settings["SWIFT_OBJC_INTERFACE_HEADER_NAME"] == nil {
            settings["SWIFT_OBJC_INTERFACE_HEADER_NAME"] = "\(target.moduleName)-Swift.h"
        }
        return InfoPlistVariables.expand(string: value, settings: settings)
    }

    // MARK: - Running a phase

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private func run(
        _ phase: XcodeBuildGraph.ScriptPhase,
        index: Int,
        of target: TargetScripts,
        context: Context,
        toolsDirectory: URL?
    ) async throws {
        var environment = self.environment(for: target, context: context)
        guard !phase.runOnlyForDeploymentPostprocessing || environment["DEPLOYMENT_POSTPROCESSING"] == "YES" else {
            return
        }

        let tempDirectory = URL(fileURLWithPath: environment["TARGET_TEMP_DIR"]!)
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: URL(fileURLWithPath: environment["DERIVED_FILE_DIR"]!),
            withIntermediateDirectories: true
        )

        func expand(_ value: String) -> String {
            self.expand(value, of: target, environment: environment)
        }
        func absolute(_ path: String) -> URL {
            Self.absolute(path, in: target.target.sourceRoot)
        }

        // Xcode gives scripts its own copy of each file list, with build settings expanded.
        var inputs = phase.inputPaths.map(expand)
        var outputs = phase.outputPaths.map(expand)
        let lists: [(kind: String, paths: [String])] = [
            ("INPUT", phase.inputFileListPaths),
            ("OUTPUT", phase.outputFileListPaths),
        ]
        for (kind, paths) in lists {
            environment["SCRIPT_\(kind)_FILE_LIST_COUNT"] = "\(paths.count)"
            for (listIndex, path) in paths.enumerated() {
                let listURL = absolute(expand(path))
                guard let contents = try? String(contentsOf: listURL, encoding: .utf8) else {
                    throw StringError("""
                    Unable to load contents of file list: '\(listURL.path)' \
                    (Run Script '\(phase.name)' of '\(target.target.name)')
                    """)
                }
                let entries = contents
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && !$0.hasPrefix("#") }
                    .map(expand)
                if kind == "INPUT" { inputs += entries } else { outputs += entries }
                let resolved = tempDirectory.appendingPathComponent(
                    "\(kind.lowercased())-\(index)-\(listIndex)-\(listURL.lastPathComponent)"
                )
                try Data(entries.map { "\($0)\n" }.joined().utf8).write(to: resolved)
                environment["SCRIPT_\(kind)_FILE_LIST_\(listIndex)"] = resolved.path
            }
        }
        environment["SCRIPT_INPUT_FILE_COUNT"] = "\(phase.inputPaths.count)"
        for (fileIndex, path) in phase.inputPaths.enumerated() {
            environment["SCRIPT_INPUT_FILE_\(fileIndex)"] = expand(path)
        }
        environment["SCRIPT_OUTPUT_FILE_COUNT"] = "\(phase.outputPaths.count)"
        for (fileIndex, path) in phase.outputPaths.enumerated() {
            environment["SCRIPT_OUTPUT_FILE_\(fileIndex)"] = expand(path)
        }

        // Dependency analysis, like Xcode: skip when nothing changed since the last run.
        let stamp = tempDirectory.appendingPathComponent("Script-\(index).stamp")
        let fingerprint = ([phase.shellPath, phase.script] + inputs + ["->"] + outputs).joined(separator: "\n")
        if !phase.alwaysOutOfDate {
            if outputs.isEmpty {
                warn("""
                Run script build phase '\(phase.name)' will be run during every build because it does not \
                specify any outputs. To address this issue, either add output dependencies to the script \
                phase, or configure it to run in every build by unchecking "Based on dependency analysis" \
                in the script phase. (in target '\(target.target.name)' from project '\(projectName)')
                """)
            } else if Self.isUpToDate(
                inputs: inputs.map(absolute),
                outputs: outputs.map(absolute),
                stamp: stamp,
                fingerprint: fingerprint
            ) {
                return
            }
        }
        for input in inputs.map(absolute) where !fileManager.fileExists(atPath: input.path) {
            warn("""
            Run Script '\(phase.name)' of '\(target.target.name)': the input \(input.path) doesn't exist \
            (xtool may not make this file yet).
            """)
        }
        for output in outputs.map(absolute) {
            try? fileManager.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        }

        // Xcode writes the script to a file that starts with `#!<shell>`, then runs it.
        var script = phase.script
        #if !os(macOS)
        if let toolsDirectory {
            environment["PATH"] = "\(toolsDirectory.path):\(environment["PATH"] ?? "")"
            environment["XTOOL_SCRIPT_TOOLS_DIR"] = toolsDirectory.path
            // macOS paths of the tools xtool stands in for; they don't exist here.
            for (path, name) in Self.macOSToolPaths {
                script = script.replacingOccurrences(of: path, with: name)
            }
        }
        #endif
        let scriptFile = tempDirectory.appendingPathComponent("Script-\(index).sh")
        try Data("#!\(phase.shellPath)\n\(script)\n".utf8).write(to: scriptFile)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptFile.path)
        let (shell, shellArguments) = try Self.interpreter(for: phase, environment: environment)

        log("Running script '\(phase.name)' of '\(target.target.name)'")
        if phase.showEnvVarsInLog, ProcessInfo.processInfo.environment["XTL_SHOW_SCRIPT_ENV"] != nil {
            for key in environment.keys.sorted() {
                log("    export \(key)\\=\(environment[key]!)")
            }
        }
        #if canImport(Subprocess)
        let result = try await Subprocess.run(
            .path(FilePath(shell)),
            arguments: .init(shellArguments + [scriptFile.path]),
            environment: .inherit.updating(environment.mapKeys { Environment.Key(stringLiteral: $0) }),
            workingDirectory: FilePath(target.target.sourceRoot.path),
            output: .currentStandardOutput,
            error: .currentStandardError
        )
        guard result.terminationStatus.isSuccess else {
            throw StringError("""
            Command PhaseScriptExecution failed with a nonzero exit code \
            (Run Script '\(phase.name)' of '\(target.target.name)': \(result.terminationStatus))
            """)
        }
        try? Data(fingerprint.utf8).write(to: stamp)
        #else
        // iOS apps can't start a shell; a later step runs scripts some other way.
        throw StringError("""
        Run Script '\(phase.name)' of '\(target.target.name)' needs a shell, which this platform \
        can't start
        """)
        #endif
    }

    /// A path relative to the project directory, as Xcode resolves script inputs and outputs.
    static func absolute(_ path: String, in directory: URL) -> URL {
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : directory.appendingPathComponent(path)
        return url.standardizedFileURL
    }

    static let macOSToolPaths: [(String, String)] = [
        ("/usr/libexec/PlistBuddy", "PlistBuddy"),
        ("/usr/bin/xcrun", "xcrun"),
        ("/usr/bin/ditto", "ditto"),
    ]

    /// Whether every output is newer than every input, and the script hasn't changed since it
    /// last ran.
    static func isUpToDate(inputs: [URL], outputs: [URL], stamp: URL, fingerprint: String) -> Bool {
        guard let previous = try? String(contentsOf: stamp, encoding: .utf8), previous == fingerprint else {
            return false
        }
        func modified(_ url: URL) -> Date? {
            (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        }
        var oldestOutput = Date.distantFuture
        for output in outputs {
            guard let date = modified(output) else { return false }
            oldestOutput = min(oldestOutput, date)
        }
        let newestInput = inputs.compactMap(modified).max() ?? .distantPast
        return newestInput <= oldestOutput
    }

    /// The program that runs a script: its shell path, or the shell of that name in `PATH`
    /// when the path doesn't exist here (Termux has no `/bin/sh`).
    static func interpreter(
        for phase: XcodeBuildGraph.ScriptPhase,
        environment: [String: String]
    ) throws -> (String, [String]) {
        var words = phase.shellPath.split(separator: " ").map(String.init)
        if words.isEmpty { words = ["/bin/sh"] }
        var program = words.removeFirst()
        // `#!/usr/bin/env tool` style
        if URL(fileURLWithPath: program).lastPathComponent == "env", !words.isEmpty,
           !FileManager.default.isExecutableFile(atPath: program) {
            program = words.removeFirst()
        }
        if FileManager.default.isExecutableFile(atPath: program) {
            return (program, words)
        }
        let name = URL(fileURLWithPath: program).lastPathComponent
        let path = (environment["PATH"] ?? ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map { URL(fileURLWithPath: String($0)).appendingPathComponent(name).path }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let path else {
            throw StringError("""
            Run Script '\(phase.name)' needs \(phase.shellPath), which isn't installed. \
            Install '\(name)' (e.g. `pkg install \(name)` on Termux).
            """)
        }
        return (path, words)
    }

    /// Writes `xcrun`, `PlistBuddy` and `ditto` stand-ins into a folder for `PATH`. macOS has the
    /// real tools.
    private func makeScriptTools(context: Context) throws -> URL? {
        #if os(macOS)
        return nil
        #else
        guard let xtool = context.xtoolExecutable else { return nil }
        let directory = intermediatesDirectory.appendingPathComponent("ScriptTools", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let shell = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map { URL(fileURLWithPath: String($0)).appendingPathComponent("sh").path }
            .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/bin/sh"
        for (name, tool) in [("xcrun", "xcrun"), ("PlistBuddy", "plistbuddy"), ("ditto", "ditto")] {
            let file = directory.appendingPathComponent(name)
            let quoted = "'" + xtool.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
            try Data("#!\(shell)\nexec \(quoted) script-tool \(tool) \"$@\"\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        return directory
        #endif
    }

    // MARK: - Environment

    // swiftlint:disable function_body_length cyclomatic_complexity
    /// The build settings Xcode gives a target's scripts: the target's own settings, plus the
    /// paths of the build and of the product.
    func environment(for target: TargetScripts, context: Context) -> [String: String] {
        var environment = target.settings
        let settings = target.settings
        func set(_ key: String, _ value: String) {
            environment[key] = value
        }
        func setDefault(_ key: String, _ value: String) {
            if environment[key]?.isEmpty ?? true { environment[key] = value }
        }

        let platformDirectoryName = "\(configuration)-iphoneos"
        let builtProducts = context.builtProductsDirectory.standardizedFileURL.path
        let objectRoot = intermediatesDirectory.path
        let projectTemp = "\(objectRoot)/\(projectName).build"
        let configurationTemp = "\(projectTemp)/\(platformDirectoryName)"
        let targetTemp = "\(configurationTemp)/\(target.target.name).build"

        let sourceRoot = target.target.sourceRoot.path
        for key in ["SRCROOT", "SOURCE_ROOT", "PROJECT_DIR"] { setDefault(key, sourceRoot) }
        setDefault("TARGET_NAME", target.target.name)
        setDefault("PROJECT_NAME", projectName)
        setDefault("CONFIGURATION", configuration)
        set("ACTION", "build")
        setDefault("DEPLOYMENT_POSTPROCESSING", "NO")
        set("TARGETNAME", target.target.name)
        set("PROJECT", projectName)
        set("SYMROOT", context.builtProductsDirectory.deletingLastPathComponent().path)
        set("BUILD_DIR", environment["SYMROOT"]!)
        set("BUILD_ROOT", environment["SYMROOT"]!)
        set("OBJROOT", objectRoot)
        set("PROJECT_TEMP_ROOT", objectRoot)
        set("PROJECT_TEMP_DIR", projectTemp)
        set("CONFIGURATION_TEMP_DIR", configurationTemp)
        set("TARGET_TEMP_DIR", targetTemp)
        set("TEMP_DIR", targetTemp)
        set("TEMP_FILES_DIR", targetTemp)
        set("TEMP_FILE_DIR", targetTemp)
        set("DERIVED_FILE_DIR", "\(targetTemp)/DerivedSources")
        set("DERIVED_FILES_DIR", "\(targetTemp)/DerivedSources")
        set("DERIVED_SOURCES_DIR", "\(targetTemp)/DerivedSources")
        set("OBJECT_FILE_DIR", "\(targetTemp)/Objects")
        set("OBJECT_FILE_DIR_normal", "\(targetTemp)/Objects-normal")
        set("BUILT_PRODUCTS_DIR", builtProducts)
        set("CONFIGURATION_BUILD_DIR", builtProducts)
        set("TARGET_BUILD_DIR", builtProducts)
        set("ARCHS", settings["ARCHS"].flatMap { $0.isEmpty || $0.contains("$") ? nil : $0 } ?? "arm64")
        set("CURRENT_ARCH", "undefined_arch")
        set("NATIVE_ARCH", "arm64")
        set("CURRENT_VARIANT", "normal")
        set("PLATFORM_NAME", "iphoneos")
        set("EFFECTIVE_PLATFORM_NAME", "-iphoneos")
        set("PLATFORM_DISPLAY_NAME", "iOS")
        set("PLATFORM_PREFERRED_ARCH", "arm64")
        set("CORRESPONDING_SIMULATOR_PLATFORM_NAME", "iphonesimulator")

        if let sdk = context.sdk {
            let developer = sdk.bundle.appendingPathComponent("Developer")
            let platform = developer.appendingPathComponent("Platforms/iPhoneOS.platform")
            let version = sdk.platformSDKVersion(platform: "iPhoneOS")
            let sdks = platform.appendingPathComponent("Developer/SDKs")
            let sdkRoot = [version.map { "iPhoneOS\($0).sdk" }, "iPhoneOS.sdk"]
                .compactMap { $0 }
                .map { sdks.appendingPathComponent($0) }
                .first { FileManager.default.fileExists(atPath: $0.path) }
                ?? sdks.appendingPathComponent("iPhoneOS.sdk")
            set("DEVELOPER_DIR", developer.path)
            set("DEVELOPER_BIN_DIR", developer.appendingPathComponent("usr/bin").path)
            set("PLATFORM_DIR", platform.path)
            set("PLATFORM_DEVELOPER_BIN_DIR", platform.appendingPathComponent("Developer/usr/bin").path)
            set("SDKROOT", sdkRoot.path)
            set("SDK_DIR", sdkRoot.path)
            if let version {
                set("SDK_VERSION", version)
                set("SDK_NAME", "iphoneos\(version)")
                set("SDK_NAMES", "iphoneos\(version)")
                set("PLATFORM_PRODUCT_BUILD_VERSION", sdk.infoPlistKeys(platform: "iPhoneOS")["DTPlatformBuild"] ?? "")
            }
            let xcode = sdk.xcodeInfoPlistKeys()
            if let actual = xcode["DTXcode"], let number = Int(actual) {
                set("XCODE_VERSION_ACTUAL", actual)
                set("XCODE_VERSION_MAJOR", String(format: "%04d", number / 100 * 100))
                set("XCODE_VERSION_MINOR", String(format: "%04d", number / 10 * 10))
            }
            if let build = xcode["DTXcodeBuild"] {
                set("XCODE_PRODUCT_BUILD_VERSION", build)
            }
        }

        // The product and where its parts are.
        let productName = settings["PRODUCT_NAME"] ?? target.moduleName
        set("EXECUTABLE_NAME", target.moduleName)
        switch target.target.kind {
        case _ where target.target.kind == .framework && settings["MACH_O_TYPE"] != "staticlib",
             .application, .appExtension:
            let wrapper: String
            switch target.target.kind {
            case .application:
                wrapper = context.appBundle?.lastPathComponent ?? "\(target.moduleName).app"
                set("PRODUCT_TYPE", "com.apple.product-type.application")
                set("MACH_O_TYPE", "mh_execute")
            case .appExtension:
                // xtool builds extensions straight into the app's PlugIns folder.
                wrapper = "\(target.moduleName).appex"
                if let app = context.appBundle {
                    set("TARGET_BUILD_DIR", app.appendingPathComponent("PlugIns").path)
                }
                set("PRODUCT_TYPE", "com.apple.product-type.app-extension")
                set("MACH_O_TYPE", "mh_execute")
            default:
                // xtool builds frameworks straight into the app's Frameworks folder.
                wrapper = "\(target.moduleName).framework"
                if let app = context.appBundle {
                    set("TARGET_BUILD_DIR", app.appendingPathComponent("Frameworks").path)
                }
                set("PRODUCT_TYPE", "com.apple.product-type.framework")
                set("MACH_O_TYPE", "mh_dylib")
            }
            let wrapperExtension = URL(fileURLWithPath: wrapper).pathExtension
            set("WRAPPER_NAME", wrapper)
            set("WRAPPER_SUFFIX", ".\(wrapperExtension)")
            set("WRAPPER_EXTENSION", wrapperExtension)
            set("FULL_PRODUCT_NAME", wrapper)
            set("CONTENTS_FOLDER_PATH", wrapper)
            set("EXECUTABLE_FOLDER_PATH", wrapper)
            set("EXECUTABLE_PATH", "\(wrapper)/\(environment["EXECUTABLE_NAME"]!)")
            set("INFOPLIST_PATH", "\(wrapper)/Info.plist")
            set("PKGINFO_PATH", "\(wrapper)/PkgInfo")
            set("UNLOCALIZED_RESOURCES_FOLDER_PATH", wrapper)
            set("FRAMEWORKS_FOLDER_PATH", "\(wrapper)/Frameworks")
            set("SHARED_FRAMEWORKS_FOLDER_PATH", "\(wrapper)/SharedFrameworks")
            set("SHARED_SUPPORT_FOLDER_PATH", "\(wrapper)/SharedSupport")
            set("PLUGINS_FOLDER_PATH", "\(wrapper)/PlugIns")
            set("EXTENSIONS_FOLDER_PATH", "\(wrapper)/Extensions")
            set("SCRIPTS_FOLDER_PATH", "\(wrapper)/Scripts")
            set("JAVA_FOLDER_PATH", "\(wrapper)/Java")
            set("XPCSERVICES_FOLDER_PATH", "\(wrapper)/XPCServices")
            set("DOCUMENTATION_FOLDER_PATH", "\(wrapper)/English.lproj/Documentation")
            set("LOCALIZED_RESOURCES_FOLDER_PATH", "\(wrapper)/\(settings["DEVELOPMENT_LANGUAGE"] ?? "en").lproj")
            set("DWARF_DSYM_FILE_NAME", "\(wrapper).dSYM")
        default:
            let name = "lib\(productName).a"
            set("EXECUTABLE_NAME", name)
            set("EXECUTABLE_PATH", name)
            set("FULL_PRODUCT_NAME", name)
            set("PRODUCT_TYPE", "com.apple.product-type.library.static")
            set("MACH_O_TYPE", "staticlib")
            set("DWARF_DSYM_FILE_NAME", "\(name).dSYM")
        }
        set("DWARF_DSYM_FOLDER_PATH", builtProducts)
        set("PRODUCT_NAME", productName)
        set("PRODUCT_MODULE_NAME", settings["PRODUCT_MODULE_NAME"] ?? target.moduleName)
        if let plist = settings["INFOPLIST_FILE"], !plist.isEmpty {
            set("PRODUCT_SETTINGS_PATH", Self.absolute(plist, in: target.target.sourceRoot).path)
        }
        // Like Xcode, only settings with a value are exported.
        return environment.filter { !$0.value.isEmpty }
    }
}

// swiftlint:enable function_body_length cyclomatic_complexity

extension Dictionary {
    fileprivate func mapKeys<T: Hashable>(_ transform: (Key) -> T) -> [T: Value] {
        [T: Value](uniqueKeysWithValues: map { (transform($0.key), $0.value) })
    }
}
