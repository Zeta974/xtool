import Foundation
import ArgumentParser
import XCLIUtils
import PackLib
import XcodeProjects
import XUtils

/// Where a product's entitlements live, like the Signing & Capabilities tab in Xcode.
struct EntitlementsLocation {
    /// The app or extension.
    var product: String
    /// The entitlements file, if the product has one.
    var file: URL?
    /// Entitlements written inline in an XcodeGen spec, which can't be edited here.
    var inline: [String: any Sendable]?
    /// Why the entitlements can't be edited here, if they can't.
    var readOnlyReason: String?
    /// Creates an entitlements file and points the project at it.
    var create: (() throws -> URL)?

    var displayPath: String {
        if inline != nil { return "inline in the XcodeGen spec" }
        guard let file else { return "no entitlements file" }
        return SourceRelative.path(of: file)
    }

    func read() throws -> [String: any Sendable] {
        if let inline { return inline }
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return [:] }
        let data = try Data(contentsOf: file)
        guard let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: any Sendable] else {
            throw Console.Error("\(displayPath) isn't a dictionary property list.")
        }
        return dict
    }

    /// Writes the entitlements, creating the file (and setting it up in the project) if needed.
    /// Returns the file's path.
    @discardableResult
    func write(_ entitlements: [String: any Sendable]) throws -> String {
        if let readOnlyReason {
            throw Console.Error(readOnlyReason)
        }
        let url: URL
        if let file {
            url = file
        } else if let create {
            url = try create()
            d.out.print("Created \(SourceRelative.path(of: url)).")
        } else {
            throw Console.Error("\(product) has no entitlements file.")
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0)
        try data.write(to: url, options: .atomic)
        return SourceRelative.path(of: url)
    }

    static func find(options: PackOperation.BuildOptions) async throws -> EntitlementsLocation {
        switch try PackOperation(buildOptions: options).source() {
        case .package:
            return try await forPackage(product: options.target)
        case .xcodeProject(let url):
            return try forXcodeProject(url, scheme: options.scheme, target: options.target)
        }
    }

    private static func forPackage(product: String?) async throws -> EntitlementsLocation {
        let config = URL(fileURLWithPath: "xtool.yml")
        guard FileManager.default.fileExists(atPath: config.path) else {
            throw Console.Error("This package has no xtool.yml, so it can't have entitlements yet. Run `xtool new` or add one.")
        }
        let schema = try await PackSchema(url: config)
        if let product, product != schema.product {
            guard let ext = schema.extensions?.first(where: { $0.product == product }) else {
                let names = [schema.product].compactMap { $0 } + (schema.extensions ?? []).map(\.product)
                throw Console.Error("xtool.yml has no product named '\(product)'. Products: \(names.joined(separator: ", ")).")
            }
            return EntitlementsLocation(
                product: product,
                file: ext.entitlementsPath.map { URL(fileURLWithPath: $0) },
                readOnlyReason: ext.entitlementsPath == nil ? """
                    '\(product)' has no entitlements file. Add `entitlementsPath: \(product).entitlements` \
                    to its entry under `extensions` in xtool.yml, then run this again.
                    """ : nil
            )
        }
        let name = schema.product ?? "App"
        return EntitlementsLocation(
            product: name,
            file: schema.entitlementsPath.map { URL(fileURLWithPath: $0) },
            create: {
                let fileName = "\(name).entitlements"
                var yaml = try String(contentsOf: config, encoding: .utf8)
                if !yaml.isEmpty && !yaml.hasSuffix("\n") { yaml += "\n" }
                yaml += "entitlementsPath: \(fileName)\n"
                try yaml.write(to: config, atomically: true, encoding: .utf8)
                return URL(fileURLWithPath: fileName)
            }
        )
    }

    private static func forXcodeProject(_ url: URL, scheme: String?, target name: String?) throws -> EntitlementsLocation {
        let graph = try XcodeBuildGraph(contentsOf: url, configuration: "Debug")
        let target: XcodeBuildGraph.Target
        if let name, let named = graph.target(named: name) {
            target = named
        } else {
            target = try XcodeProjectPlanner.selectAppTarget(in: graph, scheme: scheme, target: name)
        }
        if let inline = target.entitlements {
            return EntitlementsLocation(
                product: target.name,
                inline: inline,
                readOnlyReason: """
                '\(target.name)' lists its entitlements under `entitlements: properties:` in \
                \(target.projectURL?.lastPathComponent ?? "project.yml"), and XcodeGen rewrites the \
                entitlements file from there. Edit them in the spec instead.
                """
            )
        }
        let planner = XcodeProjectPlanner(graph: graph, outputDirectory: URL(fileURLWithPath: "xtool/.xtool-xcode"), warn: { _ in })
        var location = EntitlementsLocation(product: target.name, file: try planner.entitlementsFile(of: target))
        guard location.file == nil else { return location }

        let directory = target.sourceRoot.appendingPathComponent(target.name, isDirectory: true)
        let relative = FileManager.default.fileExists(atPath: directory.path)
            ? "\(target.name)/\(target.name).entitlements"
            : "\(target.name).entitlements"
        switch target.projectURL?.pathExtension {
        case "xcodeproj":
            location.create = {
                // Like Xcode: create the file and set CODE_SIGN_ENTITLEMENTS on the target.
                try XcodeProjectEditor.setBuildSetting(
                    "CODE_SIGN_ENTITLEMENTS", to: relative, target: target.name, in: target.projectURL!
                )
                return target.sourceRoot.appendingPathComponent(relative)
            }
        default:
            location.readOnlyReason = """
            '\(target.name)' has no entitlements file. Add this to the target in \
            \(target.projectURL?.lastPathComponent ?? "project.yml"), then run this again:
                entitlements:
                  path: \(relative)
            """
        }
        return location
    }
}

