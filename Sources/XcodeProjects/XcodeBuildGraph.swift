import Foundation

/// A build-oriented view of an Xcode project: what xtool needs to build its targets without
/// Xcode, with build settings already merged for one build configuration.
///
/// It can be read from an `.xcodeproj`, an `.xcworkspace` (its projects are merged) or an
/// XcodeGen `project.yml`. Build settings are merged across levels (project, xcconfig files,
/// target) with `$(inherited)` resolved, but references to other settings such as
/// `$(PRODUCT_NAME)` are left for the consumer to expand.
public struct XcodeBuildGraph: Sendable {
    /// The project's name, e.g. `MyApp` for `MyApp.xcodeproj`.
    public var name: String
    /// Where the project file lives (the `.xcodeproj`, `.xcworkspace` or `project.yml`).
    public var url: URL
    /// The build configuration whose settings were taken, e.g. `Debug`.
    public var configuration: String
    public var targets: [Target]
    public var packages: [SwiftPackage]
    public var schemes: [Scheme]
    /// A `Package.resolved` pinning the versions of `packages`, if the project has one.
    public var packageResolved: URL?
    /// Things in the project that xtool doesn't support, worth telling the user about.
    public var warnings: [String]
    /// The Xcode version the project was last saved with (`LastUpgradeCheck`) or asks for
    /// (XcodeGen's `options.xcodeVersion`), e.g. "26.3".
    public var xcodeVersion: String?

    public init(
        name: String,
        url: URL,
        configuration: String,
        targets: [Target] = [],
        packages: [SwiftPackage] = [],
        schemes: [Scheme] = [],
        packageResolved: URL? = nil,
        warnings: [String] = []
    ) {
        self.name = name
        self.url = url
        self.configuration = configuration
        self.targets = targets
        self.packages = packages
        self.schemes = schemes
        self.packageResolved = packageResolved
        self.warnings = warnings
    }

    public func target(named name: String) -> Target? {
        targets.first { $0.name == name }
    }

    /// Gives every target the headers of all targets (plus `extra`): the project's headers,
    /// which Xcode's project header map holds.
    mutating func shareHeaders(_ extra: [URL] = []) {
        let headers = Set(extra + targets.flatMap(\.headers)).sorted { $0.path < $1.path }
        for index in targets.indices { targets[index].headers = headers }
    }

    public struct Target: Sendable {
        public enum Kind: Sendable, Hashable {
            case application
            case appExtension
            case framework
            case staticLibrary
            case other(String)
        }

        public var name: String
        public var kind: Kind
        /// The directory that `$(SRCROOT)` refers to for this target.
        public var sourceRoot: URL
        /// Merged build settings; values may still refer to other settings.
        public var settings: [String: String]
        /// Files compiled into the target (Swift, C, Objective-C, ...).
        public var sources: [URL]
        /// Extra compiler flags of single source files (Xcode's per-file "Compiler Flags",
        /// e.g. `-fno-objc-arc`), keyed by the file's standardized URL.
        public var compilerFlags: [URL: String]
        /// The C-family headers of the target's project: what Xcode's project header map
        /// holds, so `#import "Foo.h"` finds `Foo.h` wherever it is in the project.
        public var headers: [URL]
        public var resources: [Resource]
        /// Names of targets in the same project this target depends on (including
        /// extensions it embeds).
        public var dependencies: [String]
        public var packageProducts: [PackageProduct]
        /// SDK frameworks linked explicitly, e.g. `WidgetKit`.
        public var linkedFrameworks: [String]
        /// Info.plist keys given inline (XcodeGen's `info.properties`), merged over the file
        /// at `INFOPLIST_FILE`.
        public var infoPlist: [String: any Sendable]?
        /// Entitlements given inline (XcodeGen's `entitlements.properties`).
        public var entitlements: [String: any Sendable]?
        /// Run Script build phases, in build order.
        public var scriptPhases: [ScriptPhase]
        /// The file that defines the target: an `.xcodeproj`, or an XcodeGen spec.
        public var projectURL: URL?

