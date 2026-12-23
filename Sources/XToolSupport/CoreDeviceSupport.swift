import Foundation
import ConcurrencyExtras
import Dependencies
import SwiftyMobileDevice
import XCLIUtils
import XKit
import XUtils
import XWiFi

/// Helpers for iOS 17+ developer services over the CoreDevice tunnel.
enum CoreDeviceSupport {
    /// Where the personalized developer disk image is fetched from when the user
    /// doesn't supply one. It is the same `iOS_DDI` image Xcode ships; the device only
    /// mounts it after Apple's TSS server signs a ticket for its exact contents.
    static let defaultImageBaseURL = URL(
        string: "https://raw.githubusercontent.com/doronz88/DeveloperDiskImage/main/PersonalizedImages/Xcode_iOS_DDI_Personalized"
    )!
    static let imageFiles = ["BuildManifest.plist", "Image.dmg.trustcache", "Image.dmg"]

    struct DeviceInfo {
        var productVersion: String
        var majorVersion: Int
        var uniqueChipID: UInt64?
    }

    static func deviceInfo(_ client: ClientDevice) throws -> DeviceInfo {
        let lockdown = try LockdownClient(device: client.device, label: "xtool", performHandshake: true)
        let version = try lockdown.value(ofType: String.self, forDomain: nil, key: "ProductVersion")
        let major = Int(version.split(separator: ".").first ?? "") ?? 0
        let ecid = try? lockdown.value(ofType: UInt64.self, forDomain: nil, key: "UniqueChipID")
        return DeviceInfo(productVersion: version, majorVersion: major, uniqueChipID: ecid)
    }

    private struct InstalledApp: Decodable {
        let bundleID: String
        private enum CodingKeys: String, CodingKey { case bundleID = "CFBundleIdentifier" }
    }

    /// Finds the installed bundle ID for `requested`. Free-account provisioning installs apps
    /// as `XTL-<id>.<bundle ID from xtool.yml>`, so the bare ID is accepted too.
    static func resolveBundleID(_ requested: String, on client: ClientDevice) async throws -> String {
        let proxy = try InstallationProxyClient(device: client.device, label: "xtool-inst")
        // An exact ID (what `xtool dev run` passes) needs only a synchronous lookup.
        if (try? proxy.executable(forBundleID: requested)) != nil { return requested }
        let found = LockIsolated<[String]>([])
        try await proxy.browse(
            resultType: InstalledApp.self,
            options: .init(applicationType: "User", returnAttributes: ["CFBundleIdentifier"])
        ) { _, _, apps in
            if case .success(let apps) = apps {
                found.withValue { $0 += apps.map(\.bundleID) }
            }
        }
        let installed = found.value
        if installed.contains(requested) { return requested }
        let matches = installed.filter {
            $0.hasPrefix("XTL-") && $0.split(separator: ".", maxSplits: 1).last.map(String.init) == requested
        }
        switch matches.count {
        case 1:
            return matches[0]
        case 0:
            throw Console.Error("No installed app has the bundle ID '\(requested)'.")
        default:
            throw Console.Error("""
            Several installed apps match '\(requested)': \(matches.joined(separator: ", ")). Pass the full ID.
            """)
        }
    }

    /// A directory holding the personalized DDI: `explicit` (or `$XTL_DDI_DIR`) if given,
    /// else a cached download.
    static func imageDirectory(explicit: String?) async throws -> URL {
        if let path = explicit ?? ProcessInfo.processInfo.environment["XTL_DDI_DIR"], !path.isEmpty {
            let dir = URL(fileURLWithPath: path, isDirectory: true)
            for file in imageFiles where !FileManager.default.fileExists(atPath: dir.appendingPathComponent(file).path) {
                throw Console.Error("""
                \(dir.path) is missing \(file). It should hold Image.dmg, Image.dmg.trustcache and \
                BuildManifest.plist (from Xcode's iOS_DDI.dmg, Restore folder).
                """)
            }
            return dir
        }

        let dir = XToolCache.directory.appendingPathComponent("ddi/ios17-personalized", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        @Dependency(\.httpClient) var httpClient
        for file in imageFiles {
            let dest = dir.appendingPathComponent(file)
            if FileManager.default.fileExists(atPath: dest.path) { continue }
            d.out.print("Downloading developer disk image: \(file)...")
            let url = defaultImageBaseURL.appendingPathComponent(file)
            let (_, body) = try await httpClient.makeRequest(HTTPRequest(url: url))
            let partial = dest.appendingPathExtension("part")
            try body.write(to: partial)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: partial, to: dest)
        }
        return dir
    }

