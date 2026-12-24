import AssetKit
import Foundation
import XcodeProjects

// Names of assets in code: `Image(.logo)`, `Color(.brand)`, `ACImageNameLogo`. Xcode has actool
// write them to `GeneratedAssetSymbols.swift` and `.h` and compiles them into the target.

extension XcodeProjectPlanner {
    static let assetSymbolsFileName = "GeneratedAssetSymbols"

    /// The names of the target's assets, or nil if it has no asset catalogs or turned them off.
    func assetSymbols(of module: Module) -> AssetSymbolGenerator? {
        let settings = module.settings
        let catalogs = module.target.resources.map(\.source).filter { $0.pathExtension == "xcassets" }
        guard !catalogs.isEmpty, settings["ASSETCATALOG_COMPILER_GENERATE_ASSET_SYMBOLS"] != "NO" else { return nil }
        let prefix = "ASSETCATALOG_COMPILER_GENERATE_ASSET_SYMBOL_"
        let families = settings["TARGETED_DEVICE_FAMILY"] ?? "1,2"
        var devices: Set<TargetDevice> = []
        if families.contains("1") { devices.insert(.iphone) }
        if families.contains("2") { devices.insert(.ipad) }
        let frameworks = Self.settingWords(settings[prefix + "FRAMEWORKS"])
            .compactMap { AssetSymbolGenerator.Framework(rawValue: $0) }
        let backwards = settings[prefix + "BACKWARDS_DEPLOYMENT_SUPPORT"] ?? ""
        do {
            return try AssetSymbolGenerator(
                catalogs: catalogs,
                deploymentTarget: settings["IPHONEOS_DEPLOYMENT_TARGET"] ?? "16.0",
                targetDevices: devices,
                bundleIdentifier: module.bundleID,
                generatesExtensions: settings["ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS"] == "YES",
                frameworks: Set(frameworks),
                generatesWarnings: settings[prefix + "WARNINGS"] != "NO",
                supportsBackwardsDeployment: backwards.isEmpty ? nil : backwards == "YES",
                // The target is compiled as a Swift package, but its assets aren't in one's bundle.
                resourceBundle: .containingBundle
            )
        } catch {
            warn("""
            Can't generate Swift names (like Image(.logo)) for the assets of '\(module.target.name)': \
            \(error)
            """)
            return nil
        }
    }

    /// The app icons the target's build settings name.
    func appIcons(of module: Module) -> PackSchemaBase.AppIcons {
        func value(_ name: String) -> String? {
            module.settings["ASSETCATALOG_COMPILER_" + name].flatMap { $0.isEmpty ? nil : $0 }
        }
        return PackSchemaBase.AppIcons(
            primary: value("APPICON_NAME"),
            alternates: Self.settingWords(value("ALTERNATE_APPICON_NAMES")),
            includeAll: value("INCLUDE_ALL_APPICON_ASSETS") == "YES",
            standalone: value("STANDALONE_ICON_BEHAVIOR")
        )
    }

    /// Where a target's C-family code finds `GeneratedAssetSymbols.h`.
    func assetSymbolsHeaderDirectory(for module: Module) -> URL? {
        guard module.hasClangCode, module.target.resources.contains(where: { $0.source.pathExtension == "xcassets" })
        else { return nil }
        return outputDirectory.appendingPathComponent("Support/Clang/\(module.name)-asset-symbols")
    }

    /// Writes the names for Swift into `directory`, and the ones for Objective-C where the
    /// target's C-family code finds them.
    func writeAssetSymbols(of module: Module, into directory: URL) throws {
        guard let symbols = assetSymbols(of: module) else { return }
        if module.hasSwift {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(symbols.swiftSource().utf8)
                .write(to: directory.appendingPathComponent("\(Self.assetSymbolsFileName).swift"))
        }
        if let directory = assetSymbolsHeaderDirectory(for: module) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(symbols.objectiveCHeader().utf8)
                .write(to: directory.appendingPathComponent("\(Self.assetSymbolsFileName).h"))
        }
    }
}
