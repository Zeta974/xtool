import Foundation
import Crypto

/// The 20-byte hardware binding of adi.pb: fixed per identity, so the stored provisioning keeps
/// working. `xtool-adi serve` derives the same from the identifier (the UUID's bytes).
enum ADIHardwareID {
    static func bytes(for userID: UUID) -> [UInt8] {
        Array(Insecure.SHA1.hash(data: Data(userID.uuidString.utf8)))
    }

    static func hexString(for userID: UUID) -> String {
        bytes(for: userID).map { String(format: "%02x", $0) }.joined()
    }
}

extension ClientInfoWithUserAgent {
    /// The identity apple-auth's Mac preset uses, which its ADI was validated with.
    static let localMac = ClientInfoWithUserAgent(
        clientInfo: DeviceInfo.macClientInfo, akdUserAgent: DeviceInfo.macUserAgent
    )

    /// On macOS, X-Apple-I-MD-LU is the base64 of the device ID (X-Mme-Device-Id).
    static func macLocalUserID(for uid: UUID) -> String {
        Data(uid.uuidString.utf8).base64EncodedString()
    }
}

#if !os(Android)
import CAppleADI

/// Mac-style anisette made in this process, with no anisette server and no helper: for the iOS
/// app, which can't start programs. Same identity as `LocalADIProvider`.
///
/// With `server`, the ADI work goes to that `xtool-adi serve` instead. Both make the same identity
/// from the same adi.pb, so switching between them keeps the login.
struct NativeADIProvider: RawADIProvider {
    struct NativeError: StaleProvisioningError, CustomStringConvertible {
        var message: String
        var description: String { "Local anisette failed: \(message)" }
    }

    var server: OmnisetteADIProvider?

    var providerID: String { "mac-local" }

    func localUserID(for uid: UUID) -> String? {
        ClientInfoWithUserAgent.macLocalUserID(for: uid)
    }

    func clientInfo() async throws -> ClientInfoWithUserAgent { .localMac }

    func startProvisioning(spim: Data, userID: UUID) async throws -> (RawADIProvisioningSession, Data) {
        if let server {
            return try await server.startProvisioning(spim: spim, userID: userID)
        }
        var cpim = adi_data()
        var error: UnsafeMutablePointer<CChar>?
        let session = adi_provisioning_start(
            Array(spim), spim.count,
            ADIHardwareID.bytes(for: userID), UInt32(Date().timeIntervalSince1970),
            &cpim, &error
        )
        guard let session else { throw NativeError(consuming: error) }
        return (NativeADIProvisioningSession(session: session), Data(consuming: cpim))
    }

    func requestOTP(
        userID: UUID,
        routingInfo: inout UInt64,
        provisioningInfo: Data
    ) async throws -> (machineID: Data, otp: Data) {
        if let server {
            // keep our routing info: the server doesn't know it and answers a placeholder
            var placeholder = routingInfo
            return try await server.requestOTP(
                userID: userID,
                routingInfo: &placeholder,
                provisioningInfo: provisioningInfo
            )
        }
        var otp = adi_data()
        var error: UnsafeMutablePointer<CChar>?
        let machineID = adi_request_otp(
            Array(provisioningInfo), provisioningInfo.count,
            ADIHardwareID.bytes(for: userID), Int64(Date().timeIntervalSince1970),
            &otp, &error
        )
        guard machineID.bytes != nil else { throw NativeError(consuming: error) }
        return (Data(consuming: machineID), Data(consuming: otp))
    }
}

private final class NativeADIProvisioningSession: RawADIProvisioningSession, @unchecked Sendable {
    // only touched by endProvisioning and deinit, which can't overlap
    private let session: OpaquePointer

    init(session: OpaquePointer) {
        self.session = session
    }

    deinit {
        adi_session_free(session)
    }

    func endProvisioning(routingInfo: UInt64, ptm: Data, tk: Data) async throws -> Data {
        var error: UnsafeMutablePointer<CChar>?
        let adiPb = adi_provisioning_finish(session, Array(ptm), ptm.count, Array(tk), tk.count, &error)
        guard adiPb.bytes != nil else { throw NativeADIProvider.NativeError(consuming: error) }
        return Data(consuming: adiPb)
    }
}

extension NativeADIProvider.NativeError {
    /// Frees `error`.
    fileprivate init(consuming error: UnsafeMutablePointer<CChar>?) {
        self.init(message: error.map { String(cString: $0) } ?? "unknown error")
        free(error)
    }
}

extension Data {
    /// Copies and frees `data`.
    fileprivate init(consuming data: adi_data) {
        self = data.bytes.map { Data(bytes: $0, count: data.count) } ?? Data()
        adi_data_free(data)
    }
}
#endif
