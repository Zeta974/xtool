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
