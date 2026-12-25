import Basics
import Foundation
import PackageGraph
import PackageLoading
import PackageModel
import SPMBuildCore
import SwiftBuildSupport
import Workspace

/// Does what `swift package dump-pif` does, in apps that can't start programs.
///
/// This is SwiftPM itself, as a library: it finds the packages, picks their versions and describes
/// how to build them. Only what it leaves to programs is done in another way.
public struct PackageLoader: Sendable {
    /// Turns a Package.swift into a library that this app may load.
    public struct ManifestCompiler: Sendable {
        /// What `swiftc -print-target-info` prints for this device
        public var targetInfo: @Sendable () throws -> String
        /// Compiles with these options of swiftc (without the ones for the linker) to a library, or
        /// throws ``PackageLoader/Failure`` with what the compiler said. Returns its warnings.
        public var compile: @Sendable (_ options: [String], _ library: String) throws -> String

        public init(
            targetInfo: @escaping @Sendable () throws -> String,
            compile: @escaping @Sendable (_ options: [String], _ library: String) throws -> String
        ) {
            self.targetInfo = targetInfo
            self.compile = compile
        }
    }

    public struct Failure: Error, CustomStringConvertible {
        public var description: String
        public init(description: String) { self.description = description }
    }

    /// The folder with `swiftc`
    public var toolchain: URL
    /// The folder with the modules PackageDescription and CompilerPluginSupport
    public var modules: URL
    /// Where results are kept for other projects
    public var cache: URL
    public var compiler: ManifestCompiler
    public var log: @Sendable (String) -> Void

    public init(
        toolchain: URL, modules: URL, cache: URL, compiler: ManifestCompiler,
        log: @escaping @Sendable (String) -> Void
    ) {
        self.toolchain = toolchain
        self.modules = modules
        self.cache = cache
        self.compiler = compiler
        self.log = log
    }

    /// Returns the PIF of a package and all that it uses, as JSON.
    public func pif(of package: URL) async throws -> Data {
        // SwiftPM only knows one for the whole process, and an app has one build at a time.
        let usage = PackageUsage()
        ProcessStandIn.current = ProcessStandIn(home: NSHomeDirectory()) { command in
            usage.measure(command) { answer(command) }
        }
        defer {
            ProcessStandIn.current = nil
            log(usage.description)
        }

        let observability = ObservabilitySystem { [log] _, diagnostic in
            guard diagnostic.severity >= .warning else {
                if let file = PackageUsage.download(in: diagnostic.message) { log("Downloading \(file)") }
                return
            }
            // What the compiler says about other people's Package.swift is theirs to fix. Xcode hides it too.
            if diagnostic.severity == .warning, let kind = diagnostic.metadata?.packageKind, !kind.isRoot { return }
            let package = diagnostic.metadata?.packageIdentity.map { "'\($0)': " } ?? ""
            log("\(diagnostic.severity == .error ? "error" : "warning"): \(package)\(diagnostic.message)")
        }
        let scope = observability.topScope
        let package = try AbsolutePath(validating: package.path)
        let toolchain = try hostToolchain()
        let workspace = try Workspace(
            fileSystem: localFileSystem,
            location: location(package),
            customHostToolchain: toolchain,
            customManifestLoader: ManifestLoader(
                toolchain: toolchain, isManifestSandboxEnabled: false,
                cacheDir: AbsolutePath(validating: cache.path).appending("manifests")
            ),
            customRepositoryProvider: PackageRepositories(log: log)
        )
        let graph = try await workspace.loadPackageGraph(rootPath: package, observabilityScope: scope)
        guard !scope.errorsReported else { throw Failure(description: "The Swift packages can't be used.") }

        let pif = try await Self.pif(of: graph, in: package, toolchain: toolchain, scope: scope)
        guard !scope.errorsReported else { throw Failure(description: "The Swift packages can't be built.") }
        return Data(pif.utf8)
    }

