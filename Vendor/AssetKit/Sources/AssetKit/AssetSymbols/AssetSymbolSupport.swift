/// The fixed parts of `GeneratedAssetSymbols.swift`.
extension AssetSymbolGenerator {
    // MARK: - Names of assets that some devices don't get

    var thinningSection: String {
        let colorResource = resourceType(.color)
        let imageResource = resourceType(.image)
        var parts = ["// MARK: - Thinnable Asset Support -"]
        parts.append(thinnableResource(.color, checks: [
            .appKit: "AppKit.NSColor(named: NSColor.Name(thinnableName), bundle: bundle)",
            .uiKit: "UIKit.UIColor(named: thinnableName, in: bundle, compatibleWith: nil)",
        ]))
        for host in thinnableHosts(colorHosts, isUsed: !colors.isEmpty) {
            let hosts = host.framework == .swiftUI ? [host, .shapeStyle] : [host]
            parts.append(guarded(host.framework, hosts.map { thinnableHost($0, resource: colorResource) }.joined(separator: "\n\n")))
        }
        parts.append(thinnableResource(.image, checks: [
            .appKit: "bundle.image(forResource: NSImage.Name(thinnableName))",
            .uiKit: "UIKit.UIImage(named: thinnableName, in: bundle, compatibleWith: nil)",
        ]))
        for host in thinnableHosts(imageHosts, isUsed: !images.isEmpty) {
            parts.append(guarded(host.framework, thinnableHost(host, resource: imageResource)))
        }
        return parts.joined(separator: "\n\n")
    }

    /// actool leaves only AppKit out when there are no assets of a type.
    private func thinnableHosts(_ hosts: [Host], isUsed: Bool) -> [Host] {
        hosts.filter { frameworks.contains($0.framework) && (isUsed || $0.framework != .appKit) }
    }

    private func guarded(_ framework: Framework, _ code: String) -> String {
        "#if canImport(\(framework.rawValue))\n\(code)\n#endif"
    }

    private func thinnableResource(_ type: AssetSymbolType, checks: [Framework: String]) -> String {
        let platforms: [(framework: Framework, condition: String)] = [(.appKit, "os(macOS)"), (.uiKit, "!os(watchOS)")]
        let branches = platforms.filter { frameworks.contains($0.framework) }.enumerated().map { index, platform in
            """
            #\(index == 0 ? "if" : "elseif") canImport(\(platform.framework.rawValue)) && \(platform.condition)
                    if \(checks[platform.framework] ?? "nil") != nil {
                        self.init(name: thinnableName, bundle: bundle)
                    } else {
                        return nil
                    }

            """
        }.joined()
        let body = branches.isEmpty ? "        return nil" : branches + "#else\n        return nil\n#endif"
        return """
        \(resourceAvailability(type))
        @available(watchOS, unavailable)
        extension \(resourceType(type)) {

            private init?(thinnableName: Swift.String, bundle: Foundation.Bundle) {
        \(body)
            }

        }
        """
    }

    private func thinnableHost(_ host: Host, resource: String) -> String {
        let isClass = host.condition != nil
        let forward = """
                if let resource = thinnableResource {
                    self.init(\(isClass ? "resource: " : "")resource)
                } else {
                    return nil
                }
        """
        let body = host.condition.map { "#if \($0)\n\(forward)\n#else\n        return nil\n#endif" } ?? forward
        return """
        \(availability(host))
        extension \(host.extended) {

            private \(isClass ? "convenience " : "")init?(thinnableResource: \(resource)?) {
        \(body)
            }

        }
        """
    }

    // MARK: - Resource types for systems before iOS 17

    var backwardsSection: String {
        var parts = ["// MARK: - Backwards Deployment Support -", Self.resourceTypes]
        if frameworks.contains(.appKit) { parts.append(guarded(.appKit, Self.appKitInitializers)) }
        if frameworks.contains(.uiKit) { parts.append(guarded(.uiKit, Self.uiKitInitializers)) }
        if frameworks.contains(.swiftUI) { parts.append(guarded(.swiftUI, Self.swiftUIInitializers)) }
        return parts.joined(separator: "\n\n")
    }

    private static let resourceTypes = """
        /// A color resource.
        struct ColorResource: Swift.Hashable, Swift.Sendable {

            /// An asset catalog color resource name.
            fileprivate let name: Swift.String

            /// An asset catalog color resource bundle.
            fileprivate let bundle: Foundation.Bundle

            /// Initialize a `ColorResource` with `name` and `bundle`.
            init(name: Swift.String, bundle: Foundation.Bundle) {
                self.name = name
                self.bundle = bundle
            }

        }

        /// An image resource.
        struct ImageResource: Swift.Hashable, Swift.Sendable {

            /// An asset catalog image resource name.
            fileprivate let name: Swift.String

            /// An asset catalog image resource bundle.
            fileprivate let bundle: Foundation.Bundle

            /// Initialize an `ImageResource` with `name` and `bundle`.
            init(name: Swift.String, bundle: Foundation.Bundle) {
                self.name = name
                self.bundle = bundle
            }

        }
        """

    private static let appKitInitializers = """
        @available(macOS 10.13, *)
        @available(macCatalyst, unavailable)
        extension AppKit.NSColor {

            /// Initialize a `NSColor` with a color resource.
            convenience init(resource: ColorResource) {
                self.init(named: NSColor.Name(resource.name), bundle: resource.bundle)!
            }

        }

        protocol _ACResourceInitProtocol {}
        extension AppKit.NSImage: _ACResourceInitProtocol {}

        @available(macOS 10.7, *)
        @available(macCatalyst, unavailable)
        extension _ACResourceInitProtocol {

            /// Initialize a `NSImage` with an image resource.
            init(resource: ImageResource) {
                self = resource.bundle.image(forResource: NSImage.Name(resource.name))! as! Self
            }

        }
        """

    private static let uiKitInitializers = """
        @available(iOS 11.0, tvOS 11.0, *)
        @available(watchOS, unavailable)
        extension UIKit.UIColor {

            /// Initialize a `UIColor` with a color resource.
            convenience init(resource: ColorResource) {
        #if !os(watchOS)
                self.init(named: resource.name, in: resource.bundle, compatibleWith: nil)!
        #else
                self.init()
        #endif
            }

        }

        @available(iOS 11.0, tvOS 11.0, *)
        @available(watchOS, unavailable)
        extension UIKit.UIImage {

            /// Initialize a `UIImage` with an image resource.
            convenience init(resource: ImageResource) {
        #if !os(watchOS)
                self.init(named: resource.name, in: resource.bundle, compatibleWith: nil)!
        #else
                self.init()
        #endif
            }

        }
        """

    private static let swiftUIInitializers = """
        @available(iOS 13.0, macOS 10.15, tvOS 13.0, watchOS 6.0, *)
        extension SwiftUI.Color {

            /// Initialize a `Color` with a color resource.
            init(_ resource: ColorResource) {
                self.init(resource.name, bundle: resource.bundle)
            }

        }

        @available(iOS 13.0, macOS 10.15, tvOS 13.0, watchOS 6.0, *)
        extension SwiftUI.Image {

            /// Initialize an `Image` with an image resource.
            init(_ resource: ImageResource) {
                self.init(resource.name, bundle: resource.bundle)
            }

        }
        """
}
