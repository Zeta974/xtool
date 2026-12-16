import Foundation
import Yams

/// Reads XcodeGen specs (`project.yml`), so projects that don't commit their `.xcodeproj`
/// build without running XcodeGen first. See
/// https://github.com/yonaskolb/XcodeGen/blob/master/Docs/ProjectSpec.md
///
/// The common parts of the spec are supported: options, settings (with groups and per-config
/// values), config files, packages, targets with sources, dependencies, info and entitlements,
/// target templates and includes.
extension XcodeBuildGraph {
    init(xcodeGenSpec url: URL, configuration requestedConfiguration: String) throws {
        let url = url.standardizedFileURL
        let spec = try XcodeGenSpec.load(url)
        let sourceRoot = url.deletingLastPathComponent()
        let name = spec["name"] as? String ?? sourceRoot.lastPathComponent

        let configs = (spec["configs"] as? [String: Any])?.mapValues { "\($0)".lowercased() }
            ?? ["Debug": "debug", "Release": "release"]
        let configuration = configs.keys.contains(requestedConfiguration)
            ? requestedConfiguration
            : configs.keys.first { $0.lowercased() == requestedConfiguration.lowercased() }
                ?? configs.keys.min() ?? requestedConfiguration
        let isDebug = configs[configuration] == "debug"

        self.init(name: name, url: url, configuration: configuration)

        let reader = XcodeGenSpec(
            spec: spec,
            sourceRoot: sourceRoot,
            configuration: configuration,
            isDebug: isDebug
        )

        var packagesByName: [String: SwiftPackage] = [:]
        for (packageName, value) in (spec["packages"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard let value = value as? [String: Any],
                  let package = reader.package(value) else {
                warnings.append("Skipping package '\(packageName)': it has no url, github or path.")
                continue
            }
            packagesByName[packageName] = package
            packages.append(package)
        }

        let projectLevels = try reader.projectSettingLevels()
        let options = spec["options"] as? [String: Any] ?? [:]
        xcodeVersion = options["xcodeVersion"].flatMap { Self.xcodeVersion(fromUpgradeCheck: "\($0)") }
        let templates = spec["targetTemplates"] as? [String: Any] ?? [:]

        for (targetName, value) in (spec["targets"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard var targetSpec = value as? [String: Any] else { continue }
            for templateName in targetSpec["templates"] as? [String] ?? [] {
                guard let template = templates[templateName] as? [String: Any] else {
                    warnings.append("Target '\(targetName)' uses the unknown template '\(templateName)'.")
                    continue
                }
                targetSpec = XcodeGenSpec.merge(template, targetSpec)
            }
            if let platform = targetSpec["platform"] as? String, platform != "iOS", platform != "auto" {
                continue
            }
            if targetSpec["platform"] is [Any] {
                warnings.append("Target '\(targetName)' is multi-platform; only its iOS variant is built.")
            }
            var target = try reader.target(
                named: targetName,
                spec: targetSpec,
                options: options,
                projectLevels: projectLevels,
                packages: packagesByName,
                warnings: &warnings
            )
            if target.kind == .other("unknown") { continue }
            target.projectURL = url
            targets.append(target)
        }

        // XcodeGen adds every header under the targets' source paths to the project, so
        // Xcode's project header map holds all of them.
        shareHeaders()

        let resolved = sourceRoot.appendingPathComponent(
            "\(name).xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
        )
        if FileManager.default.fileExists(atPath: resolved.path) {
            packageResolved = resolved
        }

        // Targets with `scheme: {}` get a scheme of the same name that runs them.
        schemes = targets.compactMap { target in
            guard let spec = (spec["targets"] as? [String: Any])?[target.name] as? [String: Any],
                  spec["scheme"] != nil
            else { return nil }
            return Scheme(name: target.name, runTarget: target.name, buildTargets: [target.name] + target.dependencies)
        }
        for (schemeName, value) in spec["schemes"] as? [String: Any] ?? [:] {
            let build = ((value as? [String: Any])?["build"] as? [String: Any])?["targets"] as? [String: Any] ?? [:]
            let runTarget = build.keys.sorted().first { name in targets.contains { $0.name == name && $0.kind == .application } }
            schemes.append(Scheme(name: schemeName, runTarget: runTarget, buildTargets: build.keys.sorted()))
        }
    }
}

struct XcodeGenSpec {
    var spec: [String: Any]
    var sourceRoot: URL
    var configuration: String
    var isDebug: Bool

    static func load(_ url: URL, visiting: Set<URL> = []) throws -> [String: Any] {
        guard !visiting.contains(url) else { return [:] }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw XcodeBuildGraphError("Could not read \(url.path): \(error)")
        }
        let object: Any?
        if url.pathExtension == "json" {
            object = try JSONSerialization.jsonObject(with: data)
        } else {
            object = try Yams.load(yaml: String(decoding: data, as: UTF8.self))
        }
        guard var spec = object as? [String: Any] else {
            throw XcodeBuildGraphError("\(url.lastPathComponent) is not an XcodeGen spec: expected a dictionary.")
        }

        let includes: [Any] = switch spec["include"] {
        case let list as [Any]: list
        case let single?: [single]
        case nil: []
        }
        var merged: [String: Any] = [:]
        for include in includes {
            let path = (include as? [String: Any])?["path"] as? String ?? include as? String
            guard let path else { continue }
            let includeURL = URL(fileURLWithPath: path, relativeTo: url.deletingLastPathComponent()).standardizedFileURL
            merged = merge(merged, try load(includeURL, visiting: visiting.union([url])))
        }
        spec["include"] = nil
        return merge(merged, spec)
    }

    /// Deep-merges `overrides` into `base`, as XcodeGen does for includes and templates.
    static func merge(_ base: [String: Any], _ overrides: [String: Any]) -> [String: Any] {
        var result = base
        for (key, value) in overrides {
            if let dict = value as? [String: Any], let existing = result[key] as? [String: Any] {
                result[key] = merge(existing, dict)
            } else {
                result[key] = value
            }
        }
        return result
    }

    func package(_ value: [String: Any]) -> XcodeBuildGraph.SwiftPackage? {
        if let path = value["path"] as? String {
            return .init(location: .local(sourceRoot.appendingPathComponent(path).standardizedFileURL))
        }
        let url: String
        if let explicit = value["url"] as? String {
            url = explicit
        } else if let github = value["github"] as? String {
            url = "https://github.com/\(github)"
        } else {
            return nil
        }
        func string(_ key: String) -> String? { value[key].map { "\($0)" } }
        let requirement: XcodeBuildGraph.SwiftPackage.Requirement =
            if let version = string("from") ?? string("majorVersion") { .upToNextMajor(version) }
            else if let version = string("minorVersion") { .upToNextMinor(version) }
            else if let version = string("exactVersion") ?? string("version") { .exact(version) }
            else if let from = string("minVersion"), let to = string("maxVersion") { .range(from: from, to: to) }
            else if let branch = string("branch") { .branch(branch) }
            else if let revision = string("revision") { .revision(revision) }
            else { .branch("main") }
        return .init(location: .remote(url: url, requirement: requirement))
    }

    /// Settings in XcodeGen's `settings:` shape: either a flat dictionary or
    /// `base`/`configs`/`groups`.
    func settings(_ value: Any?) -> [String: String] {
        guard let dict = value as? [String: Any] else { return [:] }
        let structured = dict.keys.contains { ["base", "configs", "groups"].contains($0) }
        guard structured else { return dict.mapValues(Self.settingString) }

        var result: [String: String] = [:]
        let groups = spec["settingGroups"] as? [String: Any] ?? [:]
        for group in dict["groups"] as? [String] ?? [] {
            result.merge(settings(groups[group]), uniquingKeysWith: { $1 })
        }
        // Flat settings mixed in by a template or include count as base settings.
        let flat = dict.filter { !["base", "configs", "groups"].contains($0.key) && !($0.value is [String: Any]) }
        result.merge(flat.mapValues(Self.settingString), uniquingKeysWith: { $1 })
        result.merge((dict["base"] as? [String: Any] ?? [:]).mapValues(Self.settingString), uniquingKeysWith: { $1 })
        let configs = dict["configs"] as? [String: Any] ?? [:]
        let match = configs.first { $0.key == configuration }
            ?? configs.first { $0.key.lowercased() == (isDebug ? "debug" : "release") }
        if let match {
            result.merge(settings(match.value), uniquingKeysWith: { $1 })
        }
        return result
    }

    static func settingString(_ value: Any) -> String {
        switch value {
        case let bool as Bool: bool ? "YES" : "NO"
        case let list as [Any]: list.map { "\($0)" }.joined(separator: " ")
        default: "\(value)"
        }
    }

    private func configFile(_ value: Any?) throws -> [String: String] {
        guard let files = value as? [String: Any] else { return [:] }
        let path = files[configuration] as? String
            ?? files.first { $0.key.lowercased() == (isDebug ? "debug" : "release") }?.value as? String
        guard let path else { return [:] }
        return try XCConfig.read(sourceRoot.appendingPathComponent(path), configuration: configuration)
    }

    func projectSettingLevels() throws -> [[String: String]] {
        let options = spec["options"] as? [String: Any] ?? [:]
        var defaults: [String: String] = [
            "SDKROOT": "iphoneos",
            "ALWAYS_SEARCH_USER_PATHS": "NO",
            "SWIFT_VERSION": "5.0",
        ]
        if isDebug {
            defaults["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "DEBUG"
            defaults["SWIFT_OPTIMIZATION_LEVEL"] = "-Onone"
        }
        defaults.merge(Self.clangPresets(options: options, isDebug: isDebug), uniquingKeysWith: { $1 })
        if let target = (options["deploymentTarget"] as? [String: Any])?["iOS"] {
            defaults["IPHONEOS_DEPLOYMENT_TARGET"] = "\(target)"
        }
        if let language = options["developmentLanguage"] as? String {
            defaults["DEVELOPMENT_LANGUAGE"] = language
        }
        return [defaults, try configFile(spec["configFiles"]), settings(spec["settings"])]
    }

    /// XcodeGen's project setting presets (Xcode's project template) for C and Objective-C.
    static func clangPresets(options: [String: Any], isDebug: Bool) -> [String: String] {
        let presets = options["settingPresets"] as? String ?? "all"
        guard presets == "all" || presets == "project" else { return [:] }
        var result = [
            "CLANG_CXX_LANGUAGE_STANDARD": "gnu++14",
            "CLANG_CXX_LIBRARY": "libc++",
            "CLANG_ENABLE_MODULES": "YES",
            "CLANG_ENABLE_OBJC_ARC": "YES",
            "CLANG_ENABLE_OBJC_WEAK": "YES",
            "ENABLE_STRICT_OBJC_MSGSEND": "YES",
            "GCC_C_LANGUAGE_STANDARD": "gnu11",
            "GCC_NO_COMMON_BLOCKS": "YES",
        ]
        if isDebug {
            result["GCC_OPTIMIZATION_LEVEL"] = "0"
            result["GCC_PREPROCESSOR_DEFINITIONS"] = "DEBUG=1"
        } else {
            result["ENABLE_NS_ASSERTIONS"] = "NO"
        }
        return result
    }

    // swiftlint:disable:next cyclomatic_complexity
    func target(
        named name: String,
        spec target: [String: Any],
        options: [String: Any],
        projectLevels: [[String: String]],
        packages: [String: XcodeBuildGraph.SwiftPackage],
        warnings: inout [String]
    ) throws -> XcodeBuildGraph.Target {
        let type = target["type"] as? String ?? ""
        let kind: XcodeBuildGraph.Target.Kind = switch type {
        case "application", "application.on-demand-install-capable", "application.messages": .application
        case "app-extension", "extensionkit-extension", "app-extension.messages",
             "app-extension.intents-service", "app-extension.messages-sticker-pack": .appExtension
        case "framework", "library.dynamic": .framework
        case "framework.static", "library.static": .staticLibrary
        case "": .other("unknown")
        default: .other(type)
        }

        var defaults: [String: String] = [:]
        if let prefix = options["bundleIdPrefix"] as? String {
            defaults["PRODUCT_BUNDLE_IDENTIFIER"] = "\(prefix).\(name)"
        }
        if kind == .application {
            defaults["ASSETCATALOG_COMPILER_APPICON_NAME"] = "AppIcon"
        }
        if let deploymentTarget = target["deploymentTarget"] {
            defaults["IPHONEOS_DEPLOYMENT_TARGET"] = (deploymentTarget as? [String: Any])?["iOS"].map { "\($0)" }
                ?? "\(deploymentTarget)"
        }
        let info = target["info"] as? [String: Any]
        let entitlements = target["entitlements"] as? [String: Any]
        if let path = info?["path"] as? String { defaults["INFOPLIST_FILE"] = path }
        if let path = entitlements?["path"] as? String { defaults["CODE_SIGN_ENTITLEMENTS"] = path }

        var result = XcodeBuildGraph.Target(
            name: name,
            kind: kind,
            sourceRoot: sourceRoot,
            settings: XCConfig.merge(
                projectLevels + [defaults, try configFile(target["configFiles"]), settings(target["settings"])],
                configuration: configuration
            )
        )

        let sources: [Any] = switch target["sources"] {
        case let list as [Any]: list
        case let single?: [single]
        case nil: []
        }
        let generatedFiles = Set([info?["path"], entitlements?["path"]].compactMap { $0 as? String }.map {
            sourceRoot.appendingPathComponent($0).standardizedFileURL.path
        })
        for source in sources {
            addSources(source, to: &result, skipping: generatedFiles, warnings: &warnings)
        }

        for dependency in target["dependencies"] as? [[String: Any]] ?? [] {
            if let dependent = dependency["target"] as? String {
                result.dependencies.append(dependent)
            } else if let packageName = dependency["package"] as? String {
                let products = (dependency["products"] as? [String])
                    ?? [dependency["product"] as? String ?? packageName]
                for product in products {
                    result.packageProducts.append(.init(name: product, package: packages[packageName]?.identity))
                }
            } else if let sdk = dependency["sdk"] as? String, sdk.hasSuffix(".framework") {
                result.linkedFrameworks.append(String(sdk.dropLast(".framework".count)))
            } else if let other = dependency["framework"] ?? dependency["carthage"] ?? dependency["bundle"] {
                warnings.append("Target '\(name)': the dependency '\(other)' isn't supported and is skipped.")
            }
        }

        for (key, stage) in [
            ("preBuildScripts", XcodeBuildGraph.ScriptPhase.Stage.beforeCompile),
            ("postCompileScripts", .afterCompile),
            ("postBuildScripts", .afterCompile),
        ] {
            for script in target[key] as? [[String: Any]] ?? [] {
                result.scriptPhases.append(try scriptPhase(script, stage: stage))
            }
        }
        for pluginSpec in target["buildToolPlugins"] as? [[String: Any]] ?? [] {
            let plugin = pluginSpec["plugin"] as? String ?? "?"
            warnings.append("Target '\(name)': the build tool plugin '\(plugin)' isn't supported and is skipped.")
        }

        if info != nil {
            var plist: [String: any Sendable] = [
                "CFBundleDevelopmentRegion": "$(DEVELOPMENT_LANGUAGE)",
                "CFBundleExecutable": "$(EXECUTABLE_NAME)",
                "CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)",
                "CFBundleInfoDictionaryVersion": "6.0",
                "CFBundleName": "$(PRODUCT_NAME)",
                "CFBundlePackageType": "$(PRODUCT_BUNDLE_PACKAGE_TYPE)",
                "CFBundleShortVersionString": result.settings["MARKETING_VERSION"] != nil ? "$(MARKETING_VERSION)" : "1.0",
                "CFBundleVersion": result.settings["CURRENT_PROJECT_VERSION"] != nil ? "$(CURRENT_PROJECT_VERSION)" : "1",
            ]
            if kind == .application {
                plist["LSRequiresIPhoneOS"] = true
            }
            if let properties = info?["properties"] as? [String: Any] {
                plist.merge(Self.sendable(properties), uniquingKeysWith: { $1 })
            }
            result.infoPlist = plist
        }
        if let properties = entitlements?["properties"] as? [String: Any] {
            result.entitlements = Self.sendable(properties)
        }
        return result
    }

    /// A build script as XcodeGen writes it into the project: `path` is read into the script.
    private func scriptPhase(
        _ spec: [String: Any],
        stage: XcodeBuildGraph.ScriptPhase.Stage
    ) throws -> XcodeBuildGraph.ScriptPhase {
        func strings(_ key: String) -> [String] {
            (spec[key] as? [Any] ?? []).map { "\($0)" }
        }
        let script: String
        if let path = spec["path"] as? String {
            let url = URL(fileURLWithPath: path, relativeTo: sourceRoot)
            do {
                script = try String(contentsOf: url, encoding: .utf8)
            } catch {
                throw XcodeBuildGraphError("Could not read the build script \(path): \(error.localizedDescription)")
            }
        } else {
            script = spec["script"] as? String ?? ""
        }
        return XcodeBuildGraph.ScriptPhase(
            name: spec["name"] as? String ?? "Run Script",
            script: script,
            shellPath: spec["shell"] as? String ?? "/bin/sh",
            inputPaths: strings("inputFiles"),
            outputPaths: strings("outputFiles"),
            inputFileListPaths: strings("inputFileLists"),
            outputFileListPaths: strings("outputFileLists"),
            alwaysOutOfDate: !(spec["basedOnDependencyAnalysis"] as? Bool ?? true),
            runOnlyForDeploymentPostprocessing: spec["runOnlyWhenInstalling"] as? Bool ?? false,
            showEnvVarsInLog: spec["showEnvVars"] as? Bool ?? true,
            stage: stage
        )
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func addSources(
        _ source: Any,
        to target: inout XcodeBuildGraph.Target,
        skipping generatedFiles: Set<String>,
        warnings: inout [String]
    ) {
        let entry = source as? [String: Any] ?? [:]
        guard let path = entry["path"] as? String ?? source as? String else { return }
        let url = sourceRoot.appendingPathComponent(path).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            if entry["optional"] as? Bool != true {
                warnings.append("Target '\(target.name)': the source path '\(path)' doesn't exist.")
            }
            return
        }
        let buildPhase = entry["buildPhase"] as? String
        if entry["type"] as? String == "folder" {
            target.resources.append(.init(source: url, destination: url.lastPathComponent))
            return
        }

        let compilerFlags: String? = switch entry["compilerFlags"] {
        case let list as [Any]: list.map { "\($0)" }.joined(separator: " ")
        case let single?: "\(single)"
        case nil: nil
        }
        let excludes = (entry["excludes"] as? [String] ?? []).map(Self.globRegex)
        let includes = (entry["includes"] as? [String])?.map(Self.globRegex)
        let files = isDirectory.boolValue && !SourceFileKind.packageExtensions.contains(url.pathExtension.lowercased())
            ? SourceFileKind.enumerate(url)
            : [url]
        for file in files {
            guard !generatedFiles.contains(file.path) else { continue }
            let relative = isDirectory.boolValue ? SourceFileKind.relativePath(of: file, in: url) : file.lastPathComponent
            if excludes.contains(where: { Self.matches($0, relative) }) { continue }
            if let includes, !includes.contains(where: { Self.matches($0, relative) }) { continue }

            let kind: SourceFileKind = switch buildPhase {
            case "sources": .source
            case "resources": .resource
            case "headers": SourceFileKind.of(file) == .header ? .header : .none
            case "none": .none
            default: SourceFileKind.of(file)
            }
            switch kind {
            case .source:
                target.sources.append(file)
                if let compilerFlags, !compilerFlags.isEmpty {
                    target.compilerFlags[file] = compilerFlags
                }
            case .resource:
                target.resources.append(.init(
                    source: file,
                    destination: SourceFileKind.bundleDestination(forRelativePath: relative)
                ))
            case .header:
                target.headers.append(file)
            case .none:
                break
            }
        }
    }

    /// Converts an XcodeGen glob (`**/*.md`, `Tests`) into a regular expression.
    static func globRegex(_ glob: String) -> NSRegularExpression? {
        var pattern = "^"
        var index = glob.startIndex
        while index < glob.endIndex {
            let char = glob[index]
            let next = glob.index(after: index)
            if char == "*", next < glob.endIndex, glob[next] == "*" {
                let afterStars = glob.index(after: next)
                if afterStars < glob.endIndex, glob[afterStars] == "/" {
                    pattern += "(.*/)?"
                    index = glob.index(after: afterStars)
                } else {
                    pattern += ".*"
                    index = afterStars
                }
                continue
            }
            switch char {
            case "*": pattern += "[^/]*"
            case "?": pattern += "[^/]"
            default: pattern += NSRegularExpression.escapedPattern(for: String(char))
            }
            index = next
        }
        // A pattern matching a folder excludes everything in it.
        pattern += "(/.*)?$"
        return try? NSRegularExpression(pattern: pattern)
    }

    static func matches(_ regex: NSRegularExpression?, _ path: String) -> Bool {
        guard let regex else { return false }
        return regex.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) != nil
    }

    static func sendable(_ dict: [String: Any]) -> [String: any Sendable] {
        dict.compactMapValues(sendable(value:))
    }

    private static func sendable(value: Any) -> (any Sendable)? {
        switch value {
        case let dict as [String: Any]: sendable(dict)
        case let list as [Any]: list.compactMap(sendable(value:))
        case let bool as Bool: bool
        case let int as Int: int
        case let double as Double: double
        case let string as String: string
        default: "\(value)"
        }
    }
}
