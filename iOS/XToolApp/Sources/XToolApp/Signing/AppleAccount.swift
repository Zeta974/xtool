import Dependencies
import Foundation

/// The Apple ID that signs apps, and the team it signs with.
struct AppleAccount: Codable, Hashable, Sendable, Identifiable {
    var appleID: String
    var adsid: String
    var token: String
    var expiresAt: Date
    var team: AppleTeam?

    /// Stays the same when the person changes the account's email address.
    var id: String { adsid }
    var isExpired: Bool { expiresAt < .now }
}

struct AppleTeam: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var isFree: Bool

    var kind: String {
        isFree ? String(localized: "Free") : String(localized: "Apple Developer Program")
    }
}

/// A certificate with its provisioning profiles, which signs without an Apple ID.
struct ProfileCertificate: Codable, Hashable, Sendable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var expiresAt: Date
    /// What the profiles are for; "*" at the end stands for anything.
    var bundleIDs: [String]
    /// With its private key, as PEM
    var certificate: Data
    /// The .mobileprovision files
    var profiles: [Data]
}

/// Who signs an app
enum AppSigner: Hashable, Sendable {
    case account(AppleAccount)
    case certificate(ProfileCertificate)

    var isReady: Bool {
        switch self {
        case .account(let account): account.team != nil
        case .certificate: true
        }
    }
}

/// A certificate, app ID, device or profile of a team, as the Signing screen lists them.
struct SigningAsset: Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var detail: String?
    var expiresAt: Date?
}

struct SigningOverview: Hashable, Sendable {
    var certificates: [SigningAsset] = []
    var appIDs: [SigningAsset] = []
    var devices: [SigningAsset] = []
    var profiles: [SigningAsset] = []
}

/// Signs in to Apple and reads the account's teams, through XKit.
struct AppleAccountClient: Sendable {
    /// Signs in with a password. `code` is asked for the two-factor code; nil cancels.
    var signIn: @Sendable (
        _ appleID: String,
        _ password: String,
        _ code: @escaping @Sendable () async -> String?
    ) async throws -> AppleAccount
    var teams: @Sendable (AppleAccount) async throws -> [AppleTeam]
    var overview: @Sendable (AppleAccount) async throws -> SigningOverview
    /// Signs with the certificate and key in a .p12 file, or one from `xtool ds certificates export`,
    /// from now on. Throws ``CertificateNeedsPassword`` if there's a password to ask for.
    var importCertificate: @Sendable (_ file: Data, _ password: String?, AppleAccount) async throws -> Void
    /// Reads a .p12 file and the profiles made for it. Throws ``CertificateNeedsPassword`` like the above.
    var readCertificate: @Sendable (
        _ file: Data, _ password: String?, _ profiles: [Data]
    ) throws -> ProfileCertificate
    /// Forgets the "virtual Mac" Apple sees, so the next sign-in starts over (and asks for a code).
    var resetDevice: @Sendable () async -> Void
}

struct CertificateNeedsPassword: Error {}

/// XKit isn't in this build of the app: Xcode 26 can't link its signing library, so only builds
/// made with xtool (or Xcode 27) have it.
struct SigningUnavailable: LocalizedError {
    static let message = String(localized: """
    This build of the app can't sign or install apps. Build it with xtool (xtool dev) instead of Xcode 26.
    """)
    var errorDescription: String? { Self.message }
}

extension AppleAccountClient {
    static let unavailable = AppleAccountClient(
        signIn: { _, _, _ in throw SigningUnavailable() },
        teams: { _ in throw SigningUnavailable() },
        overview: { _ in throw SigningUnavailable() },
        importCertificate: { _, _, _ in throw SigningUnavailable() },
        readCertificate: { _, _, _ in throw SigningUnavailable() },
        resetDevice: {}
    )
}

extension AppleAccountClient: DependencyKey {
    static let liveValue: AppleAccountClient = {
        #if canImport(XKit)
        .xkit
        #else
        .unavailable
        #endif
    }()
}

extension DependencyValues {
    var appleAccounts: AppleAccountClient {
        get { self[AppleAccountClient.self] }
        set { self[AppleAccountClient.self] = newValue }
    }
}

extension Error {
    /// A message worth showing: many of XKit's errors describe themselves but aren't `LocalizedError`s,
    /// and for those `localizedDescription` only gives a type name and a number.
    var userMessage: String {
        if let localized = self as? any LocalizedError, let description = localized.errorDescription {
            return description
        }
        if self is CancellationError { return String(localized: "Stopped.") }
        // Apple's own errors come with a message for people.
        if type(of: self) is NSError.Type || self is URLError || self is CocoaError || self is POSIXError {
            return localizedDescription
        }
        return String(describing: self)
    }
}
