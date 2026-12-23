import Foundation

extension AssetSymbolGenerator {
    /// `GeneratedAssetSymbols.swift`.
    public func swiftSource() -> String {
        // Without support for them, actool writes an empty file for older systems.
        guard hasResourceTypes || isDeployedToOlderSystems else { return "" }

        let colorTree = AssetSymbolTree(colors)
        let imageTree = AssetSymbolTree(images)
        var sections = [imports, bundleSection]
        sections.append("// MARK: - Color Symbols -\n\n" + resources(colorTree, type: .color))
        sections.append("// MARK: - Image Symbols -\n\n" + resources(imageTree, type: .image))
        if generatesExtensions {
            sections.append(section("Color Symbol Extensions", for: colorHosts) { host in
                [extensionBlock(host, members: members(colorTree, of: host))]
                    + (host.framework == .swiftUI ? [extensionBlock(.shapeStyle, members: members(colorTree, of: .shapeStyle))] : [])
            })
            sections.append(section("Image Symbol Extensions", for: imageHosts) { host in
                [extensionBlock(host, members: members(imageTree, of: host))]
            })
            sections.append(thinningSection)
        }
        sections.append(isDeployedToOlderSystems ? backwardsSection : "")
        return sections.joined(separator: "\n\n")
    }

    /// Whether the oldest system the target runs on has `ColorResource` and `ImageResource`.
    private var hasResourceTypes: Bool { deploymentTarget >= 17 }

    /// Whether the file has its own resource types instead of using the system's.
    private var isDeployedToOlderSystems: Bool { supportsBackwardsDeployment ?? !hasResourceTypes }

    /// The resource types used by name: the system's, or the ones the file declares.
    func resourceType(_ type: AssetSymbolType) -> String {
        let name = type == .color ? "ColorResource" : "ImageResource"
        return isDeployedToOlderSystems ? name : "DeveloperToolsSupport.\(name)"
    }

    func resourceAvailability(_ type: AssetSymbolType) -> String {
        guard isDeployedToOlderSystems else { return Self.resourceTypesAvailability }
        return "@available(iOS 11.0, macOS \(type == .color ? "10.13" : "10.7"), tvOS 11.0, *)"
    }

    func availability(_ host: Host) -> String {
        let old = isDeployedToOlderSystems
        return switch host.framework {
        case .appKit:
            """
            @available(macOS \(!old ? "14.0" : host.type == "AppKit.NSColor" ? "10.13" : "10.7"), *)
            @available(macCatalyst, unavailable)
            """
        case .uiKit:
            """
            @available(iOS \(old ? "11.0" : "17.0"), tvOS \(old ? "11.0" : "17.0"), *)
            @available(watchOS, unavailable)
            """
        case .swiftUI:
            old ? "@available(iOS 13.0, macOS 10.15, tvOS 13.0, watchOS 6.0, *)" : Self.resourceTypesAvailability
        }
    }

    private static let unavailableOnWatch = "@available(watchOS, unavailable)\n"
    private static let resourceTypesAvailability = "@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)"

    // MARK: - Parts of the file

    private var imports: String {
        let modules = Framework.allCases.filter(frameworks.contains).map(\.rawValue) + ["DeveloperToolsSupport"]
        return (["import Foundation"] + modules.map { "#if canImport(\($0))\nimport \($0)\n#endif" }).joined(separator: "\n")
    }

    private var bundleSection: String {
        let containing = """
        private class ResourceBundleClass {}
        private let resourceBundle = Foundation.Bundle(for: ResourceBundleClass.self)
        """
        switch resourceBundle {
        case .containingBundle:
            return containing
        case .automatic:
            return """
            #if SWIFT_PACKAGE
            private let resourceBundle = Foundation.Bundle.module
            #else
            \(containing)
            #endif
            """
        }
    }