        public init(
            name: String,
            kind: Kind,
            sourceRoot: URL,
            settings: [String: String] = [:],
            sources: [URL] = [],
            compilerFlags: [URL: String] = [:],
            headers: [URL] = [],
            resources: [Resource] = [],
            dependencies: [String] = [],
            packageProducts: [PackageProduct] = [],
            linkedFrameworks: [String] = [],
            infoPlist: [String: any Sendable]? = nil,
            entitlements: [String: any Sendable]? = nil,
            scriptPhases: [ScriptPhase] = []
        ) {
            self.name = name
            self.kind = kind
            self.sourceRoot = sourceRoot
            self.settings = settings
            self.sources = sources
            self.compilerFlags = compilerFlags
            self.headers = headers
            self.resources = resources
            self.dependencies = dependencies
            self.packageProducts = packageProducts
            self.linkedFrameworks = linkedFrameworks
            self.infoPlist = infoPlist
            self.entitlements = entitlements
            self.scriptPhases = scriptPhases
        }
    }

    /// A Run Script build phase (or an XcodeGen pre/post build script).
    public struct ScriptPhase: Sendable, Hashable {
        /// When the script runs relative to the rest of the target's build.
        public enum Stage: Sendable, Hashable {
            /// Placed before Compile Sources: runs before the target's code is compiled.
            case beforeCompile
            /// Placed after Compile Sources: runs once the product is built, before signing.
            case afterCompile
        }

        public var name: String
        public var script: String
        /// The interpreter, `/bin/sh` by default.
        public var shellPath: String
        /// Paths may refer to build settings, e.g. `$(SRCROOT)/Config.json`.
        public var inputPaths: [String]
        public var outputPaths: [String]
        /// `.xcfilelist` files listing more inputs and outputs, one per line.
        public var inputFileListPaths: [String]
        public var outputFileListPaths: [String]
        /// Run on every build ("Based on dependency analysis" unchecked).
        public var alwaysOutOfDate: Bool
        /// "For install builds only": only runs when `DEPLOYMENT_POSTPROCESSING` is `YES`.
        public var runOnlyForDeploymentPostprocessing: Bool
        public var showEnvVarsInLog: Bool
        public var stage: Stage

        public init(
            name: String,
            script: String,
            shellPath: String = "/bin/sh",
            inputPaths: [String] = [],
            outputPaths: [String] = [],
            inputFileListPaths: [String] = [],
            outputFileListPaths: [String] = [],
            alwaysOutOfDate: Bool = false,
            runOnlyForDeploymentPostprocessing: Bool = false,
            showEnvVarsInLog: Bool = true,
            stage: Stage
        ) {
            self.name = name
            self.script = script
            self.shellPath = shellPath
            self.inputPaths = inputPaths
            self.outputPaths = outputPaths
            self.inputFileListPaths = inputFileListPaths
            self.outputFileListPaths = outputFileListPaths
            self.alwaysOutOfDate = alwaysOutOfDate
            self.runOnlyForDeploymentPostprocessing = runOnlyForDeploymentPostprocessing
            self.showEnvVarsInLog = showEnvVarsInLog
            self.stage = stage
        }
    }

    /// A file or folder copied into the product's bundle.
    public struct Resource: Sendable, Hashable {
        public var source: URL
        /// Path inside the bundle, e.g. `Assets.xcassets` or `fr.lproj/Main.strings`.
        public var destination: String

        public init(source: URL, destination: String) {
            self.source = source
            self.destination = destination
        }
    }

    public struct PackageProduct: Sendable, Hashable {
        public var name: String
        /// `SwiftPackage.identity` of the package that vends it, when known.
        public var package: String?

        public init(name: String, package: String?) {
            self.name = name
            self.package = package
        }
    }

    public struct SwiftPackage: Sendable, Hashable {
        public enum Location: Sendable, Hashable {
            case local(URL)
            case remote(url: String, requirement: Requirement)
        }

        public enum Requirement: Sendable, Hashable {
            case upToNextMajor(String)
            case upToNextMinor(String)
            case exact(String)
            case range(from: String, to: String)
            case branch(String)
            case revision(String)
        }

        public var location: Location

        public init(location: Location) {
            self.location = location
        }

        /// SwiftPM's identity for the package: the last path component of its location,
        /// lowercased and without a `.git` suffix.
        public var identity: String {
            Self.identity(for: location)
        }

        public static func identity(for location: Location) -> String {
            let last: String
            switch location {
            case .local(let url):
                last = url.standardizedFileURL.lastPathComponent
            case .remote(let url, _):
                let trimmed = url.hasSuffix("/") ? String(url.dropLast()) : url
                last = trimmed.split(separator: "/").last.map(String.init) ?? trimmed
            }
            let name = last.hasSuffix(".git") ? String(last.dropLast(4)) : last
            return name.lowercased()
        }
    }

