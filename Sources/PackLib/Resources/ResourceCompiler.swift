import AssetKit
import Foundation
import XUtils

/// Turns Xcode source resources that were copied into a product as-is into their compiled,
/// runtime form, like Xcode's resource build phase:
///
/// - Asset catalogs (`.xcassets`) become `Assets.car` (plus app icon files and Info.plist keys).
/// - String catalogs (`.xcstrings`) become `<lang>.lproj/<Table>.strings(dict)`.
/// - Core Data models (`.xcdatamodeld`) become `.momd` folders.
/// - Storyboards and XIBs become `.storyboardc` folders and `.nib` files.
///
/// Catalogs are picked up from the product's root (the `resources` in xtool.yml) and from
/// SwiftPM resource bundles (`<Package>_<Target>.bundle`). Catalogs of the product's own
/// targets are also compiled into the product's main bundle, as Xcode does for an app target,
/// so code written for Xcode (`Image("name")`, `Text("key")`) works unchanged.
struct ResourceCompiler: Sendable {
    var product: Plan.Product
    var warn: @Sendable (String) -> Void = { stderrPrint("warning: \($0)") }

    /// Compiles the catalogs inside `productDir` and returns keys to add to its Info.plist.
    func compile(productDir: URL) async throws -> [String: any Sendable] { // swiftlint:disable:this cyclomatic_complexity
        let fileManager = FileManager.default
        let topLevel = (try? fileManager.contentsOfDirectory(at: productDir, includingPropertiesForKeys: nil)) ?? []

        var mainCatalogs = topLevel.filter { $0.pathExtension == "xcassets" }
        var mainStrings = topLevel.filter { $0.pathExtension == "xcstrings" }

        // SwiftPM resource bundles: compile their catalogs in place (for `bundle: .module`).
        let bundles = topLevel.filter { $0.pathExtension == "bundle" }.sorted { $0.path < $1.path }
        var consumed: [URL] = []
        for bundle in bundles {
            let (catalogs, strings) = Self.findCatalogs(in: bundle)
            guard !catalogs.isEmpty || !strings.isEmpty else { continue }
            if !catalogs.isEmpty {
                await compileAssets(catalogs, into: bundle, includeAppIcon: false)
            }
            for catalog in strings {
                compileStrings(catalog, into: bundle)
            }
            if product.mainResourceBundles.contains(bundle.lastPathComponent) {
                mainCatalogs += catalogs
                mainStrings += strings
            }
            consumed += catalogs + strings
        }

        // Core Data models: `.xcdatamodeld` → `.momd`, `.xcdatamodel` → `.mom`, like momc.
        // The product last, because looking in it also finds the models of its bundles.
        for directory in bundles + [productDir] {
            for model in Self.findModels(in: directory) {
                do {
                    try CoreDataModelCompiler(module: module(ofResourcesIn: directory))
                        .compileModel(at: model, into: model.deletingLastPathComponent(), warn: warn)
                } catch {
                    warn("could not compile Core Data model \(model.lastPathComponent) for \(product.product): \(error)")
                }
                try? fileManager.removeItem(at: model)
            }
        }

        // Storyboards and XIBs: `.storyboard` → `.storyboardc` and `.xib` → `.nib`, like ibtool. The
        // planner only lets through those that xtool compiles like Xcode.
        for directory in bundles + [productDir] {
            for source in Self.find(in: directory, extensions: ["storyboard", "xib"]) {
                do {
                    try InterfaceDocument.compile(
                        source, into: source.deletingLastPathComponent(), module: module(ofResourcesIn: directory)
                    )
                } catch {
                    warn("could not compile \(source.lastPathComponent) for \(product.product): \(error)")
                }
                try? fileManager.removeItem(at: source)
            }
        }

        var infoPlistAdditions: [String: any Sendable] = [:]
        if !mainCatalogs.isEmpty {
            infoPlistAdditions = await compileAssets(
                mainCatalogs,
                into: productDir,
                includeAppIcon: product.type == .application && product.iconPath == nil
            )
        }
        var languages: Set<String> = []
        for catalog in mainStrings {
            languages.formUnion(compileStrings(catalog, into: productDir))
        }
        if !languages.isEmpty {
            infoPlistAdditions["CFBundleLocalizations"] = languages.sorted()
        }

        // The source catalogs aren't needed at runtime.
        for url in Set(consumed + mainCatalogs + mainStrings) {
            try? fileManager.removeItem(at: url)
        }
        return infoPlistAdditions
    }

