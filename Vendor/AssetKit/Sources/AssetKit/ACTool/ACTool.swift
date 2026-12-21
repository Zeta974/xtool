import ArgumentParser
import Foundation

/// A stand-in for Xcode's `actool`, covering the invocations SwiftBuild
/// makes when building an iOS app:
///
/// - `--version --output-format xml1`, to discover the tool.
/// - `--compile <dir> [options] <catalogs...>`, which writes `Assets.car`,
///   the loose app icon PNGs, the partial Info.plist and the dependency info.
/// - `--print-asset-tag-combinations`, used with on-demand resources (always
///   empty, since AssetKit doesn't support asset tags).
///
/// - `--generate-swift-asset-symbols`, `--generate-objc-asset-symbols` and
///   `--generate-asset-symbol-index`, which write the asset symbol files
///   (`GeneratedAssetSymbols.swift` and friends) instead of compiling.
///
/// Like actool, everything is reported on stdout, in the format chosen with
/// `--output-format` (xml1 by default).
///
/// ```swift
/// do {
///     let tool = try ACTool(arguments: Array(CommandLine.arguments.dropFirst()))
///     let stdout = try await tool.run(workingDirectory: cwd)
///     // exit 0
/// } catch {
///     // error.output is stdout, error.exitCode is the exit status
/// }
/// ```
public struct ACTool: Sendable {
    /// The actool release whose output AssetKit matches, reported by `--version`.
    public static let bundleVersion = "25509"
    public static let shortBundleVersion = "27.3"

    /// Compiles the catalogs for `--compile`. xtool: injectable, so xtool can reuse the
    /// asset catalog builder of its own build path (merging catalogs, skipping what
    /// AssetKit can't compile); defaults to ``XCAssetCompiler`` on a single catalog.
    public var compiler: any ACToolCompiler = DefaultACToolCompiler()

    let options: ACToolOptions

    /// Parses an actool command line.
    ///
    /// - Parameter arguments: The arguments, not including the program name.
    /// - Throws: An ``ACToolError`` with actool's output for malformed
    ///   arguments. `--help` also throws, with exit code 0 and the help text
    ///   as output.
    public init(arguments: [String]) throws(ACToolError) {
        do {
            options = try ACToolOptions.parse(arguments)
        } catch {
            throw ACToolError(parsing: error, arguments: arguments)
        }
    }

    /// Does the work and returns what actool would print to stdout.
    ///
    /// Relative paths are resolved against `workingDirectory`.
    ///
    /// - Throws: An ``ACToolError`` carrying the output if any error was
    ///   reported. Outputs that could be produced are still written.
    public func run(workingDirectory: URL) async throws(ACToolError) -> Data {
        var report = ACToolReport()
        await perform(workingDirectory: workingDirectory, report: &report)
        let output = report.render(options.outputFormat)
        if report.hasErrors {
            throw ACToolError(exitCode: 1, output: output)
        }
        return output
    }

