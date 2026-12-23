import CryptoExtras
import Foundation
import Testing
import X509
@testable import XKit

private func makeInfo(signedBy other: _RSA.Signing.PrivateKey? = nil) throws -> SigningInfo {
    let keypair = try Keypair()
    let name = try DistinguishedName { CommonName("Apple Development: test") }
    let now = Date()
    let raw = try X509.Certificate(
        version: .v3,
        serialNumber: .init(bytes: [3, 0xAB, 1]),
        publicKey: .init((other ?? keypair.raw).publicKey),
        notValidBefore: now,
        notValidAfter: now.addingTimeInterval(3600),
        issuer: name,
        subject: name,
        signatureAlgorithm: .sha256WithRSAEncryption,
        extensions: .init(),
        issuerPrivateKey: .init(other ?? keypair.raw)
    )
    return SigningInfo(privateKey: try keypair.privateKey(), certificate: try XKit.Certificate(raw: raw))
}

@Test func signingIdentitySurvivesTheFile() throws {
    let info = try makeInfo()
    let copy = try SigningInfo(pemRepresentation: info.pemRepresentation())
    #expect(try copy.certificate.data() == info.certificate.data())
    #expect(copy.privateKey.data == info.privateKey.data)
    #expect(copy.certificate.serialNumber() == "03AB01")
}

@Test func signingIdentityNeedsTheMatchingKey() throws {
    let info = try makeInfo(signedBy: Keypair().raw)
    #expect(throws: SigningIdentityFile.Error.keyMismatch) {
        try SigningInfo(pemRepresentation: info.pemRepresentation())
    }
}

@Test func signingIdentityRejectsOtherFiles() throws {
    #expect(throws: SigningIdentityFile.Error.unreadable) { try SigningInfo(pemRepresentation: "not a certificate") }
    let key = String(decoding: try makeInfo().privateKey.data, as: UTF8.self)
    #expect(throws: SigningIdentityFile.Error.unreadable) { try SigningInfo(pemRepresentation: key) }
}

// Made with OpenSSL; the names say what differs. keychain.p12 has the ciphers of Keychain Access, and
// indefinite.p12 is aes.p12 rewritten in BER.
@Test(arguments: ["aes", "keychain", "rc2-128", "no-checksum", "indefinite"])
func signingIdentityFromPKCS12(name: String) throws {
    let file = try pkcs12(name)
    let info = try SigningInfo(file: file, password: "pässword")
    #expect(info.certificate.serialNumber() == "03AB01")
    #expect(try info.certificate.developerIdentity() == "Apple Development: test")
    // What's kept can be exported and read again.
    #expect(try SigningInfo(pemRepresentation: info.pemRepresentation()).privateKey.data == info.privateKey.data)

    #expect(throws: SigningIdentityFile.Error.needsPassword) { try SigningInfo(file: file, password: nil) }
    #expect(throws: SigningIdentityFile.Error.wrongPassword) { try SigningInfo(file: file, password: "password") }
}

@Test(arguments: ["no-password", "plain"])
func signingIdentityFromPKCS12WithoutPassword(name: String) throws {
    let info = try SigningInfo(file: pkcs12(name), password: nil)
    #expect(info.certificate.serialNumber() == "03AB01")
}

@Test func signingIdentityRejectsBrokenPKCS12() throws {
    let file = try pkcs12("aes")
    for size in [1, 2, 60, file.count / 2, file.count - 1] {
        #expect(throws: SigningIdentityFile.Error.self) { try SigningInfo(file: file.prefix(size), password: "pässword") }
    }
    #expect(throws: SigningIdentityFile.Error.unreadable) {
        try SigningInfo(file: makeInfo().certificate.data(), password: nil)
    }
}

private func pkcs12(_ name: String) throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/PKCS12/\(name).p12"))
}
