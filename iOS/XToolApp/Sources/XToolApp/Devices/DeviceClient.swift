import Dependencies
import Foundation

/// An iPhone or iPad this app has a pairing file for.
struct PairedDevice: Hashable, Sendable, Identifiable {
    var udid: String
    var lastAddress: String?
    /// The name it had when it was paired, if known.
    var name: String?
    /// The iPhone this app runs on.
    var isThisDevice = false
    var pairings: Set<Pairing> = []
    var id: String { udid }

    /// The two ways to pair a device. It can have both: they don't replace each other.
    enum Pairing: Hashable, Sendable, CaseIterable {
        /// From the device's Developer Mode settings (iOS 27). Debugging needs it.
        case wireless
        /// Over USB. xtool needs it to reach this iPhone without a VPN.
        case usb
    }
}

/// Where a paired device answered on the network.
struct FoundDevice: Hashable, Sendable {
    var udid: String
    var address: String
    var method: String
    /// Nil when it's there but wouldn't say, e.g. because its pairing file is no longer valid.
    var name: String?
    var problem: String?
    /// It's the iPhone this app runs on, and LocalDevVPN is off.
    var needsVPN = false
    /// It's the iPhone this app runs on, and iOS refuses to connect while mobile data is on.
    var needsMobileDataOff = false
    /// It's the iPhone this app runs on, reached without a VPN.
    var isDirect = false
}

/// How pairing from a device's settings is going.
enum DevicePairingEvent: Hashable, Sendable {
    case waiting(name: String)
    case code(String)
    /// That try failed, but the device can try again.
    case failed(String)
    case paired(PairedDevice)

    /// What devices list this app as.
    static let hostName = "xtool"
}

struct CrashLog: Hashable, Sendable, Identifiable {
    var path: String
    var date: Date?
    var id: String { path }

    /// "MyApp-2026-12-21-201530.ips" -> "MyApp"
    var process: String {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        return name.firstMatch(of: /^(.+?)-\d{4}-\d{2}-\d{2}/).map { String($0.1) } ?? name
    }
}

/// Reaches paired devices over Wi-Fi, through XKit and XWiFi.
struct DeviceClient: Sendable {
    var isAvailable: Bool
    var paired: @Sendable () -> [PairedDevice]
    var importPairing: @Sendable (_ file: Data) throws -> PairedDevice
    /// Waits for a device to pair with this app from its Developer Mode settings (iOS 27).
    var pair: @Sendable () -> AsyncThrowingStream<DevicePairingEvent, any Error>
    /// Forgets some of a device's pairings, and the device when none is left.
    var forget: @Sendable (_ udid: String, _ pairings: Set<PairedDevice.Pairing>) throws -> Void
    var setAddress: @Sendable (_ address: String, _ udid: String) throws -> Void
    /// Looks for the paired devices on the network. Takes a few seconds.
    var find: @Sendable () async throws -> [FoundDevice]
    /// Looks for the iPhone this app runs on only, which is quick. Nil when `udid` isn't it, or
    /// it can't be reached.
    var findThisDevice: @Sendable (_ udid: String) async throws -> FoundDevice?
    /// How reaching this iPhone without a VPN went last time, if it was tried.
    var directStatus: @Sendable () async -> String?
    /// The device's log, in batches of lines.
    var console: @Sendable (_ udid: String) async throws -> AsyncThrowingStream<String, any Error>
    var crashLogs: @Sendable (_ udid: String) async throws -> [CrashLog]
    var readCrashLog: @Sendable (_ log: CrashLog, _ udid: String) async throws -> String
    /// The apps on a device that a debugger can open. Prepares the device for debugging.
    var debuggableApps: @Sendable (_ udid: String) async throws -> [DebugTarget]
    /// Opens an app under the debugger, until it ends.
    var debug: @Sendable (
        _ request: DebugRequest, _ commands: AsyncStream<DebugCommand>
    ) -> AsyncThrowingStream<DebugEvent, any Error>
    /// What an .ipa or .app says about itself.
    var describe: @Sendable (_ app: URL) async throws -> AppInfo
    var install: @Sendable (_ request: InstallRequest) -> AsyncThrowingStream<InstallEvent, any Error>
    /// The device's apps that can expire, the first to expire first.
    var installedApps: @Sendable (_ udid: String) async throws -> [InstalledApp]
    /// Gives an app a new provisioning profile, without installing it again. Returns when it expires now.
    var refresh: @Sendable (_ app: InstalledApp, _ account: AppleAccount, _ udid: String) async throws -> Date
}

