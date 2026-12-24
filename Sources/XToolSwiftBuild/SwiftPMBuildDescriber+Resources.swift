import AssetKit
import Foundation
import PackLib
import XPIF

/// The resources of an app or extension made from a package, as in the converter (`ResourceCompiler`).
extension SwiftPMBuildDescriber {
    /// Types that iOS only reads in compiled form.
    private static let compiledExtensions: Set = ["xcassets", "xcstrings", "xcdatamodeld", "xcdatamodel", "storyboard"]

    /// The files to compile into the product's main bundle: those among the `resources` in xtool.yml,
    /// and the catalogs of the product's own targets. SwiftPM only compiles the latter into the
    /// targets' resource bundles; code written for an Xcode app target (`Image("name")`) and the app
    /// icon need them in the main bundle too.
    func compiledResources(of product: ProjectProduct, root: URL, project: XPIF.Project) -> [URL] {
        let listed = product.resources
            .map { URL(fileURLWithPath: $0, relativeTo: root).standardizedFileURL }
            .filter { Self.compiledExtensions.contains($0.pathExtension) }
        var visited: Set<String> = []
        return (listed + ownCatalogs(of: product, in: project)).filter { visited.insert($0.path).inserted }
    }

    private func ownCatalogs(of product: ProjectProduct, in project: XPIF.Project) -> [URL] {
        let targets = Dictionary(project.targets.compactMap { base -> (XPIF.GUID, XPIF.Target)? in
            guard case .target(let target) = base else { return nil }
            return (target.id, target)
        }, uniquingKeysWith: { first, _ in first })
        // The PIF doesn't tell the targets that the product lists from those they depend on:
        // take the ones that no other target of the product needs.
        let members = product.packageProduct.common.dependencies.compactMap { targets[$0.targetId] }
        let needed = Set(members.flatMap { member in
            member.id.value.hasPrefix("PACKAGE-TARGET:") ? member.common.dependencies.map(\.targetId) : []
        })
        let bundles = members
            .filter { $0.id.value.hasPrefix("PACKAGE-TARGET:") && !needed.contains($0.id) }
            .flatMap { $0.common.dependencies.compactMap { targets[$0.targetId] } }
            .filter { $0.id.value.hasPrefix("PACKAGE-RESOURCE:") }

        let files = Dictionary(project.mainGroup.subitems.compactMap { item -> (XPIF.GUID, String)? in
            // SwiftPM gives resources absolute paths
            guard case .file(let file) = item, file.common.pathBase == .absolute else { return nil }
            return (file.common.id, file.common.path)
        }, uniquingKeysWith: { first, _ in first })
        return bundles.flatMap(\.common.buildPhases).flatMap { phase -> [URL] in
            guard case .copyBundleResources(let resources) = phase else { return [] }
            return resources.files.compactMap { file in
                guard case .reference(let id) = file.ref, file.resourceRule != .copy, let path = files[id] else { return nil }
                let url = URL(fileURLWithPath: path)
                return ["xcassets", "xcstrings"].contains(url.pathExtension) ? url : nil
            }
        }
    }

    /// Names the app icon, accent color and widget background, like the settings of an Xcode target.
    func addAssetCatalogSettings(for resources: [URL], of product: ProjectProduct, to settings: inout XPIF.BuildSettings) {
        let catalogs = resources.filter { $0.pathExtension == "xcassets" }
        guard !catalogs.isEmpty else { return }
        // The target has no Swift code that could use the names.
        settings[single: "ASSETCATALOG_COMPILER_GENERATE_ASSET_SYMBOLS"] = "NO"

        let sets = catalogs.flatMap { catalog -> [URL] in
            let contents = FileManager.default.enumerator(at: catalog, includingPropertiesForKeys: nil)
            return contents?.compactMap { $0 as? URL } ?? []
        }
        let colors = Set(sets.filter { $0.pathExtension == "colorset" }.map(\.lastPathComponent))
        if colors.contains("AccentColor.colorset") {
            settings[single: "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME"] = "AccentColor"
        }
        if colors.contains("WidgetBackground.colorset") {
            settings[single: "ASSETCATALOG_COMPILER_WIDGET_BACKGROUND_COLOR_NAME"] = "WidgetBackground"
        }

        let icons = sets.filter { $0.pathExtension == "appiconset" }
        guard !product.isExtension, product.iconPath == nil,
              let icon = AssetCatalogBuilder.pickAppIcon(icons, named: product.appIcons.primary)
        else { return }
        settings[single: "ASSETCATALOG_COMPILER_APPICON_NAME"] = icon.deletingPathExtension().lastPathComponent
        if !product.appIcons.alternates.isEmpty {
            settings[multiple: "ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES"] = product.appIcons.alternates
        }
        if product.appIcons.includesAll {
            settings[single: "ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS"] = "YES"
        }
        settings[single: "ASSETCATALOG_COMPILER_STANDALONE_ICON_BEHAVIOR"] = product.appIcons.standaloneIcons.rawValue
    }

    func resourcePhases(
        _ product: ProjectProduct,
        compiled: [URL],
        root: URL,
        project: inout XPIF.Project
    ) -> [XPIF.BuildPhase] {
        let id = product.targetGUID
        var visited = Set(compiled.map(\.path))
        let copied = (product.resources + (product.iconPath.map { [$0] } ?? []))
            .map { URL(fileURLWithPath: $0, relativeTo: root).standardizedFileURL }
            .filter { visited.insert($0.path).inserted }

        var phases: [XPIF.BuildPhase] = []
        if !compiled.isEmpty {
            let files = compiled.enumerated().map { index, url -> XPIF.BuildFile in
                let fileID: XPIF.GUID = "\(id):compiled-resource:\(index)"
                let reference = project.mainGroup.addFileReference { _ in
                    XPIF.FileReference(id: "\(fileID):ref", path: url.path, pathBase: .absolute)
                }
                return .init(id: fileID, fileRef: reference)
            }
            phases.append(.copyBundleResources(.init(id: "\(id):compiled-resources", files: files)))
        }
        if !copied.isEmpty {
            // Copy verbatim, including directory resources, just as the original packer did.
            let files = copied.enumerated().map { index, url -> XPIF.BuildFile in
                var isDirectory: ObjCBool = false
                _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                let fileID: XPIF.GUID = "\(id):resource:\(index)"
                let reference = project.mainGroup.addFileReference { _ in
                    XPIF.FileReference(id: "\(fileID):ref", path: url.path, pathBase: .absolute,
                                       fileType: isDirectory.boolValue ? "folder" : nil)
                }
                return .init(id: fileID, fileRef: reference)
            }
            phases.append(.copyFiles(.init(
                common: .init(id: "\(id):resources", files: files),
                destinationSubfolder: .resources
            )))
        }
        return phases
    }
}
