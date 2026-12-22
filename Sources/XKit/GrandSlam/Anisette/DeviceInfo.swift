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

    /// The Mac to present, a current one: the one iloader sends since December 2026, after Apple
    /// began refusing the outdated ones anisette servers report. `<Mac OS X;...>` is deliberate,
    /// Apple's login answers HTTP 503 to `<macOS;...>` more readily.
    static let macClientInfo =
        "<MacBookPro17,1> <Mac OS X;27.2.1;26B131> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"
    static let macUserAgent = "akd/1.0 CFNetwork/3896.200.61 Darwin/27.2.0"

    static func isMac(clientInfo: String) -> Bool {
        clientInfo.contains("<macOS;") || clientInfo.contains("<Mac OS X;")
    }

    /// This device as Xcode's services accept it. Logging in works as a Windows PC, but Apple
    /// gives the Xcode token (com.apple.gs.xcode.auth) only to a request that names a Mac
    /// (-80046 otherwise), so that request and those made with the token do.
    var forXcode: DeviceInfo {
        guard clientInfo.contains("<Windows;") else { return self }
        return DeviceInfo(deviceID: deviceID, clientInfo: Self.macClientInfo, akdUserAgent: Self.macUserAgent)
    }
}
