import Dependencies
import Foundation
import Testing
@testable import XKit

private struct StubSigner: Signer {
    /// By the executable's name
    var entitlements: [String: [String: any Sendable]]

    func sign(
        app: URL, identity: SignerIdentity, entitlementMapping: [URL: Data], deep: Bool,
        progress: @escaping @Sendable (Double?) -> Void
    ) async throws {}

    func analyze(executable: URL) async throws -> Data? {
        try entitlements[executable.lastPathComponent].map {
            try PropertyListSerialization.data(fromPropertyList: $0, format: .xml, options: 0)
        }
    }
}

private final class Fixture {
    let info: SigningInfo
    private let folder: URL
    var app: URL { folder.appendingPathComponent("Test.app") }

    deinit { try? FileManager.default.removeItem(at: folder) }

    init(bundles: [String: String]) throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/PKCS12/plain.p12")
        info = try SigningInfo(file: Data(contentsOf: file), password: nil)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ProfileIdentity-\(UUID())")
        for (path, bundleID) in bundles {
            let bundle = app.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
            let name = path.isEmpty ? "Test" : bundle.deletingPathExtension().lastPathComponent
            try PropertyListSerialization.data(
                fromPropertyList: ["CFBundleIdentifier": bundleID, "CFBundleExecutable": name], format: .xml, options: 0
            ).write(to: bundle.appendingPathComponent("Info.plist"))
        }
    }

    func profile(
        _ bundleID: String, devices: [String]? = ["DEVICE"], all: Bool = false, certificate: Data? = nil,
        expires: Date = .distantFuture, entitlements: [String: Any] = [:]
    ) throws -> ProfileIdentity.Profile {
        var digest: [String: Any] = [
            "Name": bundleID, "TeamIdentifier": ["TEAM"], "ExpirationDate": expires,
            "DeveloperCertificates": [try certificate ?? info.certificate.data()],
            "Entitlements": [
                "application-identifier": "PREFIX.\(bundleID)", "com.apple.developer.team-identifier": "TEAM",
                "get-task-allow": true, "keychain-access-groups": ["PREFIX.*"],
            ].merging(entitlements) { $1 },
        ]
        digest["ProvisionedDevices"] = devices
        if all { digest["ProvisionsAllDevices"] = true }
        // In place of a signed file, which only Apple can make
        let data = try PropertyListSerialization.data(fromPropertyList: digest, format: .xml, options: 0)
        return try .init(data: data, digest: data)
    }

    func plan(
        _ profiles: [ProfileIdentity.Profile], entitlements: [String: [String: any Sendable]] = [:]
    ) async throws -> ProfileProvisioningOperation.Plan {
        let identity = try ProfileIdentity(signingInfo: info, profiles: profiles)
        return try await withDependencies {
            $0.signer = StubSigner(entitlements: entitlements)
            $0.date = .constant(Date())
        } operation: {
            try await ProfileProvisioningOperation(identity: identity, udid: "DEVICE", app: app).plan()
        }
    }
}

@Test func profileKeepsTheBundleIDItCovers() async throws {
    let fixture = try Fixture(bundles: ["": "com.app", "PlugIns/Widget.appex": "com.app.widget"])
    let plan = try await fixture.plan([fixture.profile("*"), fixture.profile("com.app")])
    let ids = Dictionary(uniqueKeysWithValues: plan.items.map { ($0.url.lastPathComponent, $0) })
    #expect(ids["Test.app"]?.bundleID == "com.app")
    #expect(ids["Test.app"]?.profile.name == "com.app")
    #expect(ids["Widget.appex"]?.bundleID == "com.app.widget")
    #expect(ids["Widget.appex"]?.profile.name == "*")
}

@Test func appTakesTheProfilesBundleID() async throws {
    let fixture = try Fixture(bundles: ["": "com.app", "PlugIns/Widget.appex": "com.app.widget"])
    let plan = try await fixture.plan([fixture.profile("org.mine.widget"), fixture.profile("org.mine")])
    #expect(Set(plan.items.map(\.bundleID)) == ["org.mine", "org.mine.widget"])

    let other = try await Fixture(bundles: ["": "com.app"]).plan([fixture.profile("org.mine.*")])
    #expect(other.items.map(\.bundleID) == ["org.mine.app"])

    await #expect(throws: ProfileIdentity.Error.noProfile(bundleID: "org.mine.widget")) {
        _ = try await fixture.plan([fixture.profile("org.mine")])
    }
}

