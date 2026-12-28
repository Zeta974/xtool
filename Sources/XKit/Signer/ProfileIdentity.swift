import Dependencies
import Foundation

/// A certificate with provisioning profiles made elsewhere: signs apps without an Apple ID.
public struct ProfileIdentity: Sendable {
    public enum Error: LocalizedError, Equatable {
        case noProfiles
        case unreadableProfile
        case certificateExpired(Date)
        case profileExpired(name: String, Date)
        case certificateNotInProfile(name: String)
        case appStoreProfile(name: String)
        case deviceNotInProfile(name: String, udid: String)
        case invalidApp(String)
        case noProfile(bundleID: String)

        public var errorDescription: String? {
            switch self {
            case .noProfiles: "Signing with a certificate file also needs a provisioning profile (.mobileprovision)."
            case .unreadableProfile: "This isn't a provisioning profile that xtool can read."
            case .certificateExpired(let date): "The certificate expired on \(date.formatted(date: .long, time: .omitted))."
            case .profileExpired(let name, let date):
                "The profile “\(name)” expired on \(date.formatted(date: .long, time: .omitted))."
            case .certificateNotInProfile(let name): "The profile “\(name)” wasn't made for this certificate."
            case .appStoreProfile(let name): """
                The profile “\(name)” is for the App Store. Installing needs a development, ad hoc or enterprise one.
                """
            case .deviceNotInProfile(let name, let udid): """
                This device isn't in the profile “\(name)”. Its owner has to add \(udid) and make the profile again.
                """
            case .invalidApp(let name): "\(name) isn't an app that xtool can sign."
            case .noProfile(let bundleID): """
                None of the profiles fit “\(bundleID)”. Each of the app's extensions needs a profile for its own \
                bundle ID, or one that ends in “*”.
                """
            }
        }
    }

    public struct Profile: Sendable {
        /// The .mobileprovision file
        public let data: Data
        public let name: String
        let uuid: String?
        public let teamID: String
        public let expirationDate: Date
        /// The app ID without its prefix. It ends in "*" if it's for several apps.
        public let bundleID: String
        fileprivate let prefix: String
        fileprivate let devices: Set<String>
        fileprivate let allowsAllDevices: Bool
        let certificates: [Data]
        let entitlements: Data

        public init(data: Data) throws {
            guard let digest = try? Mobileprovision(data: data).digestData() else { throw Error.unreadableProfile }
            try self.init(data: data, digest: digest)
        }

        init(data: Data, digest: Data) throws {
            guard let digest = try? PropertyListSerialization.propertyList(from: digest, format: nil) as? [String: Any],
                  let name = digest["Name"] as? String,
                  let teamID = (digest["TeamIdentifier"] as? [String])?.first,
                  let expirationDate = digest["ExpirationDate"] as? Date,
                  let certificates = digest["DeveloperCertificates"] as? [Data],
                  let entitlements = digest["Entitlements"] as? [String: Any],
                  let appID = entitlements["application-identifier"] as? String,
                  let dot = appID.firstIndex(of: ".")
            else { throw Error.unreadableProfile }
            self.data = data
            self.name = name
            self.uuid = digest["UUID"] as? String
            self.teamID = teamID
            self.expirationDate = expirationDate
            self.bundleID = String(appID[appID.index(after: dot)...])
            self.prefix = String(appID[..<dot])
            self.devices = Set(digest["ProvisionedDevices"] as? [String] ?? [])
            self.allowsAllDevices = digest["ProvisionsAllDevices"] as? Bool ?? false
            self.certificates = certificates
            self.entitlements = try PropertyListSerialization.data(
                fromPropertyList: entitlements, format: .xml, options: 0
            )
        }

        fileprivate func fits(_ bundleID: String) -> Bool {
            Self.allows(self.bundleID, bundleID)
        }

        /// Whether a value in a profile covers one that an app wants. "*" at its end stands for anything.
        fileprivate static func allows(_ pattern: String, _ value: String) -> Bool {
            pattern.hasSuffix("*") ? value.hasPrefix(pattern.dropLast()) : pattern == value
        }
    }

    public let certificate: Certificate
    public let profiles: [Profile]
    private let privateKey: PrivateKey

    var signerIdentity: SignerIdentity { .real(certificate, privateKey) }

