import Dependencies
import Foundation
import Testing
@testable import XKit
@testable import XWiFi

private let udid = "00008150-000A1B2C3D4E5F60"

private func withApp<T>(_ info: [String: Any], _ body: (URL) throws -> T) throws -> T {
    let app = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: app) }
    try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
        .write(to: app.appendingPathComponent("Info.plist"))
    return try body(app)
}

private func files(
    _ handover: AppHandover, info: [String: Any], signing: any SigningInfoManager = MemoryBackedSigningInfoManager(),
    pairing: Data? = Data("pairing".utf8)
) throws -> [AppHandoverOperation.File] {
    try withApp(info) { app in
        try withDependencies {
            $0.signingInfoManager = signing
            $0.devicePairingFile = { $0 == udid ? pairing : nil }
        } operation: {
            try AppHandoverOperation(handover: handover, app: app, udid: udid, identityID: "TEAM", deviceName: "Phone").files()
        }
    }
}

@Test func xtoolAppGetsItsSetup() throws {
    let info = try SigningInfo(file: pkcs12("aes"), password: "pässword")
    let sender = MemoryBackedSigningInfoManager()
    try sender.setInfo(info, forIdentityID: "TEAM")
    let sent = try files(.toXTool, info: ["XToolReadsSetup": true], signing: sender)
    #expect(sent.map(\.path) == ["Documents/xtool-setup.plist"])

    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let file = home.appendingPathComponent("Documents/xtool-setup.plist")
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    try #require(sent.first).data.write(to: file)

    let receiver = MemoryBackedSigningInfoManager()
    try withDependencies { $0.signingInfoManager = receiver } operation: {
        let setup = try XToolSetup.receive(in: home)
        #expect(setup?.udid == udid)
        #expect(setup?.deviceName == "Phone")
        #expect(setup?.pairingFile == Data("pairing".utf8))
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(try XToolSetup.receive(in: home) == nil)
    }
    #expect(try receiver.info(forIdentityID: "TEAM")?.certificate.data() == info.certificate.data())
}

@Test func otherAppsOnlyGetWhatWasChosen() throws {
    let sender = MemoryBackedSigningInfoManager()
    try sender.setInfo(SigningInfo(file: pkcs12("aes"), password: "pässword"), forIdentityID: "TEAM")
    let feather = ["CFBundleDisplayName": "Feather"]
    #expect(try files(.toXTool, info: feather, signing: sender).isEmpty)
    #expect(try files(.nothing, info: ["XToolReadsSetup": true], signing: sender).isEmpty)
    // Never the certificate
    #expect(try files(.chosen(certificate: true, pairingFile: true), info: feather, signing: sender)
        == [.init(path: "Documents/pairingFile.plist", data: Data("pairing".utf8))])
    #expect(try files(.chosen(certificate: true, pairingFile: false), info: feather, signing: sender).isEmpty)
    #expect(try files(.chosen(certificate: false, pairingFile: true), info: ["CFBundleName": "SideStore"]).count == 3)
    #expect(try files(.chosen(certificate: false, pairingFile: true), info: feather, pairing: nil).isEmpty)
}