    public struct Scheme: Sendable, Hashable {
        public var name: String
        /// The target the scheme runs, if any.
        public var runTarget: String?
        /// Targets the scheme builds for running.
        public var buildTargets: [String]

        public init(name: String, runTarget: String?, buildTargets: [String]) {
            self.name = name
            self.runTarget = runTarget
            self.buildTargets = buildTargets
        }
    }
}

extension XcodeBuildGraph {
    /// Reads the project at `url`, which may be an `.xcodeproj`, an `.xcworkspace` or an
    /// XcodeGen spec (`project.yml`).
    public init(contentsOf url: URL, configuration: String) throws {
        switch url.pathExtension {
        case "xcodeproj":
            try self.init(xcodeproj: url, configuration: configuration)
        case "xcworkspace":
            try self.init(workspace: url, configuration: configuration)
        case "yml", "yaml", "json":
            try self.init(xcodeGenSpec: url, configuration: configuration)
        default:
            throw XcodeBuildGraphError("""
            \(url.lastPathComponent) is not an Xcode project. Expected an .xcodeproj, \
            an .xcworkspace or an XcodeGen project.yml.
            """)
        }
    }

    /// Reads every project in a workspace and merges them.
    init(workspace url: URL, configuration: String) throws {
        let workspace = try XcodeWorkspace(url: url)
        let container = url.deletingLastPathComponent()
        var projects: [URL] = []
        func visit(_ elements: [XcodeWorkspace.Element], base: URL) {
            for element in elements {
                let location = element.location
                let resolved: URL = switch location.base {
                case .absolute: URL(fileURLWithPath: location.path)
                case .group: base.appendingPathComponent(location.path)
                default: container.appendingPathComponent(location.path)
                }
                switch element {
                case .file:
                    if resolved.pathExtension == "xcodeproj" { projects.append(resolved) }
                case .group(let group), .fileSystemSynchronizedGroup(let group):
                    visit(group.children, base: resolved)
                }
            }
        }
        visit(workspace.children, base: container)
        guard !projects.isEmpty else {
            throw XcodeBuildGraphError("The workspace \(url.lastPathComponent) doesn't contain any .xcodeproj.")
        }

        self.init(name: url.deletingPathExtension().lastPathComponent, url: url, configuration: configuration)
        var seenPackages: Set<SwiftPackage> = []
        for projectURL in projects {
            // Projects that only hold dependencies (e.g. Pods) may be missing until installed.
            guard FileManager.default.fileExists(atPath: projectURL.path) else {
                warnings.append("The workspace refers to \(projectURL.lastPathComponent), which doesn't exist.")
                continue
            }
            let project = try XcodeBuildGraph(xcodeproj: projectURL, configuration: configuration)
            targets += project.targets
            schemes += project.schemes
            for package in project.packages where seenPackages.insert(package).inserted {
                packages.append(package)
            }
            warnings += project.warnings
            packageResolved = packageResolved ?? project.packageResolved
            xcodeVersion = xcodeVersion ?? project.xcodeVersion
        }
        let resolved = url.appendingPathComponent("xcshareddata/swiftpm/Package.resolved")
        if FileManager.default.fileExists(atPath: resolved.path) {
            packageResolved = resolved
        }
        schemes = Self.readSchemes(in: [url.appendingPathComponent("xcshareddata/xcschemes")]) + schemes
    }
}

public struct XcodeBuildGraphError: Error, CustomStringConvertible, Sendable {
    public var description: String

    public init(_ description: String) {
        self.description = description
    }
}

extension XcodeBuildGraph {
    /// "26.3" for Xcode's `LastUpgradeCheck = 2630`; a dotted version is returned as is.
    public static func xcodeVersion(fromUpgradeCheck value: String) -> String? {
        let value = value.trimmingCharacters(in: .whitespaces)
        if value.contains(".") { return value }
        guard value.count >= 3, value.allSatisfy(\.isNumber) else { return nil }
        let major = Int(value.dropLast(2)) ?? 0
        let minor = Int(String(value.dropLast().suffix(1))) ?? 0
        let patch = Int(String(value.suffix(1))) ?? 0
        return patch == 0 ? "\(major).\(minor)" : "\(major).\(minor).\(patch)"
    }
}
