import Foundation
private import XcodeProj

extension XcodeBuildGraph {
    /// Reads the native targets of an `.xcodeproj`, with build settings for `configuration`
    /// (falling back to the project's default configuration if it has no such configuration).
    init(xcodeproj url: URL, configuration requestedConfiguration: String) throws {
        let url = url.standardizedFileURL
        let name = url.deletingPathExtension().lastPathComponent
        let pbxproj = try Self.loadPBXProj(url, name: name)
        guard let root = try pbxproj.rootProject() else {
            throw XcodeBuildGraphError("\(url.lastPathComponent) has no root project object.")
        }

        let projectDir = url.deletingLastPathComponent()
        let sourceRoot = root.projectDirPath.isEmpty
            ? projectDir
            : URL(fileURLWithPath: root.projectDirPath, relativeTo: projectDir).standardizedFileURL

        let configurations = root.buildConfigurationList?.buildConfigurations ?? []
        let configuration = configurations.contains { $0.name == requestedConfiguration }
            ? requestedConfiguration
            : root.buildConfigurationList?.defaultConfigurationName ?? configurations.first?.name ?? requestedConfiguration

        self.init(name: name, url: url, configuration: configuration)
        if case .string(let check)? = root.attributes["LastUpgradeCheck"] {
            xcodeVersion = Self.xcodeVersion(fromUpgradeCheck: check)
        }

        let projectLevels = try Self.settingLevels(
            root.buildConfigurationList,
            configuration: configuration,
            sourceRoot: sourceRoot
        )

        let localPackages = root.localPackages.map {
            SwiftPackage(location: .local(projectDir.appendingPathComponent($0.relativePath).standardizedFileURL))
        }
        let remotePackages = root.remotePackages.compactMap { package -> SwiftPackage? in
            guard let repositoryURL = package.repositoryURL else { return nil }
            let requirement = package.versionRequirement.map(Self.requirement(from:)) ?? .branch("main")
            return SwiftPackage(location: .remote(url: repositoryURL, requirement: requirement))
        }
        packages = localPackages + remotePackages

        for target in root.targets {
            guard let native = target as? PBXNativeTarget else { continue }
            var result = try readTarget(
                native,
                projectLevels: projectLevels,
                sourceRoot: sourceRoot,
                localPackages: localPackages
            )
            result.projectURL = url
            targets.append(result)
        }

        // Xcode's project header map holds every header the project refers to.
        shareHeaders(pbxproj.fileReferences.compactMap { reference -> URL? in
            guard let path = try? reference.fullPath(sourceRoot: sourceRoot.path) else { return nil }
            let url = URL(fileURLWithPath: path).standardizedFileURL
            return SourceFileKind.of(url) == .header ? url : nil
        })

        let resolved = url.appendingPathComponent("project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
        if FileManager.default.fileExists(atPath: resolved.path) {
            packageResolved = resolved
        }

        schemes = Self.readSchemes(in: [
            url.appendingPathComponent("xcshareddata/xcschemes"),
        ] + Self.userSchemeDirectories(in: url))
    }

    private static func loadPBXProj(_ url: URL, name: String) throws -> PBXProj {
        let pbxprojURL = url.appendingPathComponent("project.pbxproj")
        let xcprojURL = url.appendingPathComponent("project.xcproj")
        do {
            if FileManager.default.fileExists(atPath: pbxprojURL.path) {
                return try PBXProj(data: Data(contentsOf: pbxprojURL))
            } else if FileManager.default.fileExists(atPath: xcprojURL.path) {
                return try PBXProj(xcprojData: Data(contentsOf: xcprojURL), projectName: name)
            }
        } catch {
            throw XcodeBuildGraphError("Could not read \(url.lastPathComponent): \(error)")
        }
        throw XcodeBuildGraphError("\(url.lastPathComponent) has no project.pbxproj.")
    }

    // swiftlint:disable:next cyclomatic_complexity
    private mutating func readTarget(
        _ target: PBXNativeTarget,
        projectLevels: [[String: String]],
        sourceRoot: URL,
        localPackages: [SwiftPackage]
    ) throws -> Target {
        let targetLevels = try Self.settingLevels(
            target.buildConfigurationList,
            configuration: configuration,
            sourceRoot: sourceRoot
        )
        var result = Target(
            name: target.name,
            kind: Self.kind(of: target.productType),
            sourceRoot: sourceRoot,
            settings: XCConfig.merge(projectLevels + targetLevels, configuration: configuration)
        )

        func path(of element: PBXFileElement?) -> URL? {
            guard let element, let path = try? element.fullPath(sourceRoot: sourceRoot.path) else { return nil }
            return URL(fileURLWithPath: path).standardizedFileURL
        }

        var compiled = false
        for phase in target.buildPhases {
            switch phase {
            case let sources as PBXSourcesBuildPhase:
                compiled = true
                for file in sources.files ?? [] {
                    guard let url = path(of: file.file) else { continue }
                    result.sources.append(url)
                    if case .string(let flags)? = file.settings?["COMPILER_FLAGS"], !flags.isEmpty {
                        result.compilerFlags[url] = flags
                    }
                }
            case let resources as PBXResourcesBuildPhase:
                for file in resources.files ?? [] {
                    guard let element = file.file else { continue }
                    if let variant = element as? PBXVariantGroup {
                        // Localized files: each child is e.g. fr.lproj/Main.strings.
                        for child in variant.children {
                            guard let url = path(of: child) else { continue }
                            result.resources.append(Resource(
                                source: url,
                                destination: SourceFileKind.bundleDestination(
                                    forRelativePath: SourceFileKind.relativePath(of: url, in: sourceRoot)
                                )
                            ))
                        }
                    } else if let url = path(of: element) {
                        result.resources.append(Resource(source: url, destination: url.lastPathComponent))
                    }
                }
            case let frameworks as PBXFrameworksBuildPhase:
                for file in frameworks.files ?? [] {
                    guard let reference = file.file as? PBXFileReference,
                          reference.sourceTree == .sdkRoot,
                          let path = reference.path ?? reference.name,
                          path.hasSuffix(".framework")
                    else { continue }
                    result.linkedFrameworks.append(
                        URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                    )
                }
            case let script as PBXShellScriptBuildPhase:
                result.scriptPhases.append(ScriptPhase(
                    name: script.name ?? "Run Script",
                    script: script.shellScript ?? "",
                    shellPath: script.shellPath.flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/sh",
                    inputPaths: script.inputPaths,
                    outputPaths: script.outputPaths,
                    inputFileListPaths: script.inputFileListPaths ?? [],
                    outputFileListPaths: script.outputFileListPaths ?? [],
                    alwaysOutOfDate: script.alwaysOutOfDate,
                    runOnlyForDeploymentPostprocessing: script.runOnlyForDeploymentPostprocessing,
                    showEnvVarsInLog: script.showEnvVarsInLog,
                    stage: compiled ? .afterCompile : .beforeCompile
                ))
            default:
                break
            }
        }

        for group in target.fileSystemSynchronizedGroups ?? [] {
            guard let directory = path(of: group) else { continue }
            readSynchronizedGroup(group, at: directory, into: &result, target: target)
        }

        for dependency in target.dependencies {
            if let dependent = dependency.target {
                result.dependencies.append(dependent.name)
            } else if let name = dependency.name {
                result.dependencies.append(name)
            }
        }

        for product in target.packageProductDependencies ?? [] {
            let package: String? = if let remote = product.package, let repositoryURL = remote.repositoryURL {
                SwiftPackage.identity(for: .remote(url: repositoryURL, requirement: .branch("")))
            } else {
                Self.localPackage(vending: product.productName, among: localPackages)?.identity
            }
            result.packageProducts.append(PackageProduct(name: product.productName, package: package))
        }

        return result
    }

    /// Adds the files of an Xcode 16 synchronized folder to a target, minus the files the
    /// folder excludes from that target.
    private func readSynchronizedGroup(
        _ group: PBXFileSystemSynchronizedRootGroup,
        at directory: URL,
        into result: inout Target,
        target: PBXNativeTarget
    ) {
        var excluded: Set<String> = []
        var compilerFlags: [String: String] = [:]
        for exception in group.exceptions ?? [] {
            guard let exception = exception as? PBXFileSystemSynchronizedBuildFileExceptionSet,
                  exception.target === target
            else { continue }
            excluded.formUnion(exception.membershipExceptions ?? [])
            compilerFlags.merge(exception.additionalCompilerFlagsByRelativePath ?? [:], uniquingKeysWith: { $1 })
        }
        let infoPlist = result.settings["INFOPLIST_FILE"].map {
            $0.replacingOccurrences(of: "$(SRCROOT)/", with: "")
                .replacingOccurrences(of: "${SRCROOT}/", with: "")
        }

        for file in SourceFileKind.enumerate(directory, includeFolders: Set(group.explicitFolders ?? [])) {
            let relative = SourceFileKind.relativePath(of: file, in: directory)
            if excluded.contains(relative) || excluded.contains(where: { relative.hasPrefix($0 + "/") }) {
                continue
            }
            if let infoPlist, SourceFileKind.relativePath(of: file, in: result.sourceRoot) == infoPlist {
                continue
            }
            switch SourceFileKind.of(file) {
            case .source:
                result.sources.append(file)
                if let flags = compilerFlags[relative], !flags.isEmpty {
                    result.compilerFlags[file] = flags
                }
            case .resource:
                result.resources.append(Resource(
                    source: file,
                    destination: SourceFileKind.bundleDestination(forRelativePath: relative)
                ))
            case .header:
                result.headers.append(file)
            case .none:
                break
            }
        }
    }

    /// The xcconfig and explicit settings of a configuration list, lowest level first.
    private static func settingLevels(
        _ list: XCConfigurationList?,
        configuration: String,
        sourceRoot: URL
    ) throws -> [[String: String]] {
        guard let list else { return [] }
        guard let config = list.buildConfigurations.first(where: { $0.name == configuration })
            ?? list.buildConfigurations.first(where: { $0.name == list.defaultConfigurationName })
        else { return [] }

        var levels: [[String: String]] = []
        if let base = config.baseConfiguration,
           let path = try? base.fullPath(sourceRoot: sourceRoot.path) {
            levels.append(try XCConfig.read(URL(fileURLWithPath: path), configuration: configuration))
        } else if let anchor = config.baseConfigurationAnchor,
                  let relative = config.baseConfigurationReferenceRelativePath,
                  let anchorPath = try? anchor.fullPath(sourceRoot: sourceRoot.path) {
            let path = URL(fileURLWithPath: anchorPath).appendingPathComponent(relative)
            levels.append(try XCConfig.read(path, configuration: configuration))
        }
        levels.append(config.buildSettings.mapValues(\.description))
        return levels
    }

    private static func kind(of productType: PBXProductType?) -> Target.Kind {
        switch productType {
        case .application?, .onDemandInstallCapableApplication?, .messagesApplication?:
            .application
        case .appExtension?, .extensionKitExtension?, .messagesExtension?, .stickerPack?,
             .intentsServiceExtension?:
            .appExtension
        case .framework?, .dynamicLibrary?:
            .framework
        case .staticFramework?, .staticLibrary?:
            .staticLibrary
        case let other?:
            .other(other.rawValue)
        case nil:
            .other("unknown")
        }
    }

    private static func requirement(
        from requirement: XCRemoteSwiftPackageReference.VersionRequirement
    ) -> SwiftPackage.Requirement {
        switch requirement {
        case .upToNextMajorVersion(let version): .upToNextMajor(version)
        case .upToNextMinorVersion(let version): .upToNextMinor(version)
        case .range(let from, let to): .range(from: from, to: to)
        case .exact(let version): .exact(version)
        case .branch(let branch): .branch(branch)
        case .revision(let revision): .revision(revision)
        }
    }

    /// Xcode's project file doesn't say which local package vends a product, so look for
    /// the product name in each local package's manifest.
    static func localPackage(vending product: String, among packages: [SwiftPackage]) -> SwiftPackage? {
        let candidates = packages.filter { package in
            guard case .local(let url) = package.location,
                  let manifest = try? String(contentsOf: url.appendingPathComponent("Package.swift"), encoding: .utf8)
            else { return false }
            return manifest.contains("\"\(product)\"")
        }
        return candidates.first ?? packages.first { if case .local = $0.location { true } else { false } }
    }

    private static func userSchemeDirectories(in project: URL) -> [URL] {
        let userData = project.appendingPathComponent("xcuserdata")
        let users = (try? FileManager.default.contentsOfDirectory(at: userData, includingPropertiesForKeys: nil)) ?? []
        return users.map { $0.appendingPathComponent("xcschemes") }
    }
}
