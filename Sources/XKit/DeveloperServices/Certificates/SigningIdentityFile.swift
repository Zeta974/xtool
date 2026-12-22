import Foundation
import CryptoExtras
import DeveloperAPI
import Dependencies
import SwiftASN1
import X509

/// Moves a signing identity (certificate and private key) between copies of xtool.
///
/// A free team has room for one tool's certificate: each copy of xtool that makes its own
/// revokes the others', and apps signed with those stop opening. With the same identity on
/// both sides there is nothing to revoke.
///
/// The file is PEM: the certificate, then its unencrypted private key.
public struct SigningIdentityFile: Sendable {
    public enum Error: LocalizedError {
        case unreadable
        case keyMismatch
        case nothingToExport
        case notActive

        public var errorDescription: String? {
            switch self {
            case .unreadable: """
                This isn't a signing certificate file from xtool: it needs one certificate and its private key.
                """
            case .keyMismatch: "The private key in this file doesn't belong to its certificate."
            case .nothingToExport: """
                This xtool has no signing certificate for the team yet. Sign an app with it first, e.g. with `xtool dev`.
                """
            case .notActive: """
                This certificate isn't one of the team's active certificates. It was revoked, has expired, or belongs \
                to another team. Sign an app with the xtool it came from, then export it again.
                """
            }
        }
    }

    public let auth: DeveloperAPIAuthData

    @Dependency(\.signingInfoManager) private var signingInfoManager

    public init(auth: DeveloperAPIAuthData) {
        self.auth = auth
    }

    /// The identity this copy of xtool signs with.
    public func export() async throws -> Data {
        guard let info = try signingInfoManager.info(forIdentityID: auth.identityID) else {
            throw Error.nothingToExport
        }
        try await checkActive(info.certificate)
        return Data(try info.pemRepresentation().utf8)
    }

    /// Signs with the identity in `data` from now on.
    @discardableResult
    public func `import`(_ data: Data) async throws -> Certificate {
        let info = try SigningInfo(pemRepresentation: String(decoding: data, as: UTF8.self))
        try await checkActive(info.certificate)
        try signingInfoManager.setInfo(info, forIdentityID: auth.identityID)
        return info.certificate
    }

    private func checkActive(_ certificate: Certificate) async throws {
        let client = DeveloperAPIClient(auth: auth)
        let certificates = try await DeveloperAPIPages(\.links.next) {
            try await client.certificatesGetCollection().ok.body.json
        }.map(\.data).reduce(into: [], +=)
        guard certificates.contains(where: {
            $0.attributes?.serialNumber.map(certificate.hasSerialNumber) == true
                && ($0.attributes?.expirationDate).map { $0 > Date() } != false
        }) else { throw Error.notActive }
    }
}

extension SigningInfo {
    init(pemRepresentation: String) throws {
        guard let documents = try? PEMDocument.parseMultiple(pemString: pemRepresentation),
              let certificateDocument = documents.first(where: { $0.discriminator == "CERTIFICATE" }),
              let keyDocument = documents.first(where: { $0.discriminator.hasSuffix("PRIVATE KEY") }),
              let certificate = try? Certificate(data: Data(certificateDocument.derBytes)),
              let key = try? _RSA.Signing.PrivateKey(pemRepresentation: keyDocument.pemString)
        else { throw SigningIdentityFile.Error.unreadable }
        guard certificate.raw.publicKey == X509.Certificate.PublicKey(key.publicKey) else {
            throw SigningIdentityFile.Error.keyMismatch
        }
        self.init(privateKey: PrivateKey(data: Data(key.pemRepresentation.utf8)), certificate: certificate)
    }

    func pemRepresentation() throws -> String {
        let certificate = PEMDocument(type: "CERTIFICATE", derBytes: Array(try certificate.data()))
        return certificate.pemString + "\n" + String(decoding: privateKey.data, as: UTF8.self) + "\n"
    }
}
