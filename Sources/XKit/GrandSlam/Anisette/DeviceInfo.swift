import Foundation

public struct DeviceInfo: Codable, Sendable {
    public static let xcodeVersionKey = "X-Xcode-Version"
    public static let xcodeVersion = "26.5 (17F42)"

    public static let deviceIDKey = "X-Mme-Device-Id"
    public let deviceID: String

    public static let clientInfoKey = "X-MMe-Client-Info"
    public let clientInfo: String

    public let akdUserAgent: String

    public var dictionary: [String: String] {
        [
            Self.clientInfoKey: clientInfo,
            Self.deviceIDKey: deviceID,
        ]
    }

    /// The Mac client info to send. Since December 2026 Apple's login answers HTTP 503 to every
    /// request whose client info says `<macOS;...>` (any version, any anisette), while the older
    /// `<Mac OS X;...>` form is still served.
    static let macClientInfo = "<iMac20,1> <Mac OS X;10.15.7;19H2026> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"
    static let macUserAgent = "akd/1.0"

    /// This device as Xcode's services accept it. Logging in works as a Windows PC, but Apple
    /// gives the Xcode token (com.apple.gs.xcode.auth) only to a request that names a Mac
    /// (-80046 otherwise), so that request and those made with the token do.
    var forXcode: DeviceInfo {
        guard clientInfo.contains("<Windows;") else { return self }
        return DeviceInfo(deviceID: deviceID, clientInfo: Self.macClientInfo, akdUserAgent: Self.macUserAgent)
    }
}