enum SourceRelative {
    static func path(of url: URL) -> String {
        let cwd = FileManager.default.currentDirectoryPath
        let path = url.standardizedFileURL.path
        return path.hasPrefix(cwd + "/") ? String(path.dropFirst(cwd.count + 1)) : path
    }
}

struct CapabilitiesListCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "list",
        abstract: "Show the app's capabilities and the ones you can add"
    )

    @OptionGroup var options: CapabilityTargetOptions

    func run() async throws {
        let location = try await EntitlementsLocation.find(options: options.buildOptions)
        let entitlements = try location.read()
        let paid = Set(try EntitlementCatalog.keysDroppedForFreeTeam(entitlements))

        d.out.print("\(location.product) (\(location.displayPath)):")
        if entitlements.isEmpty {
            d.out.print("  No capabilities.")
        }
        for key in entitlements.keys.sorted() {
            let value = Self.describe(entitlements[key]!)
            let note = paid.contains(key) ? "  [paid team only]" : ""
            d.out.print("  \(EntitlementCatalog.displayName(forKey: key)): \(value)\(note)")
        }

        let available = EntitlementCatalog.all.filter { entitlements[$0.key] == nil }
        if !available.isEmpty {
            d.out.print("\nAdd with `xtool dev capabilities add <name>`:")
            let width = available.map(\.name.count).max() ?? 0
            for capability in available {
                let padded = capability.name.padding(toLength: width, withPad: " ", startingAt: 0)
                d.out.print("  \(padded)  \(capability.title)\(capability.isFree ? "" : "  [paid team only]")")
            }
        }
        d.out.print("""

        Free teams can't sign with capabilities marked [paid team only]: they're left out of \
        the app. Pick a paid team with `xtool auth team` or `--team`.
        """)
    }

    static func describe(_ value: any Sendable) -> String {
        switch value {
        case let list as [Any]: list.map { "\($0)" }.joined(separator: ", ")
        case let bool as Bool: bool ? "on" : "off"
        default: "\(value)"
        }
    }
}

