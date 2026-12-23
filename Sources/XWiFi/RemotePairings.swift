import Foundation

/// The remote pairing files xtool has: what pairing from a device's Developer Mode settings
/// (iOS 27) results in.
///
/// Stored as `<persistent dir>/wifi/remote/<udid>.plist`. The keys other tools use for such a
/// file are kept as they are, so it also works with them.
struct RemotePairings {
    struct Entry: Sendable {
        var url: URL
        var udid: String
        var name: String?
        /// The device this process runs on. It's only reachable through a loopback VPN.
        var isThisDevice: Bool
        var lastAddress: String?
    }

    /// Where a device listens for the computers it was paired with, unless Bonjour says otherwise.
    static let port = 49152

    /// Where LocalDevVPN makes an iPhone reach itself. iOS refuses connections to its own
    /// services over any of its real addresses.
    static let loopbackVPNAddress = "10.7.0.1"

    private enum Key {
        static let udid = "UDID"
        static let name = "DeviceName"
        static let isThisDevice = "XToolThisDevice"
        static let lastAddress = "XToolLastAddress"
    }

    static var directory: URL {
        WiFiPairings.directory.appendingPathComponent("remote", isDirectory: true)
    }

    static func all() -> [Entry] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "plist" }.sorted { $0.path < $1.path }.compactMap(entry(at:))
    }

    private static func entry(at url: URL) -> Entry? {
        guard let plist = (try? Data(contentsOf: url)).flatMap(parse) else { return nil }
        return Entry(
            url: url,
            udid: plist[Key.udid] as? String ?? url.deletingPathExtension().lastPathComponent,
            name: plist[Key.name] as? String,
            isThisDevice: plist[Key.isThisDevice] as? Bool ?? false,
            lastAddress: plist[Key.lastAddress] as? String
        )
    }

    /// The contents of a remote pairing file; nil for anything else, like a pair record.
    static func parse(_ data: Data) -> [String: Any]? {
        let object = try? PropertyListSerialization.propertyList(from: data, format: nil)
        guard let plist = object as? [String: Any],
              plist["private_key"] is Data, plist["public_key"] is Data, plist["identifier"] is String
        else { return nil }
        return plist
    }

    @discardableResult
    static func save(
        _ data: Data, udid: String? = nil, name: String? = nil, isThisDevice: Bool? = nil, address: String? = nil
    ) throws -> Entry {
        guard var plist = parse(data) else { throw NetworkMux.Error.invalidPairingFile }
        if let udid { plist[Key.udid] = udid }
        if let known = plist[Key.udid] as? String, let old = all().first(where: { $0.udid == known }) {
            // A new file for a device we know doesn't say these itself.
            if plist[Key.name] == nil { plist[Key.name] = old.name }
            if plist[Key.isThisDevice] == nil { plist[Key.isThisDevice] = old.isThisDevice }
            if plist[Key.lastAddress] == nil { plist[Key.lastAddress] = old.lastAddress }
        }
        if let name { plist[Key.name] = name }
        if let isThisDevice { plist[Key.isThisDevice] = isThisDevice }
        if let address { plist[Key.lastAddress] = address }
        // The UDID becomes a file name.
        guard let udid = plist[Key.udid] as? String, !udid.isEmpty,
              udid.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" })
        else { throw WiFiDeviceServer.Error.unnamedRemotePairing }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(udid).plist")
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: url, options: .atomic)
        #if !os(Windows)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #endif
        guard let entry = entry(at: url) else { throw NetworkMux.Error.invalidPairingFile }
        return entry
    }

    static func remember(address: String, for entry: Entry) {
        guard entry.lastAddress != address, let data = try? Data(contentsOf: entry.url) else { return }
        _ = try? save(data, udid: entry.udid, address: address)
    }

    static func remove(udid: String) throws {
        for entry in all() where entry.udid == udid {
            try FileManager.default.removeItem(at: entry.url)
        }
    }
}
