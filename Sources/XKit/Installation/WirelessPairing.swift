import Foundation
import SwiftyMobileDevice

/// A pairing file ("pair record") that lets another host talk to a device over Wi-Fi.
///
/// This is what SideStore calls a pairing file and what `netmuxd` consumes: a copy of
/// an existing pair record with a fresh `HostID` and `SystemBUID`, registered with the
/// device as a separate host. Using fresh identifiers matters: if two hosts use the same
/// HostID wirelessly, heartbeats fail, and iOS 15+ allows only one HostID per SystemBUID.
public struct WirelessPairRecord {
    public enum Error: Swift.Error, LocalizedError {
        case invalidPairRecord

        public var errorDescription: String? {
            switch self {
            case .invalidPairRecord:
                "The existing pair record is missing certificates or a SystemBUID."
            }
        }
    }

    /// The record to register with the device via `LockdownClient.pair(withRecord:)`.
    public let lockdownRecord: LockdownClient.PairRecord

    /// The pair record file to hand to the wireless host (same format as the input).
    public let fileData: Data

    public let udid: String
    public let hostID: String
    public let systemBUID: String

    /// Derives a new wireless pair record from an existing (USB) pair record.
    ///
    /// The new record keeps the existing certificates and keys, so the device doesn't
    /// have to be trusted again. `UDID` is added to the file for convenience.
    public static func derive(
        from existingRecord: Data,
        udid: String,
        hostID: String = UUID().uuidString
    ) throws -> WirelessPairRecord {
        var format: PropertyListSerialization.PropertyListFormat = .xml
        guard var plist = try PropertyListSerialization
                .propertyList(from: existingRecord, options: [], format: &format)
                as? [String: Any],
              let deviceCert = plist["DeviceCertificate"] as? Data,
              let hostCert = plist["HostCertificate"] as? Data,
              let rootCert = plist["RootCertificate"] as? Data,
              let systemBUIDString = plist["SystemBUID"] as? String,
              let systemBUID = UUID(uuidString: systemBUIDString)
        else { throw Error.invalidPairRecord }

        // byte 6 bits 4-7 are the UUID version and byte 8 bits 6-7 the variant;
        // everything else is fair game to modify for a v4 UUID.
        var bytes = systemBUID.uuid
        bytes.0 = ~bytes.0
        let newSystemBUID = UUID(uuid: bytes).uuidString

        plist["SystemBUID"] = newSystemBUID
        plist["HostID"] = hostID
        plist["UDID"] = udid

        guard let record = LockdownClient.PairRecord(
            deviceCertificate: deviceCert,
            hostCertificate: hostCert,
            rootCertificate: rootCert,
            hostID: hostID,
            systemBUID: newSystemBUID
        ) else { throw Error.invalidPairRecord }

        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0)

        return WirelessPairRecord(
            lockdownRecord: record,
            fileData: data,
            udid: udid,
            hostID: hostID,
            systemBUID: newSystemBUID
        )
    }
}