/// An app on a device that stops opening when its provisioning profile expires.
struct InstalledApp: Codable, Hashable, Sendable, Identifiable {
    var bundleID: String
    var name: String
    var teamID: String
    var expiresAt: Date
    var id: String { bundleID }

    var isThisApp: Bool { bundleID == Bundle.main.bundleIdentifier }
}

/// What an app says about itself before it's installed.
struct AppInfo: Hashable, Sendable {
    var name: String
    var bundleID: String
    var version: String?
    var build: String?
    var minimumOS: String?
    var size: Int
    /// A picture file
    var icon: Data?
    /// The bundle IDs of its extensions
    var extensions: [String] = []

    /// "2.1 (45)"
    var versionText: String? {
        guard let version else { return build }
        guard let build, build != version else { return version }
        return "\(version) (\(build))"
    }
}

struct InstallRequest: Sendable {
    var app: URL
    var udid: String
    /// Whether that's the iPhone this app runs on
    var isThisDevice: Bool
    var signer: AppSigner
    /// Gives the app the device's pairing file, and the certificate if it's xtool.
    var givesAccess: Bool
    /// Asked before revoking certificates, which free teams need when another tool made one.
    var confirmRevocation: @Sendable ([SigningAsset]) async -> Bool
}

enum InstallEvent: Hashable, Sendable {
    case stage(String, progress: Double?)
    /// The person has to do something on the device; nil when that's done.
    case hint(String?)
    /// The profiles don't have these entitlements, so the app is signed without them.
    case leftOut([String])
    /// The app is installed, but something didn't work.
    case warning(String)
    /// It's a new version of xtool for this iPhone. iOS ends this one while it installs it.
    case replacesThisApp
    /// The device has the whole app, and this is what it's doing with it, in its own words.
    case deviceStatus(String)
    case installed(bundleID: String)
}

extension DeviceClient {
    static let unavailable = DeviceClient(
        isAvailable: false,
        paired: { [] },
        importPairing: { _ in throw SigningUnavailable() },
        pair: { AsyncThrowingStream { $0.finish(throwing: SigningUnavailable()) } },
        forget: { _, _ in throw SigningUnavailable() },
        setAddress: { _, _ in throw SigningUnavailable() },
        find: { throw SigningUnavailable() },
        findThisDevice: { _ in throw SigningUnavailable() },
        directStatus: { nil },
        console: { _ in throw SigningUnavailable() },
        crashLogs: { _ in throw SigningUnavailable() },
        readCrashLog: { _, _ in throw SigningUnavailable() },
        debuggableApps: { _ in throw SigningUnavailable() },
        debug: { _, _ in AsyncThrowingStream { $0.finish(throwing: SigningUnavailable()) } },
        describe: { _ in throw SigningUnavailable() },
        install: { _ in AsyncThrowingStream { $0.finish(throwing: SigningUnavailable()) } },
        installedApps: { _ in throw SigningUnavailable() },
        refresh: { _, _, _ in throw SigningUnavailable() }
    )
}

extension DeviceClient: DependencyKey {
    static let liveValue: DeviceClient = {
        #if canImport(XKit)
        .xkit
        #else
        .unavailable
        #endif
    }()
}

extension DependencyValues {
    var devices: DeviceClient {
        get { self[DeviceClient.self] }
        set { self[DeviceClient.self] = newValue }
    }
}
