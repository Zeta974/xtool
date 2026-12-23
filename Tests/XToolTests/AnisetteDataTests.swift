import Dependencies
import Foundation
import Testing
@testable import XKit

struct AnisetteDataTests {
    @Test(arguments: [
        (0.0, "1970-01-01T00:00:00Z"),
        (1_609_459_200.0, "2021-01-01T00:00:00Z"),
        (1_582_934_400.0, "2020-02-29T00:00:00Z"),
        (1_704_164_645.75, "2024-01-02T03:04:05Z"),
    ])
    func dictionaryFormatsClientTime(timestamp: TimeInterval, expected: String) {
        let data = AnisetteData(
            clientTime: Date(timeIntervalSince1970: timestamp),
            routingInfo: 123,
            machineID: "machine",
            localUserID: "user",
            oneTimePassword: "password",
            deviceInfo: DeviceInfo(
                deviceID: "device",
                clientInfo: "client",
                akdUserAgent: "agent"
            )
        )
        #expect(data.dictionary["X-Apple-I-Client-Time"] == expected)
    }

    @Test(arguments: [
        ("en_GB", "en_GB"), ("en_GB@rg=frzzzz", "en_FR"), ("en", "en_US"),
    ])
    func localeHasNoOptions(identifier: String, expected: String) {
        #expect(AnisetteData.localeIdentifier(for: Locale(identifier: identifier)) == expected)
    }

    #if !os(iOS)
    @Test(arguments: [
        (["XTL_ANISETTE": "local"], nil, true),
        (["XTL_ANISETTE": "local"], "mac-omnisette", true),
        (["XTL_ANISETTE": "server"], "mac-local", false),
        (["XTL_ANISETTE_URL": "http://127.0.0.1:6969"], "mac-local", false),
        ([:], "mac-local", true),
        ([:], "windows-local", true),
        ([:], "mac-omnisette", false),
    ] as [([String: String], String?, Bool)])
    func localAnisetteIsRemembered(environment: [String: String], last: String?, expected: Bool) {
        #expect(LocalADIProvider.isSelected(
            environment: environment, lastProviderID: last, hasHelper: true
        ) == expected)
    }

    @Test(arguments: [
        (["XTL_ADI_PLATFORM": "windows"], "mac-local", "windows-local"),
        (["XTL_ADI_PLATFORM": "mac"], "windows-local", "mac-local"),
        ([:], "windows-local", "windows-local"),
        ([:], "mac-local", "mac-local"),
        ([:], nil, "mac-local"),
    ] as [([String: String], String?, String)])
    func localPlatformIsRemembered(environment: [String: String], last: String?, expected: String) {
        #expect(LocalADIProvider(environment: environment, lastProviderID: last).providerID == expected)
    }

    /// One device ID must not come back as another machine.
    @Test func anotherMachineGetsAnotherDeviceID() async throws {
        let storage = MemoryKeyValueStorage()
        func provider(windows: Bool) -> ADIDataProvider {
            withDependencies {
                $0.keyValueStorage = storage
                $0.rawADIProvider = LocalADIProvider(windows: windows)
            } operation: {
                ADIDataProvider()
            }
        }
        let mac = provider(windows: false)
        let macID = try await mac.deviceInfo().deviceID
        #expect(try await provider(windows: false).deviceInfo().deviceID == macID)

        let windowsID = try await provider(windows: true).deviceInfo().deviceID
        #expect(windowsID != macID)

        let reset = provider(windows: true)
        await reset.resetProvisioning()
        let resetID = try await reset.deviceInfo().deviceID
        #expect(resetID != windowsID)
        #expect(try await provider(windows: true).deviceInfo().deviceID == resetID)
    }

    /// A device made as an older Mac is refused at login, so it's replaced once.
    @Test func outdatedMachineIsReplaced() async throws {
        let storage = MemoryKeyValueStorage()
        let provider = withDependencies {
            $0.keyValueStorage = storage
            $0.rawADIProvider = LocalADIProvider(windows: false)
        } operation: {
            ADIDataProvider()
        }
        let oldID = try await provider.deviceInfo().deviceID
        try storage.setData(Data([1]), forKey: "XTLProvisioningInfo")
        try storage.setString("<iMac20,1>", forKey: "XTLProvisionedClientInfo")
        try await provider.replaceOutdatedDevice()
        let newID = try await provider.deviceInfo().deviceID
        #expect(newID != oldID)
        #expect(try storage.data(forKey: "XTLProvisioningInfo") == nil)

        try storage.setString(DeviceInfo.macClientInfo, forKey: "XTLProvisionedClientInfo")
        try await provider.replaceOutdatedDevice()
        #expect(try await provider.deviceInfo().deviceID == newID)
    }

    @Test func windowsIdentitySkipsTheMacServer() {
        #expect(!LocalADIProvider(windows: true).usesServer)
        #expect(LocalADIProvider(windows: false).usesServer)
    }

    /// Apple gives the Xcode token to a Windows login only if that request names a Mac.
    @Test func onlyXcodeRequestsNameAMac() async throws {
        let windows = try await LocalADIProvider(windows: true).clientInfo()
        let device = DeviceInfo(
            deviceID: "device", clientInfo: windows.clientInfo, akdUserAgent: windows.akdUserAgent
        )
        #expect(device.forXcode.clientInfo == DeviceInfo.macClientInfo)
        #expect(device.forXcode.deviceID == "device")
        #expect(device.forXcode.forXcode.clientInfo == DeviceInfo.macClientInfo)
        #expect(GrandSlamAppTokensRequest.isForXcode)
        #expect(!GrandSlamAuthInitRequest.isForXcode)
        #expect(!GrandSlamAuthCompleteRequest.isForXcode)
        #expect(!GrandSlamValidateRequest.isForXcode)
    }
    #endif
}