    private func hostToolchain() throws -> UserToolchain {
        let modules = try AbsolutePath(validating: modules.path)
        return try UserToolchain(
            swiftSDK: .hostSwiftSDK(AbsolutePath(validating: toolchain.path)),
            customLibrariesLocation: .init(
                manifestLibraryPath: modules, manifestModulesPath: modules,
                pluginLibraryPath: modules, pluginModulesPath: modules
            )
        )
    }

    private func location(_ package: AbsolutePath) throws -> Workspace.Location {
        let shared = try AbsolutePath(validating: cache.path)
        for name in ["configuration", "security"] {
            try localFileSystem.createDirectory(shared.appending(name), recursive: true)
        }
        return .init(
            scratchDirectory: Workspace.DefaultLocations.scratchDirectory(forRootPackage: package),
            editsDirectory: Workspace.DefaultLocations.editsDirectory(forRootPackage: package),
            resolvedVersionsFile: Workspace.DefaultLocations.resolvedVersionsFile(forRootPackage: package),
            localConfigurationDirectory: Workspace.DefaultLocations.configurationDirectory(forRootPackage: package),
            sharedConfigurationDirectory: shared.appending("configuration"),
            sharedSecurityDirectory: shared.appending("security"),
            // A second copy of every package would take too much space.
            sharedCacheDirectory: nil
        )
    }

    // The same as `swift package --disable-sandbox --build-system swiftbuild dump-pif
    // --experimental-build-dylibs-as-frameworks`
    private static func pif(
        of graph: ModulesGraph, in package: AbsolutePath, toolchain: UserToolchain, scope: ObservabilityScope
    ) async throws -> String {
        let scratch = package.appending(".build")
        let build = scratch.appending("out")
        let plugins = scratch.appending("plugins")
        return try await PIFBuilder.generatePIF(
            buildParameters: BuildParameters(
                destination: .target, dataPath: build, configuration: .debug, toolchain: toolchain,
                flags: .init(), buildSystemKind: .swiftbuild, shouldCreateDylibForDynamicProducts: false
            ),
            packageGraph: graph, fileSystem: localFileSystem, observabilityScope: scope,
            preservePIFModelStructure: false,
            pluginScriptRunner: DefaultPluginScriptRunner(
                fileSystem: localFileSystem, cacheDir: plugins.appending("cache"), toolchain: toolchain,
                extraPluginSwiftCFlags: [], enableSandbox: false, verboseOutput: false
            ),
            disableSandbox: true, pluginWorkingDirectory: plugins,
            pkgConfigDirectories: [], additionalFileRules: FileRuleDescription.swiftpmFileTypes,
            addLocalRpaths: .always,
            materializeStaticArchiveProductsForRootPackages: true, createDynamicVariantsForLibraryProducts: true,
            hostBuildProductsPath: build.appending(components: "Products", "Debug"), hostTriple: toolchain.targetTriple
        ).pif
    }

    // MARK: - In place of programs

    private func answer(_ command: ProcessStandIn.Command) -> ProcessStandIn.Answer {
        do {
            return .init(status: 0, output: Array(try output(of: command).utf8))
        } catch {
            return .init(status: 1, output: Array("\(error)".utf8))
        }
    }

    private func output(of command: ProcessStandIn.Command) throws -> String {
        let arguments = Array(command.arguments.dropFirst())
        if arguments == ["-print-target-info"] { return try compiler.targetInfo() }
        if let manifest = ManifestCommand(arguments) {
            return try compiler.compile(manifest.options, manifest.output)
        }
        if arguments.contains("-fileno") {
            try LoadedManifest(library: command.arguments[0]).run(command.arguments)
            return ""
        }
        let program = URL(fileURLWithPath: command.arguments[0]).lastPathComponent
        if program == "unzip" {
            try Unzip.run(arguments)
            return ""
        }
        if program == "swiftc" {
            throw Failure(description: "This project needs a package plugin, and those can't run on an iPhone yet.")
        }
        // It also asks git about versions, where no answer is fine.
        throw Failure(description: "\(program) can't run on this device")
    }
}

