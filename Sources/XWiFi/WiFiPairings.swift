import Foundation
import NIOCore
import XUtils

/// Pairing files xtool remembers, so Wi-Fi devices work without passing files and
/// addresses around (like Xcode's "Connect via network").
///
/// Stored as `<persistent dir>/wifi/<udid>.plist`. The addresses a device was seen at
/// are kept next to it in `<udid>.address`, newest first, one per line, as a fallback
/// when Bonjour gets no answer. Several are kept so that going back to a network (home,
/// work, a hotspot) finds the device where it was there.
package struct WiFiPairings {
    package struct Entry: Sendable {
        package var udid: String
        package var url: URL
        package var macAddress: String?
        /// Where the device was seen, newest first.
        package var knownAddresses: [String] = []
        package var lastAddress: String? { knownAddresses.first }
        /// What this computer is called in the pairing.
        var host: DeviceDiscovery.PairedHost?
    }

    /// How many past addresses to keep per device.
    static let maxKnownAddresses = 8

    static var directory: URL {
        d.persistentDirectory.appendingPathComponent("wifi", isDirectory: true)
    }

    package static func all() -> [Entry] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "plist" }.sorted { $0.path < $1.path }.compactMap(entry(at:))
    }

    package static func entry(at url: URL) -> Entry? {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        let udid = (plist["UDID"] as? String) ?? url.deletingPathExtension().lastPathComponent
        let addresses = (try? String(contentsOf: addressURL(for: url), encoding: .utf8)) ?? ""
        return Entry(
            udid: udid, url: url,
            macAddress: (plist["WiFiMACAddress"] as? String)?.lowercased(),
            knownAddresses: addresses.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty },
            host: (plist["HostID"] as? String).map {
                .init(udid: udid, hostID: $0, systemBUID: plist["SystemBUID"] as? String)
            }
        )
    }

    /// Copies a pairing file into the store. Adds `UDID` and `WiFiMACAddress` when given.
    @discardableResult
    package static func save(_ data: Data, udid: String? = nil, macAddress: String? = nil) throws -> Entry {
        var format: PropertyListSerialization.PropertyListFormat = .xml
        guard var plist = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
                as? [String: Any]
        else { throw NetworkMux.Error.invalidPairingFile }
        if let udid { plist["UDID"] = udid }
        if let macAddress { plist["WiFiMACAddress"] = macAddress.lowercased() }
        guard let udid = plist["UDID"] as? String else { throw NetworkMux.Error.missingUDID }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(udid).plist")
        if plist["WiFiMACAddress"] == nil { plist["WiFiMACAddress"] = entry(at: url)?.macAddress }
        let out = try PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0)
        try out.write(to: url, options: .atomic)
        #if !os(Windows)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #endif
        return entry(at: url)!
    }

    /// Forgets a device: deletes its pairing file and addresses.
    package static func remove(_ entry: Entry) throws {
        try FileManager.default.removeItem(at: entry.url)
        try? FileManager.default.removeItem(at: addressURL(for: entry.url))
    }

    /// Records `address` as the newest place `entry` was seen.
    package static func remember(address: String, for entry: Entry) {
        let url = addressURL(for: entry.url)
        let current = self.entry(at: entry.url)?.knownAddresses ?? entry.knownAddresses
        let addresses = ([address] + current.filter { $0 != address }).prefix(maxKnownAddresses)
        try? Data((addresses.joined(separator: "\n") + "\n").utf8).write(to: url, options: .atomic)
    }

    private static func addressURL(for url: URL) -> URL {
        url.deletingPathExtension().appendingPathExtension("address")
    }

    package struct Located: Sendable {
        package var entry: Entry
        package var address: String?
        /// How the address was found, e.g. "Bonjour".
        package var method: String?
    }

    /// Where each entry is right now. Asks Bonjour (matching the MAC in the service name,
    /// then the UDID lockdown reports) and the addresses it was seen at before at the same
    /// time, since some networks block Bonjour. Scans the local subnet for lockdown while
    /// Bonjour is still going, if an entry isn't where it was.
    package static func locate(_ entries: [Entry], timeout: TimeAmount = .seconds(4)) async -> [Located] {
        var results = entries.map { Located(entry: $0, address: nil, method: nil) }
        var asked: Set<String> = [] // IPs whose UDID we already asked for

        func assign(_ address: String, udid: String, method: String) {
            for index in results.indices where results[index].address == nil && results[index].entry.udid == udid {
                results[index].address = address
                results[index].method = method
            }
        }
        let hosts = entries.compactMap(\.host)
        func identify(_ ips: [String], method: String) async {
            let new = Array(Set(ips).subtracting(asked))
            asked.formUnion(new)
            let answers = await withTaskGroup(of: (String, String?).self) { group in
                for ip in new { group.addTask { (ip, await DeviceDiscovery.identify(ip, pairedWith: hosts).udid) } }
                var answers: [(String, String?)] = []
                for await answer in group { answers.append(answer) }
                return answers
            }
            for case let (ip, udid?) in answers {
                assign(ip, udid: udid, method: method)
            }
        }
        var missing: Bool { results.contains { $0.address == nil } }

        // Dropped when returning early.
        let macs = Set(entries.compactMap(\.macAddress))
        async let browsing = try? DeviceDiscovery.browse(timeout: timeout) { found in
            // Done once every remembered MAC answered.
            !macs.isEmpty && macs.count == entries.count && macs.isSubset(of: found.map(\.macAddress))
        }

        // 1. Addresses it was seen at before (on this network or another one)
        await identify(entries.flatMap(\.knownAddresses), method: "last address")

        if missing {
            async let scanning = LocalNetwork.scan(port: Int(SockaddrLayout.lockdownPort))

            // 2. Bonjour
            let answers = await browsing
            for device in answers?.found ?? [] {
                for entry in entries where entry.macAddress == device.macAddress {
                    assign(device.ipAddress, udid: entry.udid, method: "Bonjour")
                }
            }
            // The MAC in the Bonjour name is the per-network private address when the device
            // uses one, so it often won't match. Ask whatever answered for its UDID instead.
            if missing { await identify(answers?.addresses ?? [], method: "Bonjour") }

            // 3. Anything on the subnet that runs lockdown
            if missing { await identify(await scanning, method: "network scan") }
        }

        // Lockdown didn't say who it is, but something answers where the device was last.
        for index in results.indices where results[index].address == nil {
            guard let last = results[index].entry.lastAddress,
                  !results.contains(where: { $0.address == last }),
                  await LocalNetwork.isOpen(last, port: Int(SockaddrLayout.lockdownPort), timeout: .seconds(2))
            else { continue }
            results[index].address = last
            results[index].method = "last address"
        }

        for result in results {
            if let address = result.address { remember(address: address, for: result.entry) }
        }
        return results
    }
}
