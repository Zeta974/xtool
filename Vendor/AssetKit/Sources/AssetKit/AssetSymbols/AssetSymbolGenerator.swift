import Foundation

/// Writes the files Xcode generates for the assets of a target, like `actool` with
/// `--generate-swift-asset-symbols` and its siblings: Swift names (`Image(.logo)`,
/// `Color(.brand)`), Objective-C constants (`ACImageNameLogo`) and Xcode's index of both.
public struct AssetSymbolGenerator: Sendable {
    /// A UI framework to add `Color.brand` style names to.
    public enum Framework: String, Sendable, Hashable, CaseIterable {
        case appKit = "AppKit"
        case uiKit = "UIKit"
        case swiftUI = "SwiftUI"
    }

    /// Where the generated Swift code looks for the assets.
    public enum ResourceBundle: Sendable, Hashable {
        /// `Bundle.module` when compiled in a Swift package, else the bundle the code is in.
        case automatic
        /// The bundle the code is in, for code of an Xcode target that's compiled as a package.
        case containingBundle
    }

    /// `ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS`.
    public var generatesExtensions: Bool
    /// `ASSETCATALOG_COMPILER_GENERATE_ASSET_SYMBOL_FRAMEWORKS`. Empty means all of them.
    public var frameworks: Set<Framework>
    /// `ASSETCATALOG_COMPILER_GENERATE_ASSET_SYMBOL_WARNINGS`.
    public var generatesWarnings: Bool
    /// `ASSETCATALOG_COMPILER_GENERATE_ASSET_SYMBOL_BACKWARDS_DEPLOYMENT_SUPPORT`.
    /// Nil decides by deployment target: the resource types come with iOS 17.
    public var supportsBackwardsDeployment: Bool?
    public var resourceBundle: ResourceBundle
    public var bundleIdentifier: String

    let deploymentTarget: Int
    let colors: [AssetSymbolSource]
    let images: [AssetSymbolSource]

    /// - Parameter targetDevices: The devices compiled for, like `--target-device`.
    ///   Empty compiles for iPhone and iPad.
    public init(
        catalogs: [URL],
        deploymentTarget: String,
        targetDevices: Set<TargetDevice> = [],
        bundleIdentifier: String,
        generatesExtensions: Bool = false,
        frameworks: Set<Framework> = [],
        generatesWarnings: Bool = true,
        supportsBackwardsDeployment: Bool? = nil,
        resourceBundle: ResourceBundle = .automatic
    ) throws {
        self.deploymentTarget = deploymentTarget.split(separator: ".").first.flatMap { Int($0) } ?? 0
        self.bundleIdentifier = bundleIdentifier
        self.generatesExtensions = generatesExtensions
        self.frameworks = frameworks.isEmpty ? Set(Framework.allCases) : frameworks
        self.generatesWarnings = generatesWarnings
        self.supportsBackwardsDeployment = supportsBackwardsDeployment
        self.resourceBundle = resourceBundle
        let devices = targetDevices.isEmpty ? Set(TargetDevice.allCases) : targetDevices
        let sources = try catalogs.flatMap { try AssetSymbolSource.load(catalog: $0, targetDevices: devices) }
        // Assets with the same name in several catalogs are one to the app.
        func unique(_ type: AssetSymbolType) -> [AssetSymbolSource] {
            var images: Set<String> = []
            var symbolSets: Set<String> = []
            return sources.filter {
                guard $0.type == type else { return false }
                return $0.isSymbolSet ? symbolSets.insert($0.name).inserted : images.insert($0.name).inserted
            }
        }
        colors = unique(.color)
        images = unique(.image)
    }

    /// Whether the catalogs have anything that gets a name.
    public var isEmpty: Bool { colors.isEmpty && images.isEmpty }
}

enum AssetSymbolType: String {
    case color
    case image
}
