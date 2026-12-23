import Dependencies
import Foundation
import PackLib
import XToolSwiftBuild
import XUtils
import XcodeGenerator

/// Builds an app inside an app, with the compilers as a library.
public struct DeviceBuild: Codable, Sendable {
    /// The .xcodeproj, .xcworkspace, Package.swift or XcodeGen project.yml
    public var project: String
    public var root: String
    public var scheme: String?
    public var configuration: String
    public var triple: String
    /// Where the built app goes
    public var output: String
    /// A folder with `swiftpm/swift-sdks/darwin.artifactbundle`
    public var configurationDirectory: String
    /// The files of XToolCompiler and XToolMacros
    public var compiler: String
    public var macros: String?
    /// The folder with SwiftBuild's resource bundles
    public var resources: String

    public struct Failure: Error, CustomStringConvertible {
        public var description: String
    }

    public func run(log: @escaping @Sendable (Data) -> Void) async throws -> SwiftBuildHelper.Result {
        guard let configuration = BuildConfiguration(rawValue: configuration) else {
            throw Failure(description: "Unknown configuration '\(configuration)'")
        }
        setenv("XDG_CONFIG_HOME", configurationDirectory, 1)
        guard let sdk = try DarwinSDK.current() else {
            throw Failure(description: "Get an SDK in Settings › SDK first.")
        }
        let toolchain = try DeviceToolchain(sdk: sdk, compiler: compiler)
        let library = try CompilerLibrary(library: compiler, macros: macros, toolchain: toolchain.root)
        guard let version = SwiftVersion(library.version) else {
            throw Failure(description: "The compiler has the unknown version '\(library.version)'")
        }

        return try await withDependencies {
            $0.out = CommandOutput { data, _, _ in log(data) }
            $0.toolRunner = library.runner
            $0.swiftBuildResources = [resources]
            $0.toolchainProvider = ToolchainProvider { toolchain.description(version: version) }
        } operation: {
            var project = URL(fileURLWithPath: project)
            if ["yml", "yaml"].contains(project.pathExtension) {
                project = try XcodeGenProject.generate(spec: project)
            }
            return try await SwiftBuildHelper.build(
                project: project,
                root: URL(fileURLWithPath: root, isDirectory: true),
                scheme: scheme,
                configuration: configuration,
                triple: triple,
                output: URL(fileURLWithPath: output, isDirectory: true)
            )
        }
    }
}

/// The SDK's part of Xcode's toolchain, with files in place of the programs.
///
/// SwiftBuild only takes tools that exist and that can be run. These are never started: the
/// compiler library runs in their place.
struct DeviceToolchain {
    let root: URL

    /// - Parameter compiler: The path of the compiler library
    init(sdk: DarwinSDK, compiler: String) throws {
        root = sdk.developerDirectory.appendingPathComponent("Toolchains/XcodeDefault.xctoolchain")
        let programs = [
            "swift", "swiftc", "swift-frontend", "clang", "clang++", "ld", "ld.lld", "libtool", "strip", "ar", "nm", "lipo",
        ]
        try Self.addPrograms(programs, to: root.appendingPathComponent("usr/bin"))
        try Self.addPrograms(["llvm-lib", "ld64.lld"], to: sdk.bundle.appendingPathComponent("toolset/bin"))
        try Self.addScanner(compiler, to: root.appendingPathComponent("usr/lib/swift/host"))
    }

    /// swift-driver asks this library about targets and modules, instead of starting swift-frontend.
    /// The link is made for every build, since updates move the app.
    private static func addScanner(_ library: String, to folder: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let link = folder.appendingPathComponent("lib_InternalSwiftScan.dylib")
        try? files.removeItem(at: link)
        try files.createSymbolicLink(atPath: link.path, withDestinationPath: library)
    }

    private static func addPrograms(_ names: [String], to folder: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in names {
            let file = folder.appendingPathComponent(name)
            guard !files.fileExists(atPath: file.path) else { continue }
            let isCreated = files.createFile(
                atPath: file.path, contents: Data("#!/bin/false\n".utf8), attributes: [.posixPermissions: 0o755]
            )
            guard isCreated else { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: file.path]) }
        }
    }

    func description(version: SwiftVersion) -> Toolchain {
        Toolchain(
            toolchainRoot: FilePath(root.path),
            swiftTool: FilePath(root.appendingPathComponent("usr/bin/swift").path),
            swiftVersion: version,
            runtimeResourcePath: FilePath(root.appendingPathComponent("usr/lib/swift").path)
        )
    }
}
