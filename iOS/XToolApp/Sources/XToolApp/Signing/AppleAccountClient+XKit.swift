#if canImport(XKit)
import Dependencies
import Foundation
import XKit
import XWiFi

extension DependencyValues {
    /// XKit keeps its secrets (the anisette identity, signing keys) in the Keychain here,
    /// rather than in files as on Linux.
    mutating func useKeychainForXKit() {
        keyValueStorage = KeychainStorage(service: "sh.xtool.ios.signing")
        anisetteDataProvider = AnisetteClient.provider
        devicePairingFile = { WiFiDeviceServer.pairingFile(udid: $0) }
    }
}

extension AppleAccount {
    var loginToken: DeveloperServicesLoginToken {
        DeveloperServicesLoginToken(adsid: adsid, token: token, expiry: expiresAt)
    }

    func authData() throws -> DeveloperAPIAuthData {
        guard let team else { throw NoTeam() }
        return .xcode(XcodeAuthData(loginToken: loginToken, teamID: .init(rawValue: team.id)))
    }

    struct NoTeam: LocalizedError {
        var errorDescription: String? { String(localized: "Pick a team in Settings › Signing accounts first.") }
    }
}

extension AppSigner {
    func identity() throws -> IntegratedInstaller.Identity {
        switch self {
        case .account(let account): .developerServices(try account.authData())
        case .certificate(let certificate): .profiles(try ProfileIdentity(
            certificate: certificate.certificate, profiles: certificate.profiles
        ))
        }
    }
}

private final class CodePrompt: TwoFactorAuthDelegate {
    let ask: @Sendable () async -> String?
    init(ask: @escaping @Sendable () async -> String?) { self.ask = ask }
    func fetchCode() async -> String? { await ask() }
}

extension AppleAccountClient {
    static let xkit = AppleAccountClient(
        signIn: { appleID, password, code in
            let prompt = CodePrompt(ask: code)
            try await AnisetteClient.provider.replaceOutdatedDevice()
            let token = try await DeveloperServicesLoginManager().logIn(
                withUsername: appleID, password: password, twoFactorDelegate: prompt
            )
            return AppleAccount(
                appleID: appleID, adsid: token.adsid, token: token.token, expiresAt: token.expiry
            )
        },
        teams: { account in
            try await DeveloperServicesClient(loginToken: account.loginToken)
                .send(DeveloperServicesListTeamsRequest())
                .map { AppleTeam(id: $0.id.rawValue, name: $0.name, isFree: $0.isFree) }
        },
        overview: { account in
            let assets = try await SigningAssets.fetch(auth: account.authData())
            return SigningOverview(
                certificates: assets.certificates.map(SigningAsset.init),
                appIDs: assets.appIDs.map { SigningAsset(id: $0.id, name: $0.name, detail: $0.bundleID) },
                devices: assets.devices.map { device in
                    SigningAsset(
                        id: device.id, name: device.name,
                        detail: [device.model, device.udid].compactMap { $0 }.joined(separator: " · ")
                    )
                },
                profiles: assets.profiles.map {
                    SigningAsset(id: $0.id, name: $0.name, expiresAt: $0.expirationDate)
                }
            )
        },
        importCertificate: { file, password, account in
            do {
                try await SigningIdentityFile(auth: account.authData()).import(file, password: password)
            } catch SigningIdentityFile.Error.needsPassword {
                throw CertificateNeedsPassword()
            }
        },
        readCertificate: { file, password, profiles in
            do {
                let identity = try ProfileIdentity(certificate: file, password: password, profiles: profiles)
                return ProfileCertificate(
                    name: try identity.certificate.developerIdentity(),
                    expiresAt: identity.expirationDate,
                    bundleIDs: identity.profiles.map(\.bundleID),
                    certificate: try identity.certificateFile(),
                    profiles: profiles
                )
            } catch SigningIdentityFile.Error.needsPassword {
                throw CertificateNeedsPassword()
            }
        },
        resetDevice: {
            @Dependency(\.anisetteDataProvider) var anisette
            await anisette.resetProvisioning()
        }
    )
}

extension SigningAsset {
    init(_ certificate: SigningAssets.Certificate) {
        self.init(
            id: certificate.id, name: certificate.name,
            detail: certificate.serialNumber, expiresAt: certificate.expirationDate
        )
    }
}
#endif
