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
/// The file is PEM: the certificate, then its unencrypted private key. A .p12 file, as Keychain Access
/// exports it, can be imported too.
public struct SigningIdentityFile: Sendable {
    public enum Error: LocalizedError {
        case unreadable
        case needsPassword
        case wrongPassword
        case keyMismatch
        case distribution
        case nothingToExport
        case notActive

        public var errorDescription: String? {
            switch self {
            case .unreadable: """
                This isn't a signing certificate that xtool can read. It needs a .p12 file, or a file from \
                `xtool ds certificates export`, with a certificate and its private key.
                """
            case .needsPassword: "This .p12 file has a password."
            case .wrongPassword: "That's not the password of this .p12 file."
            case .keyMismatch: "The private key in this file doesn't belong to its certificate."
            case .distribution: """
                This is a distribution certificate. Installing apps on your own devices needs a development one.
                """
            case .nothingToExport: """
                This xtool has no signing certificate for the team yet. Sign an app with it first, e.g. with `xtool dev`.
                """
            case .notActive: """
                This certificate isn't one of the team's active certificates. It was revoked, has expired, or belongs \
                to another team. If it came from another xtool, sign an app there, then export it again.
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

    /// Signs with the identity in `data` from now on. Throws `needsPassword` if it can't be read without one.
    @discardableResult
    public func `import`(_ data: Data, password: String? = nil) async throws -> Certificate {
        let info = try SigningInfo(file: data, password: password)
        guard try !info.certificate.developerIdentity().contains("Distribution") else { throw Error.distribution }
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
    /// From a .p12 or PEM file
    init(file: Data, password: String?) throws {
        // PEM is text; DER and BER start with a sequence.
        guard file.first == 0x30 else {
            try self.init(pemRepresentation: String(decoding: file, as: UTF8.self))
            return
        }
        let contents: PKCS12
        do {
            contents = try PKCS12(file, password: password ?? "")
        } catch PKCS12.Error.wrongPassword {
            throw password == nil ? SigningIdentityFile.Error.needsPassword : .wrongPassword
        } catch {
            throw SigningIdentityFile.Error.unreadable
        }
        let certificates = contents.certificates.compactMap { try? Certificate(data: $0) }
        let keys = contents.privateKeys.compactMap { try? _RSA.Signing.PrivateKey(derRepresentation: $0) }
        guard !certificates.isEmpty, !keys.isEmpty else { throw SigningIdentityFile.Error.unreadable }
        // The file can also hold Apple's own certificates, which come without keys.
        for key in keys {
            let publicKey = X509.Certificate.PublicKey(key.publicKey)
            guard let certificate = certificates.first(where: { $0.raw.publicKey == publicKey }) else { continue }
            self.init(privateKey: PrivateKey(data: Data(key.pemRepresentation.utf8)), certificate: certificate)
            return
        }
        throw SigningIdentityFile.Error.keyMismatch
    }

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