struct CapabilitiesAddCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "add",
        abstract: "Add a capability, like + Capability in Xcode",
        discussion: """
        Examples:
          xtool dev capabilities add push-notifications
          xtool dev capabilities add app-groups group.com.example.shared
          xtool dev capabilities add associated-domains applinks:example.com --target MyApp
        Run `xtool dev capabilities list` to see the capabilities you can add.
        """
    )

    @Argument(help: "The capability, e.g. app-groups or push-notifications")
    var capability: String

    @Argument(help: "Identifiers for capabilities that take a list (app group IDs, domains, ...)")
    var values: [String] = []

    @OptionGroup var options: CapabilityTargetOptions

    func run() async throws {
        guard let capability = EntitlementCatalog.capability(named: self.capability) else {
            throw Console.Error("""
            Unknown capability '\(self.capability)'. Capabilities: \
            \(EntitlementCatalog.all.map(\.name).joined(separator: ", ")).
            """)
        }
        let location = try await EntitlementsLocation.find(options: options.buildOptions)
        var entitlements = try location.read()

        switch capability.value {
        case .flag:
            entitlements[capability.key] = true
        case .fixed(let value):
            entitlements[capability.key] = value
        case .list(let example):
            guard !values.isEmpty else {
                throw Console.Error("""
                \(capability.title) needs at least one identifier, e.g. \
                `xtool dev capabilities add \(capability.name) \(example)`.
                """)
            }
            var list = (entitlements[capability.key] as? [Any])?.compactMap { $0 as? String } ?? []
            list.append(contentsOf: values.filter { !list.contains($0) })
            entitlements[capability.key] = list
        }
        let path = try location.write(entitlements)
        d.out.print("Added \(capability.title) to \(location.product) (\(path)).")
        if !capability.isFree {
            d.out.print("note: \(capability.title) needs a paid team; signing with a free team leaves it out.")
        }
    }
}

struct CapabilitiesRemoveCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "remove",
        abstract: "Remove a capability, or some of its identifiers"
    )

    @Argument(help: "The capability, e.g. app-groups, or an entitlement key")
    var capability: String

    @Argument(help: "Only remove these identifiers from a list capability")
    var values: [String] = []

    @OptionGroup var options: CapabilityTargetOptions

    func run() async throws {
        let key = EntitlementCatalog.capability(named: capability)?.key ?? capability
        let location = try await EntitlementsLocation.find(options: options.buildOptions)
        var entitlements = try location.read()
        guard let existing = entitlements[key] else {
            throw Console.Error("\(location.product) doesn't have \(EntitlementCatalog.displayName(forKey: key)).")
        }
        if !values.isEmpty, let list = existing as? [Any] {
            let remaining = list.compactMap { $0 as? String }.filter { !values.contains($0) }
            entitlements[key] = remaining.isEmpty ? nil : remaining
        } else {
            entitlements[key] = nil
        }
        try location.write(entitlements)
        d.out.print("Removed \(EntitlementCatalog.displayName(forKey: key)) from \(location.product).")
    }
}

struct CapabilityTargetOptions: ParsableArguments {
    @Option(help: ArgumentHelp("Xcode project: an .xcodeproj, an .xcworkspace or an XcodeGen project.yml", valueName: "path"))
    var project: String?

    @Option(help: "Use the app that this Xcode scheme runs")
    var scheme: String?

    @Option(help: "The app or extension to change (an Xcode target, or a product in xtool.yml)")
    var target: String?

    var buildOptions: PackOperation.BuildOptions {
        var options = PackOperation.BuildOptions()
        options.project = project
        options.scheme = scheme
        options.target = target
        return options
    }
}

struct CapabilitiesCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "capabilities",
        abstract: "Manage the app's capabilities (entitlements), like Xcode's Signing & Capabilities tab",
        subcommands: [
            CapabilitiesListCommand.self,
            CapabilitiesAddCommand.self,
            CapabilitiesRemoveCommand.self,
        ],
        defaultSubcommand: CapabilitiesListCommand.self
    )
}
