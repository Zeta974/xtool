import ConcurrencyExtras
import Dependencies
import Foundation
import SwiftyMobileDevice
import XUtils

/// An app on a device that stops opening when its provisioning profile expires.
public struct ProvisionedApp: Sendable, Identifiable {
    public let bundleID: String
    public let name: String
    /// The newest profile of the app, then those of its extensions
    let profiles: [ProfileIdentity.Profile]

    public var id: String { bundleID }
    public var teamID: String { profiles[0].teamID }
    /// When the first of its parts stops working
    public var expirationDate: Date { profiles.map(\.expirationDate).reduce(.distantFuture, min) }

    struct Installed: Sendable {
        var bundleID: String
        var name: String
        /// Whether it's from TestFlight or the App Store
        var isSignedByApple = false
    }

    /// Finds the profiles of each app. Apps without one are left out, and so are those from TestFlight and
    /// the App Store: they don't use a profile, but one can be left from when the app was installed by a developer.
    static func apps(_ installed: [Installed], profiles: [ProfileIdentity.Profile]) -> [ProvisionedApp] {
        // An extension's bundle ID starts with its app's. So may another app's.
        let bundleIDs = installed.map(\.bundleID).sorted { $0.count > $1.count }
        let newest = Dictionary(profiles.filter { !$0.bundleID.hasSuffix("*") }.map { ($0.bundleID, $0) }) {
            $0.expirationDate < $1.expirationDate ? $1 : $0
        }
        let byApp = Dictionary(grouping: newest.values) { profile in
            bundleIDs.first { profile.bundleID == $0 || profile.bundleID.hasPrefix($0 + ".") }
        }
        return installed.compactMap { app in
            guard !app.isSignedByApple, let main = newest[app.bundleID] else { return nil }
            // All of them were made together, so older ones are of extensions that the app no longer has.
            let oldest = main.expirationDate.addingTimeInterval(-24 * 60 * 60)
            let extensions = (byApp[app.bundleID] ?? [])
                .filter { $0.bundleID != app.bundleID && $0.teamID == main.teamID && $0.expirationDate > oldest }
                .sorted { $0.bundleID < $1.bundleID }
            return ProvisionedApp(bundleID: app.bundleID, name: app.name, profiles: [main] + extensions)
        }
        .sorted { ($0.expirationDate, $0.name) < ($1.expirationDate, $1.name) }
    }
}

/// Gives installed apps new provisioning profiles, so that they open for longer. The apps themselves
/// aren't touched: iOS takes any profile on the device that allows an app and its certificate.
public struct AppRefresher: Sendable {
    public enum Error: LocalizedError, Equatable {
        case certificateGone(app: String)
        case lessAllowed(app: String, [String])

        public var errorDescription: String? {
            switch self {
            case .certificateGone(let app): """
                The certificate that \(app) was signed with was revoked or has expired, so it has to be \
                installed again. That keeps its data.
                """
            case .lessAllowed(let app, let entitlements): """
                Apple's new profile for \(app) doesn't allow \(entitlements.joined(separator: ", ")), so it has \
                to be installed again. That keeps its data.
                """
            }
        }
    }

    struct AppInfo: Decodable {
        var bundleID: String
        var displayName: String?
        var name: String?
        var signer: String?
        var entitlements: Entitlements?

        struct Entitlements: Decodable {
            var isBeta: Bool?

            private enum CodingKeys: String, CodingKey {
                case isBeta = "beta-reports-active"
            }
        }

        var isSignedByApple: Bool {
            entitlements?.isBeta == true
                || ["TestFlight Beta Distribution", "Apple iPhone OS Application Signing"].contains(signer)
        }

        private enum CodingKeys: String, CodingKey, CaseIterable {
            case bundleID = "CFBundleIdentifier"
            case displayName = "CFBundleDisplayName"
            case name = "CFBundleName"
            case signer = "SignerIdentity"
            case entitlements = "Entitlements"
        }

        static let attributes = CodingKeys.allCases.map(\.rawValue)
    }

    @Dependency(\.date.now) private var now

    private let connection: Connection

    public init(connection: Connection) {
        self.connection = connection
    }

