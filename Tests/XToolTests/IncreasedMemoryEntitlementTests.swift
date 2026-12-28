import Foundation
import Testing
@testable import XKit

@Test func freeTeamsCanAskForMoreMemory() throws {
    let key = "com.apple.developer.kernel.increased-memory-limit"
    let plist = try PropertyListSerialization.data(fromPropertyList: [key: true], format: .xml, options: 0)
    let entitlements = try PropertyListDecoder().decode(Entitlements.self, from: plist)
    let capability = try #require(entitlements.entitlements().first?.anyCapability)
    #expect(capability.capabilityType.value2 == "INCREASED_MEMORY_LIMIT")
    #expect(try entitlements.keysDroppedForFreeTeam().isEmpty)
}
