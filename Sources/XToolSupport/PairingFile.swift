import Foundation
import XWiFi

/// The pairing file xtool has for a device
@Sendable public func pairingFile(udid: String) -> Data? {
    WiFiDeviceServer.pairingFile(udid: udid)
}
