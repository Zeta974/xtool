import AssetKit
import Foundation
import XUtils

public struct Plan: Sendable {
    public var app: Product
    public var extensions: [Product]

    public var allProducts: [Product] {
        [app] + extensions
    }

    public enum Resource: Codable, Sendable, Hashable {
        case bundle(package: String, target: String)
        case binaryTarget(name: String)
        case library(name: String)
        case root(source: String)
    }

    public struct Product: Sendable {
        public var type: ProductType
        public var product: String
        public var deploymentTarget: String
        public var bundleID: String
        public var infoPlist: [String: any Sendable]
        public var resources: [Resource]
        public var iconPath: String?
        /// The app icon sets to compile from the asset catalogs, for an app without `iconPath`.
        package var appIcons = AppIconSelection()
        public var entitlementsPath: String?
        /// SwiftPM resource bundles of the product's own targets (not its dependencies).
        /// Like resources of an Xcode app target, their asset and string catalogs are also
        /// compiled into the product's main bundle, so `Image("name")` and `Text("key")`
        /// find them without `bundle: .module`.
        public var mainResourceBundles: [String] = []
        /// Swift modules of the product's own targets (not its dependencies), whose App
        /// Intents go into its `Metadata.appintents`, like an Xcode target's sources.
        public var modules: [String] = []
        /// Metal shaders to compile into the product's `default.metallib`.
        public var metalSources: [String] = []
        /// Flags for `metalSources`; `nil` means Xcode's defaults for the configuration.
        public var metalFlags: [String]?

        public var targetName: String {
            "\(self.product)-\(self.type.targetSuffix)"
        }

        public func directory(inApp baseDir: URL) -> URL {
            switch type {
            case .application:
                baseDir
                    .appendingPathComponent(".", isDirectory: true)
            case .appExtension:
                baseDir
                    .appendingPathComponent("PlugIns", isDirectory: true)
                    .appendingPathComponent(product, isDirectory: true)
                    .appendingPathExtension("appex")
            }
        }
    }

    public enum ProductType: Sendable {
        case application
        case appExtension

        var targetSuffix: String {
            switch self {
            case .application: "App"
            case .appExtension: "Extension"
            }
        }

        var fourCharCode: String {
            switch self {
            case .application: "APPL"
            case .appExtension: "XPC!"
            }
        }
    }
}