    /// `certificate` is a .p12 file, or PEM. Throws ``SigningIdentityFile/Error/needsPassword`` if it can't be
    /// read without a password.
    public init(certificate: Data, password: String? = nil, profiles: [Data]) throws {
        try self.init(
            signingInfo: SigningInfo(file: certificate, password: password),
            profiles: profiles.map(Profile.init(data:))
        )
    }

    init(signingInfo: SigningInfo, profiles: [Profile]) throws {
        guard !profiles.isEmpty else { throw Error.noProfiles }
        let certificate = try signingInfo.certificate.data()
        for profile in profiles where !profile.certificates.contains(certificate) {
            throw Error.certificateNotInProfile(name: profile.name)
        }
        self.certificate = signingInfo.certificate
        self.privateKey = signingInfo.privateKey
        self.profiles = profiles
    }

    /// The certificate and its key as an unencrypted PEM file.
    public func certificateFile() throws -> Data {
        Data(try SigningInfo(privateKey: privateKey, certificate: certificate).pemRepresentation().utf8)
    }

    /// When the first of its parts stops working
    public var expirationDate: Date {
        profiles.map(\.expirationDate).reduce(certificate.expirationDate, min)
    }
}

/// Chooses a profile, bundle ID and entitlements for an app and its extensions.
struct ProfileProvisioningOperation {
    struct Response {
        var provisioningDict: [URL: ProvisioningInfo]
        var leftOut: [String]
    }

    struct Plan {
        struct Item {
            var url: URL
            var bundleID: String
            var profile: ProfileIdentity.Profile
            var entitlements: [String: Any]
        }

        /// The app, then its extensions
        var items: [Item] = []
        /// Entitlements that the app has, but not its profile
        var leftOut: [String] = []
    }

    private struct Bundle {
        var url: URL
        var bundleID: String
        var entitlements: [String: Any]
    }

    @Dependency(\.signer) private var signer
    @Dependency(\.date.now) private var now

    let identity: ProfileIdentity
    let udid: String?
    let app: URL

    func perform() async throws -> Response {
        let plan = try await plan()
        let infos = try plan.items.map { item in
            let entitlements = try PropertyListSerialization.data(
                fromPropertyList: item.entitlements, format: .xml, options: 0
            )
            return (item.url, ProvisioningInfo(
                newBundleID: item.bundleID,
                entitlements: try PropertyListDecoder().decode(Entitlements.self, from: entitlements),
                mobileprovision: try Mobileprovision(data: item.profile.data)
            ))
        }
        return Response(provisioningDict: Dictionary(uniqueKeysWithValues: infos), leftOut: plan.leftOut)
    }

    func plan() async throws -> Plan {
        guard identity.certificate.expirationDate > now else {
            throw ProfileIdentity.Error.certificateExpired(identity.certificate.expirationDate)
        }
        let main = try await bundle(app)
        let (mainProfile, mainID) = try choose(for: main.bundleID)

        var plan = Plan()
        try add(main, profile: mainProfile, bundleID: mainID, to: &plan)
        for url in app.appExtensions {
            let plugin = try await bundle(url)
            // An extension's bundle ID has to start with its app's.
            let bundleID = plugin.bundleID.hasPrefix(main.bundleID + ".")
                ? mainID + plugin.bundleID.dropFirst(main.bundleID.count) : plugin.bundleID
            guard let profile = profile(for: bundleID) else {
                throw ProfileIdentity.Error.noProfile(bundleID: bundleID)
            }
            try add(plugin, profile: profile, bundleID: bundleID, to: &plan)
        }
        plan.leftOut = Set(plan.leftOut).sorted()
        return plan
    }

    /// The profile made for exactly this bundle ID, or else the closest one with a "*".
    private func profile(for bundleID: String) -> ProfileIdentity.Profile? {
        identity.profiles.filter { $0.fits(bundleID) }.max {
            ($0.bundleID.hasSuffix("*") ? 0 : 1, $0.bundleID.count) < ($1.bundleID.hasSuffix("*") ? 0 : 1, $1.bundleID.count)
        }
    }

    private func choose(for bundleID: String) throws -> (ProfileIdentity.Profile, bundleID: String) {
        if let profile = profile(for: bundleID) { return (profile, bundleID) }
        // The app takes the profile's bundle ID. The shortest is the app's, the others are for extensions.
        guard let profile = identity.profiles.min(by: { $0.bundleID.count < $1.bundleID.count }) else {
            throw ProfileIdentity.Error.noProfiles
        }
        guard profile.bundleID.hasSuffix("*") else { return (profile, profile.bundleID) }
        let name = bundleID.split(separator: ".").last ?? "app"
        return (profile, String(profile.bundleID.dropLast()) + name)
    }