    private func perform(workingDirectory: URL, report: inout ACToolReport) async {
        if options.version {
            report.version = (Self.bundleVersion, Self.shortBundleVersion)
            return
        }
        if options.printAssetTagCombinations {
            report.assetTagCombinations = []
            return
        }

        func resolve(_ path: String) -> URL {
            URL(fileURLWithPath: path, relativeTo: workingDirectory).standardizedFileURL
        }
        let catalogs = options.inputs.map(resolve)
        report.diagnosticLocation = catalogs.first?.path

        if options.generatesAssetSymbols {
            await generateAssetSymbols(catalogs: catalogs, resolve: resolve, report: &report)
            return
        }

        // Without --compile, actool does nothing.
        guard let compile = options.compile else { return }

        if let platform = options.platform, !["iphoneos", "iphonesimulator"].contains(platform) {
            report.error("Unsupported platform '\(platform)'. Only iphoneos and iphonesimulator are supported.")
            return
        }
        guard !catalogs.isEmpty else {
            report.error("No input asset catalogs were specified.")
            return
        }

        let outputDirectory = resolve(compile)
        let partialInfoPlist = options.outputPartialInfoPlist.map(resolve)
        var appIcon = options.appIcon
        if appIcon != nil, partialInfoPlist == nil {
            report.notice("Compiling app icons requires passing \"--output-partial-info-plist [path]\".")
            appIcon = nil
        }

        var outputs: [URL] = []
        do {
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            let result = try await compiler.compile(
                catalogs: catalogs,
                appIcon: appIcon,
                deploymentTarget: options.minimumDeploymentTarget ?? "15.0",
                targetDevices: options.targetDevices,
                outputDirectory: outputDirectory
            )
            for warning in result.warnings {
                report.warning(warning)
            }

            if let partialInfoPlist {
                var plist: [String: Any] = [:]
                for (key, value) in result.infoPlistAdditions {
                    plist[key] = value
                }
                if let accentColor = options.accentColor {
                    plist["NSAccentColorName"] = accentColor
                }
                if let widgetBackgroundColor = options.widgetBackgroundColor {
                    plist["NSWidgetBackgroundColorName"] = widgetBackgroundColor
                }
                let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try write(data, to: partialInfoPlist)
                outputs.append(partialInfoPlist)
            }
            outputs += result.outputFiles

            report.outputFiles = outputs.map(\.path)
        } catch {
            report.error(String(describing: error))
        }

        if let exportDependencyInfo = options.exportDependencyInfo {
            let info = DependencyInfo(
                version: "actool-\(Self.bundleVersion)",
                inputs: catalogs.map(\.path),
                outputs: outputs.map(\.path)
            )
            do {
                try write(info.data(), to: resolve(exportDependencyInfo))
            } catch {
                report.error("Could not write dependency info: \(error)")
            }
        }
    }

    /// SwiftBuild asks for asset symbols on a separate actool invocation,
    /// which doesn't compile anything.
    private func generateAssetSymbols(
        catalogs: [URL],
        resolve: (String) -> URL,
        report: inout ACToolReport
    ) async {
        let loaded: [LoadedCatalog]
        do {
            var result: [LoadedCatalog] = []
            for catalog in catalogs {
                result.append(try await CatalogLoader(targetDevices: options.targetDevices).load(catalog: catalog))
            }
            loaded = result
        } catch {
            report.error(String(describing: error))
            return
        }

        func isNo(_ value: String?) -> Bool { value?.uppercased() == "NO" }

        var symbolOptions = AssetSymbolGenerator.Options()
        symbolOptions.bundleIdentifier = options.bundleIdentifier ?? ""
        symbolOptions.generatesExtensions = !isNo(options.generateSwiftAssetSymbolExtensions)
        symbolOptions.emitsWarnings = !isNo(options.generateAssetSymbolWarnings)
        if !options.generateAssetSymbolFrameworkSupport.isEmpty {
            symbolOptions.frameworks = options.generateAssetSymbolFrameworkSupport
                .compactMap(AssetSymbolGenerator.Framework.init(rawValue:))
        }

        // ColorResource and ImageResource need iOS 17, so for older targets
        // actool declares them itself. Asking for anything other than YES
        // explicitly gives up on Swift symbols there instead.
        let backwards = options.generateAssetSymbolBackwardsDeploymentSupport
        let needsBackwardsDeployment = options.minimumDeploymentTarget
            .flatMap { $0.split(separator: ".").first.flatMap { Int($0) } }
            .map { $0 < 17 } ?? false
        var swiftSymbols = true
        if backwards?.uppercased() == "YES" {
            symbolOptions.backwardsDeployment = true
        } else if needsBackwardsDeployment {
            if backwards == nil {
                symbolOptions.backwardsDeployment = true
            } else {
                swiftSymbols = false
            }
        }

        let generator = AssetSymbolGenerator(catalogs: loaded, options: symbolOptions)
        var files: [(path: String, contents: () throws -> Data)] = []
        if let path = options.generateSwiftAssetSymbols {
            files.append((path, { Data((swiftSymbols ? generator.swiftSource() : "").utf8) }))
        }
        if let path = options.generateObjcAssetSymbols {
            files.append((path, { Data(generator.objcHeader().utf8) }))
        }
        if let path = options.generateAssetSymbolIndex {
            files.append((path, generator.index))
        }

        var outputs: [String] = []
        for file in files {
            let url = resolve(file.path)
            do {
                try write(file.contents(), to: url)
                outputs.append(url.path)
            } catch {
                report.error("Could not write \(url.path): \(error)")
            }
        }
        report.outputFiles = outputs.sorted()
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
}

/// actool's result when it doesn't succeed: what it printed to stdout, and
/// the exit code.
public struct ACToolError: Error, Sendable, CustomStringConvertible {
    public var exitCode: Int32
    /// What actool prints to stdout, in the requested output format.
    public var output: Data