/// Where the time goes until the packages are known.
final class PackageUsage: @unchecked Sendable, CustomStringConvertible {
    private let lock = NSLock()
    private let start = Date()
    private var manifests = 0
    private var compiling: TimeInterval = 0
    private var loading: TimeInterval = 0
    private var unpacking: TimeInterval = 0

    func measure<Result>(_ command: ProcessStandIn.Command, _ work: () -> Result) -> Result {
        let start = Date()
        let result = work()
        let time = Date().timeIntervalSince(start)
        lock.withLock {
            if command.arguments.contains("-package-description-version") {
                manifests += 1
                compiling += time
            } else if command.arguments.contains("-fileno") {
                loading += time
            } else if command.arguments[0].hasSuffix("unzip") {
                unpacking += time
            }
        }
        return result
    }

    /// Some of it happens at the same time, so the parts can be more than the whole.
    var description: String {
        lock.withLock {
            func seconds(_ time: TimeInterval) -> String { String(format: "%.1f s", time) }
            return "Packages: \(seconds(Date().timeIntervalSince(start))), "
                + "\(manifests) Package.swift files compiled (\(seconds(compiling))) "
                + "and run (\(seconds(loading))), libraries unpacked (\(seconds(unpacking)))"
        }
    }

    /// The library that one of SwiftPM's debug messages is about, when its download starts
    static func download(in message: String) -> String? {
        guard let match = message.wholeMatch(of: /downloading (https:\S+) to .*/) else { return nil }
        return URL(string: String(match.1))?.lastPathComponent
    }
}

/// The swiftc command that makes a program from a Package.swift.
struct ManifestCommand: Equatable {
    var options: [String]
    var output: String

    init?(_ arguments: [String]) {
        guard arguments.contains("-package-description-version") else { return nil }
        var options: [String] = []
        var output: String?
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            switch argument {
            case "-o": output = rest.popFirst()
            case "-L", "-Xlinker": rest = rest.dropFirst()
            case _ where argument.hasPrefix("-l"): break
            default: options.append(argument)
            }
        }
        guard let output else { return nil }
        self.options = options
        self.output = output
    }
}

/// A Package.swift that was built as a library: see the patch for PackageDescription.
private struct LoadedManifest: Sendable {
    private typealias Arguments = UnsafePointer<UnsafePointer<CChar>>
    private let begin: @Sendable @convention(c) (Int32, Arguments) -> Void
    private let main: @Sendable @convention(c) (Int32, Arguments) -> Int32
    private let end: @Sendable @convention(c) () -> Bool

    init(library: String) throws {
        // Never unloaded: Swift doesn't support that.
        guard let handle = dlopen(library, RTLD_NOW | RTLD_LOCAL),
              let main = dlsym(handle, "main"),
              let begin = dlsym(handle, "xtool_manifest_begin"), let end = dlsym(handle, "xtool_manifest_end")
        else {
            throw PackageLoader.Failure(description: dlerror().map { String(cString: $0) } ?? "can't load \(library)")
        }
        self.begin = unsafeBitCast(begin, to: (@Sendable @convention(c) (Int32, Arguments) -> Void).self)
        self.main = unsafeBitCast(main, to: (@Sendable @convention(c) (Int32, Arguments) -> Int32).self)
        self.end = unsafeBitCast(end, to: (@Sendable @convention(c) () -> Bool).self)
    }

    /// Writes the package as JSON to the file that the arguments name.
    func run(_ arguments: [String]) throws {
        // Code outside of functions belongs to the main actor, and Swift checks that it's there.
        let isDone = DispatchQueue.main.sync {
            let strings = arguments.compactMap { argument in strdup(argument).map { UnsafePointer($0) } }
            defer { strings.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
            return strings.withUnsafeBufferPointer { strings -> Bool in
                guard let start = strings.baseAddress else { return false }
                begin(Int32(strings.count), start)
                return main(Int32(strings.count), start) == 0 && end()
            }
        }
        guard isDone else { throw PackageLoader.Failure(description: "Package.swift didn't describe a package") }
    }
}