    private func bundle(_ url: URL) async throws -> Bundle {
        guard let data = try? Data(contentsOf: url.appendingPathComponent("Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bundleID = info["CFBundleIdentifier"] as? String,
              let executable = info["CFBundleExecutable"] as? String
        else { throw ProfileIdentity.Error.invalidApp(url.lastPathComponent) }
        // Apps without any entitlements are fine.
        let entitlements = try? await signer.analyze(executable: url.appendingPathComponent(executable))
        let values = entitlements.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) }
        return Bundle(url: url, bundleID: bundleID, entitlements: values as? [String: Any] ?? [:])
    }

    private func add(
        _ bundle: Bundle, profile: ProfileIdentity.Profile, bundleID: String, to plan: inout Plan
    ) throws {
        guard profile.expirationDate > now else {
            throw ProfileIdentity.Error.profileExpired(name: profile.name, profile.expirationDate)
        }
        if !profile.allowsAllDevices {
            guard !profile.devices.isEmpty else { throw ProfileIdentity.Error.appStoreProfile(name: profile.name) }
            if let udid, !profile.devices.contains(udid) {
                throw ProfileIdentity.Error.deviceNotInProfile(name: profile.name, udid: udid)
            }
        }
        let (entitlements, leftOut) = try entitlements(of: bundle, profile: profile, bundleID: bundleID)
        plan.leftOut += leftOut
        plan.items.append(.init(url: bundle.url, bundleID: bundleID, profile: profile, entitlements: entitlements))
    }

    /// What the app wants, as far as the profile has it: iOS refuses to install an app with more.
    private func entitlements(
        of bundle: Bundle, profile: ProfileIdentity.Profile, bundleID: String
    ) throws -> (kept: [String: Any], leftOut: [String]) {
        let allowed = try PropertyListSerialization.propertyList(from: profile.entitlements, format: nil)
            as? [String: Any] ?? [:]
        let appID = "\(profile.prefix).\(bundleID)"
        // These come from the profile and not from the app.
        let own = [
            "application-identifier", "com.apple.developer.team-identifier", "get-task-allow", "beta-reports-active",
        ]
        var kept: [String: Any] = ["application-identifier": appID]
        for key in own.dropFirst() { kept[key] = allowed[key] }

        let oldPrefix = (bundle.entitlements["application-identifier"] as? String)?.prefix { $0 != "." }
        func fitting(_ wanted: Any, _ patterns: Any) -> Any? {
            // Many values start with the prefix of the team that signed the app before.
            func fit(_ value: String, _ patterns: [String]) -> String? {
                var candidates = [value, "\(profile.prefix).\(value)"]
                if let oldPrefix, value.hasPrefix("\(oldPrefix).") {
                    candidates.insert(profile.prefix + value.dropFirst(oldPrefix.count), at: 0)
                }
                return candidates.first { value in
                    patterns.contains { ProfileIdentity.Profile.allows($0, value) }
                }
            }
            let list = patterns as? [String] ?? (patterns as? String).map { [$0] }
            switch (wanted, list) {
            case (let wanted as [String], let list?):
                let values = wanted.compactMap { fit($0, list) }
                return values.isEmpty ? nil : values
            case (let wanted as String, let list?):
                // Such as aps-environment, where the profile decides
                return fit(wanted, list) ?? (patterns as? String).flatMap { $0.hasSuffix("*") ? nil : $0 }
            default:
                return patterns
            }
        }
        var leftOut: [String] = []
        for (key, wanted) in bundle.entitlements where !own.contains(key) {
            if let patterns = allowed[key], let value = fitting(wanted, patterns) {
                kept[key] = value
            } else {
                leftOut.append(key)
            }
        }
        let groups = "keychain-access-groups"
        if kept[groups] == nil, let patterns = allowed[groups], let group = fitting([appID], patterns) {
            kept[groups] = group
            leftOut.removeAll { $0 == groups }
        }
        return (kept, leftOut)
    }
}

extension URL {
    /// The extensions inside an app
    var appExtensions: [URL] {
        ["PlugIns", "Extensions"].map(appendingPathComponent).filter(\.dirExists).flatMap { folder in
            folder.implicitContents.filter { $0.pathExtension.lowercased() == "appex" }
        }
    }
}