    public init(exitCode: Int32, output: Data) {
        self.exitCode = exitCode
        self.output = output
    }

    init(parsing error: any Error, arguments: [String]) {
        if ACToolOptions.exitCode(for: error) == .success {
            // --help
            exitCode = 0
            output = Data((ACToolOptions.fullMessage(for: error) + "\n").utf8)
            return
        }
        exitCode = 1
        // The arguments didn't parse, so look for the output format by hand.
        let format = arguments.firstIndex(of: "--output-format")
            .flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
            .flatMap(ACToolOutputFormat.init(rawValue:))
            ?? .xml1
        var report = ACToolReport()
        report.error(ACToolOptions.message(for: error))
        output = report.render(format)
    }

    public var description: String {
        String(decoding: output, as: UTF8.self)
    }
}

/// What ``ACTool`` needs from an asset catalog compiler for `--compile`.
public protocol ACToolCompiler: Sendable {
    /// Compiles `catalogs` into `outputDirectory` (`Assets.car` and loose app icon files).
    /// No `targetDevices` means every iOS device.
    func compile(
        catalogs: [URL],
        appIcon: String?,
        deploymentTarget: String,
        targetDevices: Set<TargetDevice>,
        outputDirectory: URL
    ) async throws -> ACToolCompileResult
}

public struct ACToolCompileResult: Sendable {
    /// Keys for the partial Info.plist (app icon names, ...).
    public var infoPlistAdditions: [String: any Sendable]
    /// Files written, `Assets.car` last (as actool lists them).
    public var outputFiles: [URL]
    public var warnings: [String]

    public init(infoPlistAdditions: [String: any Sendable] = [:], outputFiles: [URL], warnings: [String] = []) {
        self.infoPlistAdditions = infoPlistAdditions
        self.outputFiles = outputFiles
        self.warnings = warnings
    }
}

/// Compiles a single catalog with ``XCAssetCompiler``.
public struct DefaultACToolCompiler: ACToolCompiler {
    public init() {}

    public func compile(
        catalogs: [URL],
        appIcon: String?,
        deploymentTarget: String,
        targetDevices: Set<TargetDevice>,
        outputDirectory: URL
    ) async throws -> ACToolCompileResult {
        guard catalogs.count == 1 else {
            throw ACToolError(exitCode: 1, output: Data("Only one asset catalog is supported.".utf8))
        }
        let compiled = try await XCAssetCompiler(deploymentTarget: deploymentTarget, targetDevices: targetDevices)
            .compile(catalog: catalogs[0])
        var outputs: [URL] = []
        let icon = appIcon == nil ? nil : compiled.appIconBundle
        for file in icon?.looseFiles ?? [] {
            let url = outputDirectory.appendingPathComponent(file.name)
            try file.data.write(to: url)
            outputs.append(url)
        }
        let car = outputDirectory.appendingPathComponent("Assets.car")
        try compiled.carData.write(to: car)
        outputs.append(car)
        return ACToolCompileResult(infoPlistAdditions: icon?.infoPlistAdditions ?? [:], outputFiles: outputs)
    }
}