    private func resources(_ tree: AssetSymbolTree, type: AssetSymbolType) -> String {
        let resource = resourceType(type)
        let members = members(tree, depth: 1) { asset, symbol, indent in
            // Without the extensions, there's no name for an asset that may not be there.
            if asset.isThinnable, !generatesExtensions { return nil }
            let name = asset.name.quoted
            return """
            \(indent)/// The \(name) asset catalog \(type.rawValue) resource.
            \(asset.isThinnable ? indent + Self.unavailableOnWatch : "")\
            \(indent)static let \(symbol) = \(resource)\
            (\(asset.isThinnable ? "thinnableName" : "name"): \(name), bundle: resourceBundle)
            """
        }
        return """
        \(resourceAvailability(type))
        extension \(resource) {

        \(members)}
        """
    }

    private func section(_ title: String, for hosts: [Host], _ blocks: (Host) -> [String]) -> String {
        let blocks = hosts.filter { frameworks.contains($0.framework) }.map { host in
            "#if canImport(\(host.framework.rawValue))\n" + blocks(host).joined(separator: "\n\n") + "\n#endif"
        }
        return (["// MARK: - \(title) -"] + blocks).joined(separator: "\n\n")
    }

    private func extensionBlock(_ host: Host, members: String) -> String {
        """
        \(availability(host))
        extension \(host.extended) {

        \(members)}
        """
    }

    // MARK: - Members

    /// What `tree` declares, with the warnings for names that can't be used.
    /// `declare` gets an asset, its name in Swift and the indentation.
    private func members(
        _ tree: AssetSymbolTree,
        depth: Int,
        warnsAboutAssets: Bool = true,
        namespaces: Bool = true,
        declare: (AssetSymbolSource, String, String) -> String?
    ) -> String {
        let indent = String(repeating: "    ", count: depth)
        var result = ""
        for member in tree.members {
            switch member {
            case .asset(let asset, let symbol):
                if let declaration = declare(asset, symbol, indent) { result += declaration + "\n\n" }
            case .namespace(let name, let symbol, let contents):
                guard namespaces else { continue }
                result += """
                \(indent)/// The \(name.quoted) asset catalog resource namespace.
                \(indent)enum \(symbol) {

                \(members(contents, depth: depth + 1, warnsAboutAssets: warnsAboutAssets, declare: declare))\(indent)}


                """
            case .problem(let problem):
                guard generatesWarnings, warnsAboutAssets || problem.kind == .namespace else { continue }
                result += indent + "#warning(\(problem.message { "\"\($0)\"" }.quoted))\n\n"
            }
        }
        return result
    }

    /// The `Color.brand` style names of a framework's type.
    private func members(_ tree: AssetSymbolTree, of host: Host) -> String {
        members(tree, depth: 1, warnsAboutAssets: false, namespaces: host.hasNamespaces) { asset, symbol, indent in
            let name = asset.name.quoted
            if indent.count == 4, host.conflicts.contains(symbol) {
                guard generatesWarnings, host.warnsAboutConflicts else { return nil }
                let message = """
                The "\(asset.name)" \(asset.type.rawValue) asset name resolves to a conflicting \(host.shortName) \
                symbol "\(symbol)". Try renaming the asset.
                """
                return indent + "#warning(\(message.quoted))"
            }
            let reference = (asset.namespaceSymbols + [symbol]).map { ".\($0)" }.joined()
            let type = host.type + (asset.isThinnable ? "?" : "")
            let argument = asset.isThinnable ? "thinnableResource: \(reference)" : reference
            let comment = "\(indent)/// The \(name) asset catalog \(asset.type.rawValue)."
            guard let condition = host.condition else {
                let availability = asset.isThinnable ? indent + Self.unavailableOnWatch : ""
                return "\(comment)\n\(availability)\(indent)static var \(symbol): \(type) { .init(\(argument)) }"
            }
            let label = asset.isThinnable ? argument : "resource: \(argument)"
            return """
            \(comment)
            \(indent)static var \(symbol): \(type) {
            #if \(condition)
            \(indent)    .init(\(label))
            #else
            \(indent)    .init()
            #endif
            \(indent)}
            """
        }
    }
}