    /// Over Wi-Fi the device closes every service connection (CoreDeviceProxy, the image
    /// mounter, installation_proxy...) right after it opens unless the host keeps a lockdown
    /// heartbeat going. `Connection` runs one for network devices. Connections are pooled, so
    /// holding this also keeps the installer's connection (and its heartbeat) from being torn
    /// down between installing and launching. Nil for USB devices.
    static func heartbeat(for client: ClientDevice) async throws -> Connection? {
        guard client.connectionType == .network else { return nil }
        return try await Connection.connection(
            forUDID: client.udid,
            preferences: .init(lookupMode: .only(client.connectionType)),
            progress: { _ in }
        )
    }

    /// A session for the device. Wi-Fi devices with a remembered pairing and address talk to
    /// lockdown over TCP directly; `XTL_COREDEVICE_VIA_USBMUXD=1` forces usbmuxd.
    static func session(for client: ClientDevice) async throws -> CoreDeviceSession {
        var direct: CoreDeviceSession.Direct?
        if let record = try? USBMux.pairRecord(forUDID: client.udid), TunnelLockdown.isPairRecord(record),
           let entry = RemotePairings.all().first(where: { $0.udid == client.udid }),
           let address = entry.lastAddress {
            direct = .remotePairing(address: address, port: entry.lastPort, pairingFile: entry.url)
        } else if client.connectionType == .network,
           ProcessInfo.processInfo.environment["XTL_COREDEVICE_VIA_USBMUXD"] != "1",
           let entry = WiFiPairings.all().first(where: { $0.udid.caseInsensitiveCompare(client.udid) == .orderedSame }),
           let address = entry.lastAddress?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty {
            direct = .lockdown(address: address, pairingFile: entry.url)
        }
        let session = try CoreDeviceSession(
            udid: client.udid, usbmuxdSocket: CoreDeviceSession.defaultUsbmuxdSocket, direct: direct
        )
        d.out.print("CoreDevice: reaching lockdown via \(session.route)")
        if let heartbeat = try await heartbeat(for: client) {
            session.keepAlive = heartbeat
            d.out.print("CoreDevice: lockdown heartbeat running")
        }
        return session
    }

    /// Opens a CoreDevice session to an iOS 17+ device and makes sure the developer disk
    /// image is mounted (mounting it if needed).
    static func readySession(
        for client: ClientDevice,
        info: DeviceInfo,
        imageDirectory explicit: String? = nil
    ) async throws -> CoreDeviceSession {
        let session = try await Self.session(for: client)

        if try session.developerModeStatus() == .disabled {
            throw Console.Error("""
            Developer Mode is off on \(client.deviceName). Turn it on in Settings > Privacy & Security \
            > Developer Mode (it appears once a development-signed app is installed), restart the \
            device when asked, then try again.
            """)
        }

        if try !session.isPersonalizedImageMounted() {
            guard let ecid = info.uniqueChipID else {
                throw Console.Error("Could not read the device's UniqueChipID, needed to mount the developer disk image.")
            }
            let dir = try await imageDirectory(explicit: explicit)
            d.out.print("Mounting developer disk image (Apple signs it for this device)...")
            let lastShown = LockIsolated(-1)
            try session.mountPersonalizedImage(from: dir, uniqueChipID: ecid) { fraction in
                let percent = Int(fraction * 100) / 10 * 10
                let isNew = lastShown.withValue { last in
                    defer { last = max(last, percent) }
                    return percent > last
                }
                if isNew { d.out.print("  \(percent)%") }
            }
            d.out.print("Developer disk image mounted.")
        }
        return session
    }
}
