import Foundation
import XcodeProjects

// MARK: - Package.swift

extension XcodeProjectPlanner {
    /// A package holding `modules`. Dependencies on library targets go to their own
    /// packages (`libraryPackages`, by target name).
    func packageManifest( // swiftlint:disable:this cyclomatic_complexity
        name: String,
        deploymentTarget: String,
        modules: [Module],
        products productLines: [String],
        all allModules: [Module],
        libraryPackages: [String: URL]
    ) throws -> String {
        var libraryDependencies: [URL] = []
        var usedPackages: [XcodeBuildGraph.SwiftPackage] = []
        func package(for product: XcodeBuildGraph.PackageProduct, of module: Module) throws -> XcodeBuildGraph.SwiftPackage {
            let candidates = graph.packages.filter { $0.identity == product.package }
            if let package = candidates.first ?? (graph.packages.count == 1 ? graph.packages.first : nil) {
                if !usedPackages.contains(package) { usedPackages.append(package) }
                return package
            }
            throw StringError("""
            Target '\(module.target.name)' uses the package product '\(product.name)', but xtool couldn't tell \
            which of the project's packages provides it.
            """)
        }

        var targets: [String] = []
        for module in modules {
            var dependencies: [String] = []
            for name in module.target.dependencies {
                guard let directory = libraryPackages[name],
                      let library = allModules.first(where: { $0.target.name == name })
                else { continue }
                if !libraryDependencies.contains(directory) { libraryDependencies.append(directory) }
                dependencies.append(
                    ".product(name: \(Self.literal(library.name)), package: \(Self.literal(directory.lastPathComponent)))"
                )
            }
            for product in module.target.packageProducts {
                let package = try package(for: product, of: module)
                dependencies.append(".product(name: \(Self.literal(product.name)), package: \(Self.literal(package.identity)))")
            }
            var linkerSettings = module.target.linkedFrameworks.map { ".linkedFramework(\(Self.literal($0)))" }
            if module.isDynamicFramework {
                // Xcode's install name and runpath search paths for an iOS framework.
                let flags = [
                    "-Xlinker", "-install_name", "-Xlinker", "@rpath/\(module.name).framework/\(module.name)",
                    "-Xlinker", "-rpath", "-Xlinker", "@executable_path/Frameworks",
                    "-Xlinker", "-rpath", "-Xlinker", "@loader_path/Frameworks",
                ]
                linkerSettings.append(".unsafeFlags(\(Self.array(flags.map(Self.literal), indent: 16)))")
            }
            if module.hasSwift {
                targets.append(Self.targetDeclaration(
                    name: module.name,
                    dependencies: dependencies,
                    settings: [("swiftSettings", swiftSettings(for: module)), ("linkerSettings", linkerSettings)]
                ))
            }
            for (index, group) in module.clangGroups.enumerated() {
                // Objective-C sees Swift through the Swift target's generated header.
                let groupDependencies = (module.hasSwift ? [Self.literal(module.name)] : []) + dependencies
                let flags = clangFlags(for: module, group: group)
                targets.append(Self.targetDeclaration(
                    name: group.name,
                    dependencies: groupDependencies,
                    publicHeadersPath: Self.publicHeadersPath,
                    settings: [
                        ("cSettings", flags.isEmpty ? [] : [".unsafeFlags(\(Self.array(flags.map(Self.literal), indent: 16)))"]),
                        ("linkerSettings", !module.hasSwift && index == 0 ? linkerSettings : []),
                    ]
                ))
            }
        }

        var dependencyLines = libraryDependencies.map { ".package(path: \(Self.literal($0.path)))" }
        dependencyLines += usedPackages.map { package in
            switch package.location {
            case .local(let url):
                return ".package(path: \(Self.literal(url.path)))"
            case .remote(let url, let requirement):
                let requirementCode = switch requirement {
                case .upToNextMajor(let version): "from: \(Self.literal(version))"
                case .upToNextMinor(let version): ".upToNextMinor(from: \(Self.literal(version)))"
                case .exact(let version): "exact: \(Self.literal(version))"
                case .range(let from, let to): "\(Self.literal(from))..<\(Self.literal(to))"
                case .branch(let branch): "branch: \(Self.literal(branch))"
                case .revision(let revision): "revision: \(Self.literal(revision))"
                }
                return ".package(url: \(Self.literal(url)), \(requirementCode))"
            }
        }

        return """
        // swift-tools-version: 6.2
        // Generated by xtool from \(graph.url.lastPathComponent) (\(graph.configuration)). \
        Rewritten on every build: edit the Xcode project instead.
        import PackageDescription

        let package = Package(
            name: \(Self.literal(name)),
            platforms: [.iOS(\(Self.literal(deploymentTarget)))],
            products: \(Self.array(productLines, indent: 4)),
            dependencies: \(Self.array(dependencyLines, indent: 4)),
            targets: \(Self.array(targets, indent: 4))
        )

        """
    }
}
