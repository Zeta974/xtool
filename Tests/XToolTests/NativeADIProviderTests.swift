#if !os(Android)
import Foundation
import Testing
@testable import XKit

struct NativeADIProviderTests {
    private let userID = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!

    @Test func hardwareIDMatchesTheHelpers() {
        #expect(ADIHardwareID.bytes(for: userID).count == 20)
        #expect(ADIHardwareID.hexString(for: userID) == "aee90db6d90a8ab3f12c5c6a41a1e74ad5044cc6")
    }

    @Test func refusesInvalidProvisioning() async throws {
        let provider = NativeADIProvider()
        await #expect(throws: NativeADIProvider.NativeError.self) {
            _ = try await provider.startProvisioning(spim: Data(), userID: userID)
        }
        await #expect(throws: NativeADIProvider.NativeError.self) {
            var routingInfo: UInt64 = 0
            _ = try await provider.requestOTP(
                userID: userID, routingInfo: &routingInfo, provisioningInfo: Data(count: 600)
            )
        }
    }

    @Test func onlyLocalSourcesShareALogin() throws {
        let server = AnisetteSource.server(try #require(URL(string: "http://192.168.0.12:6969")))
        #expect(AnisetteSource.onDevice.sharesLogin(with: server))
        #expect(!AnisetteSource.onDevice.sharesLogin(with: .publicServers))
    }
}
#endif