@Test func onlyEntitlementsInTheProfileAreKept() async throws {
    let fixture = try Fixture(bundles: ["": "com.app"])
    let profile = try fixture.profile("com.app", entitlements: [
        "aps-environment": "production",
        "com.apple.security.application-groups": ["group.mine"],
        "com.apple.developer.associated-domains": "*",
        "com.apple.developer.healthkit": true,
    ])
    let plan = try await fixture.plan([profile], entitlements: ["Test": [
        "application-identifier": "OLD.com.app",
        "keychain-access-groups": ["OLD.com.app", "OLD.shared"],
        "aps-environment": "development",
        "com.apple.security.application-groups": ["group.mine", "group.other"],
        "com.apple.developer.associated-domains": ["applinks:app.com"],
        "com.apple.developer.nfc.readersession.formats": ["TAG"],
    ]])
    let entitlements = try #require(plan.items.first?.entitlements as? NSDictionary)
    #expect(entitlements == [
        "application-identifier": "PREFIX.com.app",
        "com.apple.developer.team-identifier": "TEAM",
        "get-task-allow": true,
        "keychain-access-groups": ["PREFIX.com.app", "PREFIX.shared"],
        "aps-environment": "production",
        "com.apple.security.application-groups": ["group.mine"],
        "com.apple.developer.associated-domains": ["applinks:app.com"],
    ] as NSDictionary)
    #expect(plan.leftOut == ["com.apple.developer.nfc.readersession.formats"])

    // An app without entitlements still gets its own keychain group.
    let bare = try await fixture.plan([profile]).items.first?.entitlements["keychain-access-groups"] as? [String]
    #expect(bare == ["PREFIX.com.app"])
}

@Test func unusableProfilesAreRefused() async throws {
    let fixture = try Fixture(bundles: ["": "com.app"])
    func expect(_ error: ProfileIdentity.Error, _ profile: ProfileIdentity.Profile) async {
        await #expect(throws: error) { _ = try await fixture.plan([profile]) }
    }
    try await expect(.deviceNotInProfile(name: "*", udid: "DEVICE"), fixture.profile("*", devices: ["OTHER"]))
    try await expect(.appStoreProfile(name: "*"), fixture.profile("*", devices: nil))
    try await expect(.certificateNotInProfile(name: "*"), fixture.profile("*", certificate: Data([1])))
    try await expect(.profileExpired(name: "*", .distantPast), fixture.profile("*", expires: .distantPast))
    let enterprise = try await fixture.plan([fixture.profile("*", devices: nil, all: true)])
    #expect(enterprise.items.count == 1)
    #expect(throws: ProfileIdentity.Error.noProfiles) { try ProfileIdentity(signingInfo: fixture.info, profiles: []) }
    #expect(throws: ProfileIdentity.Error.unreadableProfile) { try ProfileIdentity.Profile(data: Data("no".utf8)) }
}

@Test func signsForTheRunningAppWithItsOwnCertificate() throws {
    let fixture = try Fixture(bundles: [:])
    let signing = MemoryBackedSigningInfoManager()
    try signing.setInfo(fixture.info, forIdentityID: "TEAM")
    try withDependencies {
        $0.signingInfoManager = signing
    } operation: {
        _ = try RunningAppSigner(profile: fixture.profile("app"), certificates: [])
        #expect(throws: RunningAppSigner.Error.noCertificate) {
            try RunningAppSigner(profile: fixture.profile("app", certificate: Data([1])), certificates: [])
        }
    }
    try withDependencies {
        $0.signingInfoManager = MemoryBackedSigningInfoManager()
    } operation: {
        let file = Data(try fixture.info.pemRepresentation().utf8)
        _ = try RunningAppSigner(profile: fixture.profile("app"), certificates: [file])
        #expect(throws: RunningAppSigner.Error.noCertificate) {
            try RunningAppSigner(profile: fixture.profile("app"), certificates: [])
        }
    }
}
