import Foundation

/// The two ways a device can be paired. They're for different services on it, so a device can have
/// both, and each does something that the other can't.
public enum PairingKind: Hashable, Sendable, CaseIterable {
    /// From the device's own Developer Mode settings (iOS 27). Debugging needs it.
    case wireless
    /// Over USB, or by a tool that did that. With it, an iPhone can reach itself without a VPN.
    case usb
}

extension PairingKind {
    /// Splits a pairing file, which can hold both kinds: see ``WiFiDeviceServer/pairingFile(udid:)``.
    static func split(_ data: Data) throws -> [PairingKind: Data] {
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw NetworkMux.Error.invalidPairingFile }
        guard RemotePairings.parse(data) != nil else { return [.usb: data] }
        guard plist["HostID"] is String, plist["HostPrivateKey"] is Data else { return [.wireless: data] }
        func without(_ keys: Set<String>) throws -> Data {
            try PropertyListSerialization.data(
                fromPropertyList: plist.filter { !keys.contains($0.key) }, format: .xml, options: 0
            )
        }
        return try [.wireless: without(usbKeys), .usb: without(wirelessKeys)]
    }

    private static let wirelessKeys: Set = ["private_key", "public_key", "identifier", "alt_irk", "DeviceName"]
    private static let usbKeys: Set = [
        "DeviceCertificate", "EscrowBag", "HostCertificate", "HostID", "HostPrivateKey", "RootCertificate",
        "RootPrivateKey", "SystemBUID", "WiFiMACAddress",
    ]
}