    /// The devices the product runs on (actool's `--target-device`), from UIDeviceFamily.
    private var targetDevices: Set<TargetDevice> {
        let families = product.infoPlist["UIDeviceFamily"] as? [Int] ?? []
        return Set(families.compactMap { family in
            switch family {
            case 1: .iphone
            case 2: .ipad
            default: nil
            }
        })
    }

    @discardableResult
    private func compileAssets(_ catalogs: [URL], into directory: URL, includeAppIcon: Bool) async -> [String: any Sendable] {
        let builder = AssetCatalogBuilder(
            deploymentTarget: product.deploymentTarget,
            targetDevices: targetDevices,
            includeAppIcon: includeAppIcon,
            warn: warn
        )
        do {
            return try await builder.compile(catalogs: catalogs, into: directory).infoPlistAdditions
        } catch {
            warn("""
            could not compile asset catalog(s) \(catalogs.map(\.lastPathComponent).joined(separator: ", ")) \
            for \(product.product): \(error)
            """)
            return [:]
        }
    }

    @discardableResult
    private func compileStrings(_ catalog: URL, into directory: URL) -> [String] {
        do {
            return try StringCatalogCompiler().compile(catalog: catalog, into: directory).languages
        } catch {
            warn("could not compile string catalog \(catalog.lastPathComponent) for \(product.product): \(error)")
            return []
        }
    }

    /// The Swift module of the target that the resources in `directory` belong to: the product's
    /// own, or for `<Package>_<Target>.bundle` the target's.
    func module(ofResourcesIn directory: URL) -> String {
        var target = product.product
        if directory.pathExtension == "bundle" {
            let name = directory.deletingPathExtension().lastPathComponent
            let own = product.modules.filter { name.hasSuffix("_\($0)") }.max { $0.count < $1.count }
            target = own ?? name.split(separator: "_", maxSplits: 1).last.map(String.init) ?? name
        } else if !product.modules.contains(target), let first = product.modules.first {
            target = first
        }
        return String(target.map { $0.isLetter || $0.isNumber ? $0 : "_" })
    }

    /// Finds Core Data models (`.xcdatamodeld`, `.xcdatamodel`) anywhere in `directory`.
    static func findModels(in directory: URL) -> [URL] {
        find(in: directory, extensions: ["xcdatamodeld", "xcdatamodel"])
    }

    /// Finds files or folders with one of `extensions` anywhere in `directory`, outside nested
    /// bundles and catalogs.
    static func find(in directory: URL, extensions: Set<String>) -> [URL] {
        var models: [URL] = []
        var pending = [directory]
        while let current = pending.popLast() {
            let children = (try? FileManager.default.contentsOfDirectory(
                at: current,
                includingPropertiesForKeys: [.isDirectoryKey]
            )) ?? []
            for child in children.sorted(by: { $0.path < $1.path }) {
                switch child.pathExtension {
                case let ext where extensions.contains(ext): models.append(child)
                // Bundles are searched on their own; nested products aren't this product's.
                case "xcassets", "bundle", "momd", "app", "appex", "framework": continue
                default:
                    if (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                        pending.append(child)
                    }
                }
            }
        }
        return models
    }

    /// Finds `.xcassets` and `.xcstrings` anywhere in `directory`, without descending into catalogs.
    static func findCatalogs(in directory: URL) -> (assets: [URL], strings: [URL]) {
        var assets: [URL] = []
        var strings: [URL] = []
        var pending = [directory]
        while let current = pending.popLast() {
            let children = (try? FileManager.default.contentsOfDirectory(
                at: current,
                includingPropertiesForKeys: [.isDirectoryKey]
            )) ?? []
            for child in children.sorted(by: { $0.path < $1.path }) {
                switch child.pathExtension {
                case "xcassets": assets.append(child)
                case "xcstrings": strings.append(child)
                default:
                    if (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                        pending.append(child)
                    }
                }
            }
        }
        return (assets, strings)
    }
}
