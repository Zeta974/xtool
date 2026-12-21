import Dependencies
import Foundation

/// An iPhone or iPad this app has a pairing file for.
struct PairedDevice: Hashable, Sendable, Identifiable {
    var udid: String
    var lastAddress: String?
    var id: String { udid }
}

/// Where a paired device answered on the network.
struct FoundDevice: Hashable, Sendable {
    var udid: String
    var address: String
    var method: String
    /// Nil when it's there but wouldn't say, e.g. because its pairing file is no longer valid.
    var name: String?
    var problem: String?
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
    var forget: @Sendable (_ udid: String) throws -> Void
    var setAddress: @Sendable (_ address: String, _ udid: String) throws -> Void
    /// Looks for the paired devices on the network. Takes a few seconds.
    var find: @Sendable () async throws -> [FoundDevice]
    /// The device's log, in batches of lines.
    var console: @Sendable (_ udid: String) async throws -> AsyncThrowingStream<String, any Error>
    var crashLogs: @Sendable (_ udid: String) async throws -> [CrashLog]
    var readCrashLog: @Sendable (_ log: CrashLog, _ udid: String) async throws -> String
    var install: @Sendable (_ request: InstallRequest) -> AsyncThrowingStream<InstallEvent, any Error>
}

struct InstallRequest: Sendable {
    var app: URL
    var udid: String
    var account: AppleAccount
    /// Asked before revoking certificates, which free teams need when another tool made one.
    var confirmRevocation: @Sendable ([SigningAsset]) async -> Bool
}

enum InstallEvent: Hashable, Sendable {
    case stage(String, progress: Double?)
    /// The person has to do something on the device; nil when that's done.
    case hint(String?)
    case installed(bundleID: String)
}

extension DeviceClient {
    static let unavailable = DeviceClient(
        isAvailable: false,
        paired: { [] },
        importPairing: { _ in throw SigningUnavailable() },
        forget: { _ in throw SigningUnavailable() },
        setAddress: { _, _ in throw SigningUnavailable() },
        find: { throw SigningUnavailable() },
        console: { _ in throw SigningUnavailable() },
        crashLogs: { _ in throw SigningUnavailable() },
        readCrashLog: { _, _ in throw SigningUnavailable() },
        install: { _ in AsyncThrowingStream { $0.finish(throwing: SigningUnavailable()) } }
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
