import Foundation
import Testing
@testable import XKit

struct AppRefresherTests {
    private static let day: TimeInterval = 24 * 60 * 60
    private static let start = Date(timeIntervalSince1970: 1_767_225_600)

    private func profile(
        _ bundleID: String, days: Double, team: String = "TEAM", entitlements: [String] = []
    ) throws -> ProfileIdentity.Profile {
        var values: [String: Any] = ["application-identifier": "\(team).\(bundleID)", "get-task-allow": true]
        for key in entitlements { values[key] = true }
        let data = try PropertyListSerialization.data(
            fromPropertyList: [
                "Name": bundleID, "UUID": UUID().uuidString, "TeamIdentifier": [team],
                "ExpirationDate": Self.start.addingTimeInterval(days * Self.day),
                "DeveloperCertificates": [Data](), "Entitlements": values,
            ], format: .xml, options: 0
        )
        return try .init(data: data, digest: data)
    }

    @Test func findsTheNewestProfileOfEachApp() throws {
        let apps = try ProvisionedApp.apps(
            [.init(bundleID: "a.b", name: "Late"), .init(bundleID: "c", name: "Soon"), .init(bundleID: "store", name: "Store")],
            profiles: [profile("a.b", days: 1), profile("a.b", days: 6), profile("a.b", days: 3), profile("c", days: 2)]
        )
        #expect(apps.map(\.name) == ["Soon", "Late"])
        #expect(apps.map(\.expirationDate) == [2, 6].map { Self.start.addingTimeInterval($0 * Self.day) })
    }

    @Test func takesTheExtensionsAlong() throws {
        let apps = try ProvisionedApp.apps(
            [.init(bundleID: "a.b", name: "App"), .init(bundleID: "a.b.other", name: "Other")],
            profiles: [
                profile("a.b", days: 6), profile("a.b.widget", days: 5.9),
                // Of an extension that a newer build doesn't have
                profile("a.b.old", days: 1),
                // Of another app and its extension
                profile("a.b.other", days: 6.5), profile("a.b.other.widget", days: 6.5),
                profile("a.bc", days: 6), profile("a.b.*", days: 6), profile("a.b.alien", days: 6, team: "ELSE"),
            ]
        )
        #expect(apps.map { $0.profiles.map(\.bundleID) } == [["a.b", "a.b.widget"], ["a.b.other", "a.b.other.widget"]])
        #expect(apps[0].expirationDate == Self.start.addingTimeInterval(5.9 * Self.day))
    }

    @Test func leavesOutAppsSignedByApple() throws {
        func isSignedByApple(_ signer: String, _ entitlements: [String: Any]) throws -> Bool {
            let data = try PropertyListSerialization.data(fromPropertyList: [
                "CFBundleIdentifier": "a", "SignerIdentity": signer, "Entitlements": entitlements,
            ], format: .xml, options: 0)
            return try PropertyListDecoder().decode(AppRefresher.AppInfo.self, from: data).isSignedByApple
        }
        #expect(try isSignedByApple("Something", ["beta-reports-active": true]))
        #expect(try isSignedByApple("TestFlight Beta Distribution", [:]))
        #expect(try !isSignedByApple("Apple Development: A (B)", ["get-task-allow": true, "groups": ["a"]]))

        // Left from when the app was installed by its developer
        let old = try profile("a", days: 3)
        #expect(ProvisionedApp.apps([.init(bundleID: "a", name: "A", isSignedByApple: true)], profiles: [old]).isEmpty)
    }

    @Test func noticesWhatANewProfileLacks() throws {
        let old = try profile("a", days: 1, entitlements: ["memory", "groups"])
        #expect(try profile("a", days: 7, entitlements: ["memory"]).missingEntitlements(from: old) == ["groups"])
        #expect(try profile("a", days: 7, entitlements: ["memory", "groups", "nfc"]).missingEntitlements(from: old).isEmpty)
    }
}
