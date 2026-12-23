import Crypto
import Dependencies
import Foundation

/// The profiles of recent installs. Making a profile takes about ten requests to Apple, most
/// of them one after the other; like Xcode, reuse it while nothing it depends on has changed.
///
/// `XTL_PROVISIONING_CACHE=0` makes a new profile each time.
struct ProvisioningCache: Sendable {
    /// Everything a profile and the app's final entitlements depend on.
    struct Key {
        var bundleID: String
        var entitlements: Data?
        /// The account and team.
        var identityID: String
        var deviceUDID: String?
        var certificateSerialNumber: String

        fileprivate var digest: String {
            var hasher = SHA256()
            let parts = [
                Data(bundleID.utf8),
                entitlements ?? Data(),
                Data(identityID.utf8),
                Data((deviceUDID ?? "").utf8),
                Data(certificateSerialNumber.utf8),
            ]
            for part in parts {
                withUnsafeBytes(of: UInt64(part.count).littleEndian) { hasher.update(bufferPointer: $0) }
                hasher.update(data: part)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }
    }

    private struct Entry: Codable {
        var date: Date
        var newBundleID: String
        var entitlements: Entitlements
        var mobileprovision: Data
    }

    /// A free team's profile, and with it the app, stops working after 7 days. Reuse it for a
    /// day only, so that an installed app always has most of them left.
    static let lifetime: TimeInterval = 24 * 60 * 60

    private static let storageKey = "provisioning-cache"
    // apps are provisioned concurrently with their extensions
    private static let lock = NSLock()

    @Dependency(\.keyValueStorage) private var storage
    @Dependency(\.date) private var date

    private var isEnabled: Bool {
        ProcessInfo.processInfo.environment["XTL_PROVISIONING_CACHE"] != "0"
    }

    func info(for key: Key) -> ProvisioningInfo? {
        guard isEnabled,
              let entry = Self.lock.withLock({ entries() })[key.digest],
              let mobileprovision = try? Mobileprovision(data: entry.mobileprovision),
              let digest = try? mobileprovision.digest(),
              digest.expirationDate > date.now.addingTimeInterval(Self.lifetime)
        else { return nil }
        return ProvisioningInfo(
            newBundleID: entry.newBundleID,
            entitlements: entry.entitlements,
            mobileprovision: mobileprovision
        )
    }

    /// Failing to save only means that the next install takes longer.
    func save(_ info: ProvisioningInfo, for key: Key) {
        guard isEnabled, let mobileprovision = try? info.mobileprovision.data() else { return }
        let entry = Entry(
            date: date.now,
            newBundleID: info.newBundleID,
            entitlements: info.entitlements,
            mobileprovision: mobileprovision
        )
        Self.lock.withLock {
            var entries = entries()
            entries[key.digest] = entry
            try? storage.setData(PropertyListEncoder().encode(entries), forKey: Self.storageKey)
        }
    }

    func removeAll() {
        Self.lock.withLock {
            guard !entries().isEmpty else { return }
            try? storage.setData(nil, forKey: Self.storageKey)
        }
    }

    private func entries() -> [String: Entry] {
        guard let data = try? storage.data(forKey: Self.storageKey),
              let entries = try? PropertyListDecoder().decode([String: Entry].self, from: data)
        else { return [:] }
        let now = date.now
        return entries.filter { (0..<Self.lifetime).contains(now.timeIntervalSince($0.value.date)) }
    }
}
