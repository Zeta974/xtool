import Dependencies
import Foundation
import Testing
@testable import XKit

struct ProvisioningCacheTests {
    /// Self-made; valid from 2026-01-01 to 2026-01-08, like a free team's.
    private static let profile = """
    MIIEnQYJKoZIhvcNAQcCoIIEjjCCBIoCAQExDzANBglghkgBZQMEAgEFADCCAuwGCSqGSIb3DQEHAaCCAt0EggLZPD94bWwgdmVyc2lvbj0iMS
    4wIiBlbmNvZGluZz0iVVRGLTgiPz4KPCFET0NUWVBFIHBsaXN0IFBVQkxJQyAiLS8vQXBwbGUvL0RURCBQTElTVCAxLjAvL0VOIiAiaHR0cDov
    L3d3dy5hcHBsZS5jb20vRFREcy9Qcm9wZXJ0eUxpc3QtMS4wLmR0ZCI+CjxwbGlzdCB2ZXJzaW9uPSIxLjAiPgo8ZGljdD4KCTxrZXk+Q3JlYX
    Rpb25EYXRlPC9rZXk+Cgk8ZGF0ZT4yMDI2LTAxLTAxVDAwOjAwOjAwWjwvZGF0ZT4KCTxrZXk+RGV2ZWxvcGVyQ2VydGlmaWNhdGVzPC9rZXk+
    Cgk8YXJyYXkvPgoJPGtleT5FbnRpdGxlbWVudHM8L2tleT4KCTxkaWN0PgoJCTxrZXk+Z2V0LXRhc2stYWxsb3c8L2tleT4KCQk8dHJ1ZS8+Cg
    k8L2RpY3Q+Cgk8a2V5PkV4cGlyYXRpb25EYXRlPC9rZXk+Cgk8ZGF0ZT4yMDI2LTAxLTA4VDAwOjAwOjAwWjwvZGF0ZT4KCTxrZXk+TmFtZTwv
    a2V5PgoJPHN0cmluZz5YVEwgcHJvZmlsZSBURVNUPC9zdHJpbmc+Cgk8a2V5PlByb3Zpc2lvbmVkRGV2aWNlczwva2V5PgoJPGFycmF5PgoJCT
    xzdHJpbmc+MDAwMDgxNDAtMDAwMDAwMDAwMDAwMDAwMDwvc3RyaW5nPgoJPC9hcnJheT4KCTxrZXk+VGVhbUlkZW50aWZpZXI8L2tleT4KCTxh
    cnJheT4KCQk8c3RyaW5nPlRFQU0wMDAwMDA8L3N0cmluZz4KCTwvYXJyYXk+Cgk8a2V5PlVVSUQ8L2tleT4KCTxzdHJpbmc+MDAwMDAwMDAtMD
    AwMC0wMDAwLTAwMDAtMDAwMDAwMDAwMDAwPC9zdHJpbmc+CjwvZGljdD4KPC9wbGlzdD4KMYIBgjCCAX4CAQEwLTAVMRMwEQYDVQQDDAp4dG9v
    bC10ZXN0AhQW4JpCrMOt49vN+lYngjIcPiwGRzANBglghkgBZQMEAgEFAKCB5DAYBgkqhkiG9w0BCQMxCwYJKoZIhvcNAQcBMBwGCSqGSIb3DQ
    EJBTEPFw0yNjEyMjIyMzU0NDhaMC8GCSqGSIb3DQEJBDEiBCAA1zCI/pM6yJNBFPQ+YtczTOk3clIFlgWtcD5fjSpPzDB5BgkqhkiG9w0BCQ8x
    bDBqMAsGCWCGSAFlAwQBKjALBglghkgBZQMEARYwCwYJYIZIAWUDBAECMAoGCCqGSIb3DQMHMA4GCCqGSIb3DQMCAgIAgDANBggqhkiG9w0DAg
    IBQDAHBgUrDgMCBzANBggqhkiG9w0DAgIBKDAKBggqhkjOPQQDAgRIMEYCIQD5Vzf8dF2H+i02YPGt92XN+CY9NnOSNWRcopHe1GGALgIhAOHd
    YpMxN2JHMj51aMK3pzHvaFTD3zo2r6G6x77Exrbg
    """
    private static let created = Date(timeIntervalSince1970: 1_767_225_600)
    private static let hour: TimeInterval = 60 * 60

