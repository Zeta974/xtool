import Foundation
import XKit

/// The capabilities xtool can add, as in Xcode's Signing & Capabilities tab, and what a
/// free team can sign with.
enum EntitlementCatalog {
    struct Capability {
        enum Value {
            /// `true`
            case flag
            /// A fixed value.
            case fixed(any Sendable)
            /// A list of identifiers given on the command line, e.g. app group IDs.
            case list(example: String)
        }

        /// Name used on the command line.
        var name: String
        /// Name shown in Xcode.
        var title: String
        var key: String
        var value: Value

        /// Whether a free team can sign with it.
        var isFree: Bool {
            let sample: any Sendable = switch value {
            case .flag: true
            case .fixed(let fixed): fixed
            case .list(let example): [example]
            }
            return (try? EntitlementCatalog.keysDroppedForFreeTeam([key: sample]))?.isEmpty ?? false
        }
    }

    static let all: [Capability] = [
        Capability(name: "app-groups", title: "App Groups",
                   key: "com.apple.security.application-groups", value: .list(example: "group.com.example.shared")),
        Capability(name: "associated-domains", title: "Associated Domains",
                   key: "com.apple.developer.associated-domains", value: .list(example: "applinks:example.com")),
        Capability(name: "data-protection", title: "Data Protection",
                   key: "com.apple.developer.default-data-protection", value: .fixed("NSFileProtectionComplete")),
        Capability(name: "healthkit", title: "HealthKit", key: "com.apple.developer.healthkit", value: .flag),
        Capability(name: "homekit", title: "HomeKit", key: "com.apple.developer.homekit", value: .flag),
        Capability(name: "increased-memory-limit", title: "Increased Memory Limit",
                   key: "com.apple.developer.kernel.increased-memory-limit", value: .flag),
        Capability(name: "inter-app-audio", title: "Inter-App Audio", key: "inter-app-audio", value: .flag),
        Capability(name: "multipath", title: "Multipath", key: "com.apple.developer.networking.multipath", value: .flag),
        Capability(name: "network-extensions", title: "Network Extensions",
                   key: "com.apple.developer.networking.networkextension", value: .list(example: "packet-tunnel-provider")),
        Capability(name: "push-notifications", title: "Push Notifications", key: "aps-environment", value: .fixed("development")),
        Capability(name: "sign-in-with-apple", title: "Sign in with Apple",
                   key: "com.apple.developer.applesignin", value: .fixed(["Default"])),
        Capability(name: "siri", title: "Siri", key: "com.apple.developer.siri", value: .flag),
        Capability(name: "wireless-accessory", title: "Wireless Accessory Configuration",
                   key: "com.apple.external-accessory.wireless-configuration", value: .flag),
    ]

    static func capability(named name: String) -> Capability? {
        let needle = name.lowercased()
        return all.first { $0.name == needle || $0.key == name || $0.title.lowercased() == needle }
    }

    static func displayName(forKey key: String) -> String {
        all.first { $0.key == key }?.title ?? key
    }

    /// The keys a free team can't sign with, as XKit decides when it provisions the app.
    static func keysDroppedForFreeTeam(_ entitlements: [String: any Sendable]) throws -> [String] {
        let data = try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0)
        return try paidKeys(inPlist: data)
    }

    static func paidKeys(inPlist data: Data) throws -> [String] {
        try PropertyListDecoder().decode(Entitlements.self, from: data).keysDroppedForFreeTeam()
    }
}
