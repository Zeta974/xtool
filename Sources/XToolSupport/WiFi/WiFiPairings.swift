import Foundation
import NIOCore
import XUtils

/// Pairing files xtool remembers, so Wi-Fi devices work without passing files and
/// addresses around (like Xcode's "Connect via network").
///
/// Stored as `<persistent dir>/wifi/<udid>.plist`. The last address a device was seen
/// at is kept next to it in `<udid>.address`, as a fallback when Bonjour gets no answer.
struct WiFiPairings {
    struct Entry: Sendable {
        var udid: String
        var url: URL
        var macAddress: String?
        var lastAddress: String?
    }

    static var directory: URL {
        d.persistentDirectory.appendingPathComponent("wifi", isDirectory: true)
    }

    static func all() -> [Entry] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "plist" }.sorted { $0.path < $1.path }.compactMap(entry(at:))
    }

    static func entry(at url: URL) -> Entry? {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        let udid = (plist["UDID"] as? String) ?? url.deletingPathExtension().lastPathComponent
        let lastAddress = try? String(contentsOf: addressURL(for: url), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Entry(
            udid: udid, url: url,
            macAddress: (plist["WiFiMACAddress"] as? String)?.lowercased(),
            lastAddress: lastAddress?.isEmpty == false ? lastAddress : nil
        )
    }

    /// Copies a pairing file into the store. Adds `UDID` and `WiFiMACAddress` when given.
    @discardableResult
    static func save(_ data: Data, udid: String? = nil, macAddress: String? = nil) throws -> Entry {
        var format: PropertyListSerialization.PropertyListFormat = .xml
        guard var plist = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
                as? [String: Any]
        else { throw NetworkMux.Error.invalidPairingFile }
        if let udid { plist["UDID"] = udid }
        if let macAddress { plist["WiFiMACAddress"] = macAddress.lowercased() }
        guard let udid = plist["UDID"] as? String else { throw NetworkMux.Error.missingUDID }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(udid).plist")
        let out = try PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0)
        try out.write(to: url, options: .atomic)
        #if !os(Windows)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #endif
        return entry(at: url)!
    }

    static func remember(address: String, for entry: Entry) {
        try? Data(address.utf8).write(to: addressURL(for: entry.url), options: .atomic)
    }

    private static func addressURL(for url: URL) -> URL {
        url.deletingPathExtension().appendingPathExtension("address")
    }

    /// Where each entry is right now: Bonjour first, then the last known address
    /// if lockdown answers there.
    static func locate(
        _ entries: [Entry], timeout: TimeAmount = .seconds(3)
    ) async -> [(entry: Entry, address: String?)] {
        let found = (try? await DeviceDiscovery.browse(timeout: timeout)) ?? []
        // The MAC in the Bonjour name is the per-network private address when the device
        // uses one, so it often won't match. Ask the other devices for their UDID instead.
        var udids: [String: String] = [:] // ip -> udid
        let unmatched = found.filter { device in !entries.contains { $0.macAddress == device.macAddress } }
        for device in Set(unmatched.map(\.ipAddress)) {
            if let udid = await DeviceDiscovery.udid(at: device) { udids[device] = udid }
        }
        var results: [(entry: Entry, address: String?)] = []
        for entry in entries {
            var address = entry.macAddress.flatMap { mac in found.first { $0.macAddress == mac }?.ipAddress }
            if address == nil {
                address = udids.first { $0.value == entry.udid }?.key
            }
            if address == nil, let last = entry.lastAddress,
               let socket = try? SocketAddress.makeAddressResolvingHost(last, port: Int(SockaddrLayout.lockdownPort)),
               await WiFiServeCommand.isReachable(socket) {
                address = last
            }
            if let address { remember(address: address, for: entry) }
            results.append((entry, address))
        }
        return results
    }
}