    private let key = ProvisioningCache.Key(
        bundleID: "com.example.Hello",
        entitlements: Data("entitlements".utf8),
        identityID: "TEAM000000",
        deviceUDID: "00008140-0000000000000000",
        certificateSerialNumber: "01"
    )

    private func info() throws -> ProvisioningInfo {
        let data = try #require(Data(base64Encoded: Self.profile, options: .ignoreUnknownCharacters))
        return ProvisioningInfo(
            newBundleID: "XTL-TEAM000000.com.example.Hello",
            entitlements: try Entitlements(entitlements: [GetTaskAllowEntitlement(rawValue: true)]),
            mobileprovision: try Mobileprovision(data: data)
        )
    }

    private func at(_ time: TimeInterval, _ storage: any KeyValueStorage, _ body: (ProvisioningCache) throws -> Void) rethrows {
        try withDependencies {
            $0.date = .constant(Self.created.addingTimeInterval(time))
            $0.keyValueStorage = storage
        } operation: {
            try body(ProvisioningCache())
        }
    }

    @Test func reusesAProfileForADay() throws {
        let storage = MemoryKeyValueStorage()
        let info = try info()
        at(0, storage) { $0.save(info, for: key) }
        try at(23 * Self.hour, storage) { cache in
            let cached = try #require(cache.info(for: key))
            #expect(cached.newBundleID == info.newBundleID)
            #expect(try cached.mobileprovision.data() == info.mobileprovision.data())
            #expect(try cached.entitlements.entitlements().contains { ($0 as? GetTaskAllowEntitlement)?.rawValue == true })
        }
        at(25 * Self.hour, storage) { #expect($0.info(for: key) == nil) }
    }

    /// An app and its widget, saved to disk with entitlements read from a binary like Xcode's.
    @Test func reusesTheProfilesOfAnAppWithExtensions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let entitlements = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>application-identifier</key><string>TEAM000000.XTL-TEAM000000.com.example.Hello</string>
        <key>com.apple.developer.team-identifier</key><string>TEAM000000</string>
        <key>com.apple.security.application-groups</key><array><string>group.com.example.Hello</string></array>
        <key>get-task-allow</key><true/>
        </dict></plist>
        """.utf8)
        let app = ProvisioningInfo(
            newBundleID: "XTL-TEAM000000.com.example.Hello",
            entitlements: try PropertyListDecoder().decode(Entitlements.self, from: entitlements),
            mobileprovision: try info().mobileprovision
        )
        var widgetKey = key
        widgetKey.bundleID += ".Widget"
        try withDependencies {
            $0.persistentDirectory = directory
        } operation: {
            let storage = DirectoryStorage()
            at(0, storage) {
                $0.save(app, for: key)
                $0.save(app, for: widgetKey)
            }
            try at(Self.hour, storage) { cache in
                for key in [key, widgetKey] {
                    let cached = try #require(cache.info(for: key))
                    #expect(try cached.entitlements.entitlements().count == app.entitlements.entitlements().count)
                }
            }
        }
    }

    @Test func doesNotReuseAProfileThatExpiresSoon() throws {
        let storage = MemoryKeyValueStorage()
        let info = try info()
        at(6.5 * 24 * Self.hour, storage) { cache in
            cache.save(info, for: key)
            #expect(cache.info(for: key) == nil)
        }
    }

    @Test func makesANewProfileWhenAnythingChanges() throws {
        let info = try info()
        at(0, MemoryKeyValueStorage()) { cache in
            cache.save(info, for: key)
            let changes: [(inout ProvisioningCache.Key) -> Void] = [
                { $0.bundleID += "2" },
                { $0.entitlements = nil },
                { $0.identityID = "TEAM000001" },
                { $0.deviceUDID = nil },
                { $0.certificateSerialNumber = "02" },
            ]
            for change in changes {
                var other = key
                change(&other)
                #expect(cache.info(for: other) == nil)
            }
            cache.removeAll()
            #expect(cache.info(for: key) == nil)
        }
    }
}