    /// The apps with a profile, the first to expire first
    public func apps() async throws -> [ProvisionedApp] {
        let proxy: InstallationProxyClient = try await connection.startClient()
        let found = LockIsolated<Result<[AppInfo], any Swift.Error>>(.success([]))
        try await proxy.browse(
            resultType: AppInfo.self, options: .init(applicationType: "User", returnAttributes: AppInfo.attributes)
        ) { _, _, apps in
            found.withValue { found in found = found.flatMap { known in apps.map { known + $0 } } }
        }
        let installed = try found.value.get().map {
            ProvisionedApp.Installed(
                bundleID: $0.bundleID, name: $0.displayName ?? $0.name ?? $0.bundleID, isSignedByApple: $0.isSignedByApple
            )
        }
        return try await ProvisionedApp.apps(installed, profiles: ProfileManager(connection: connection).profiles())
    }

    /// Returns when the app expires now.
    @discardableResult
    public func refresh(_ app: ProvisionedApp, auth: DeveloperAPIAuthData) async throws -> Date {
        let context = SigningContext(auth: auth)
        // All before the first is installed, so that the app's parts stay together
        let profiles = try await app.profiles.concurrentMap { old in
            try await renew(old, of: app, context: context)
        }
        try Task.checkCancellation()

        let manager = try await ProfileManager(connection: connection)
        // The app's own is the last: until it's there, the app is still listed with the old date.
        for profile in profiles.reversed() { try manager.install(profile) }

        // Only what can't be in use any more
        let bundleIDs = Set(profiles.map(\.bundleID))
        for profile in (try? manager.profiles()) ?? []
        where bundleIDs.contains(profile.bundleID) && profile.expirationDate < now {
            try? manager.remove(profile)
        }
        return profiles.map(\.expirationDate).reduce(.distantFuture, min)
    }

    /// Asks Apple for a new profile like `old`.
    private func renew(
        _ old: ProfileIdentity.Profile, of app: ProvisionedApp, context: SigningContext
    ) async throws -> ProfileIdentity.Profile {
        // The app is signed with one of these, and it doesn't matter who has the key.
        let certificates = old.certificates.compactMap { try? Certificate(data: $0) }
        let fetch = DeveloperServicesFetchProfileOperation(
            context: context, bundleID: old.bundleID, certificates: certificates
        )
        do {
            do {
                let new = try await ProfileIdentity.Profile(data: fetch.perform().data())
                if new.missingEntitlements(from: old).isEmpty { return new }
            } catch DeveloperServicesFetchProfileOperation.Errors.bundleIDNotFound {
                // A free team's app IDs disappear after a week.
            }
            try await register(old, context: context)
            let new = try await ProfileIdentity.Profile(data: fetch.perform().data())
            let missing = new.missingEntitlements(from: old)
            guard missing.isEmpty else { throw Error.lessAllowed(app: app.name, missing) }
            return new
        } catch DeveloperServicesFetchProfileOperation.Errors.certificateNotFound {
            throw Error.certificateGone(app: app.name)
        }
    }

    /// Makes the app ID allow what a profile did.
    private func register(_ profile: ProfileIdentity.Profile, context: SigningContext) async throws {
        let entitlements = try PropertyListDecoder().decode(Entitlements.self, from: profile.entitlements)
        let appID = try await DeveloperServicesRegisterAppOperation(
            context: context, identifier: profile.bundleID,
            name: ProvisioningIdentifiers.appName(
                fromSanitized: ProvisioningIdentifiers.sanitize(identifier: profile.bundleID)
            ),
            entitlements: entitlements
        ).perform()
        let groups = try entitlements.entitlements().lazy.compactMap { $0 as? AppGroupEntitlement }.first?.rawValue ?? []
        guard !groups.isEmpty else { return }
        _ = try await DeveloperServicesAssignAppGroupsOperation(
            context: context, groupIDs: groups, appID: appID
        )?.perform()
    }
}

extension ProfileIdentity.Profile {
    /// What `old` allows and this one doesn't
    func missingEntitlements(from old: Self) -> [String] {
        Set(old.entitlementValues.keys).subtracting(entitlementValues.keys).sorted()
    }

    private var entitlementValues: [String: Any] {
        (try? PropertyListSerialization.propertyList(from: entitlements, format: nil)) as? [String: Any] ?? [:]
    }
}
