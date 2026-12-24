import Foundation
import DeveloperAPI

/// What a team has in Apple's developer portal, in plain types for showing in a UI.
public struct SigningAssets: Sendable {
    public struct Certificate: Sendable, Hashable, Identifiable {
        public var id: String
        public var name: String
        public var serialNumber: String?
        public var expirationDate: Date?
    }

    public struct AppID: Sendable, Hashable, Identifiable {
        public var id: String
        public var name: String
        public var bundleID: String
    }

    public struct RegisteredDevice: Sendable, Hashable, Identifiable {
        public var id: String
        public var name: String
        public var udid: String
        public var model: String?
    }

    public struct Profile: Sendable, Hashable, Identifiable {
        public var id: String
        public var name: String
        public var expirationDate: Date?
    }

    public var certificates: [Certificate]
    public var appIDs: [AppID]
    public var devices: [RegisteredDevice]
    public var profiles: [Profile]

    /// Reads the team's certificates, app IDs, devices and profiles.
    public static func fetch(auth: DeveloperAPIAuthData) async throws -> SigningAssets {
        let client = DeveloperAPIClient(auth: auth)
        async let certificates = DeveloperAPIPages(\.links.next) {
            try await client.certificatesGetCollection().ok.body.json
        }.map(\.data).reduce(into: [], +=)
        async let bundleIDs = DeveloperAPIPages(\.links.next) {
            try await client.bundleIdsGetCollection().ok.body.json
        }.map(\.data).reduce(into: [], +=)
        async let devices = DeveloperAPIPages(\.links.next) {
            try await client.devicesGetCollection().ok.body.json
        }.map(\.data).reduce(into: [], +=)
        async let profiles = DeveloperAPIPages(\.links.next) {
            try await client.profilesGetCollection().ok.body.json
        }.map(\.data).reduce(into: [], +=)

        return try await SigningAssets(
            certificates: certificates.map(Certificate.init),
            appIDs: bundleIDs.map {
                AppID(
                    id: $0.id,
                    name: $0.attributes?.name ?? $0.id,
                    bundleID: $0.attributes?.identifier ?? ""
                )
            },
            devices: devices.map {
                RegisteredDevice(
                    id: $0.id,
                    name: $0.attributes?.name ?? $0.id,
                    udid: $0.attributes?.udid ?? "",
                    model: $0.attributes?.model
                )
            },
            profiles: profiles.map {
                Profile(
                    id: $0.id,
                    name: $0.attributes?.name ?? $0.id,
                    expirationDate: $0.attributes?.expirationDate
                )
            }
        )
    }
}

extension SigningAssets.Certificate {
    public init(_ certificate: DeveloperServicesCertificate) {
        self.init(
            id: certificate.id,
            name: certificate.attributes?.name ?? certificate.id,
            serialNumber: certificate.attributes?.serialNumber,
            expirationDate: certificate.attributes?.expirationDate
        )
    }
}
