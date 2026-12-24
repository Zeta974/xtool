import Crypto
import Dependencies
import Foundation
import XUtils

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

        /// Hashes, so that nothing about the account is stored a second time.
        fileprivate var digests: [String: String] {
            [
                "bundle ID": Data(bundleID.utf8),
                "entitlements": entitlements ?? Data(),
                "account or team": Data(identityID.utf8),
                "device": Data((deviceUDID ?? "").utf8),
                "certificate": Data(certificateSerialNumber.utf8),
            ].mapValues { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
        }
    }

    private struct Entry: Codable {
        var date: Date
        var key: [String: String]
        var newBundleID: String
        var entitlements: Entitlements
        var mobileprovision: Data
    }

    /// Why a saved profile can't be used.
    private enum Miss: Error, CustomStringConvertible {
        case disabled
        case nothingSaved
        case changed([String])
        case expiresSoon(Date)

        var description: String {
            switch self {
            case .disabled: "turned off by XTL_PROVISIONING_CACHE=0"
            case .nothingSaved: "nothing saved in the last day"
            case .changed(let parts): "changed since: \(parts.joined(separator: ", "))"
            case .expiresSoon(let date): "the saved one expires at \(date)"
            }
        }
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
        do {
            return try savedInfo(for: key)
        } catch {
            StepTimer.note("Not reusing the profile of \(key.bundleID): \(error)")
            return nil
        }
    }

    private func savedInfo(for key: Key) throws -> ProvisioningInfo {
        guard isEnabled else { throw Miss.disabled }
        let entries = try Self.lock.withLock { try savedEntries() }
        let digests = key.digests
        guard let entry = entries.first(where: { $0.key == digests }) else {
            guard let other = entries.last(where: { $0.key["bundle ID"] == digests["bundle ID"] })
            else { throw Miss.nothingSaved }
            throw Miss.changed(digests.keys.filter { digests[$0] != other.key[$0] }.sorted())
        }
        let mobileprovision = try Mobileprovision(data: entry.mobileprovision)
        let expirationDate = try mobileprovision.digest().expirationDate
        guard expirationDate > date.now.addingTimeInterval(Self.lifetime) else {
            throw Miss.expiresSoon(expirationDate)
        }
        return ProvisioningInfo(
            newBundleID: entry.newBundleID,
            entitlements: entry.entitlements,
            mobileprovision: mobileprovision
        )
    }

    /// Failing to save only means that the next install takes longer.
    func save(_ info: ProvisioningInfo, for key: Key) {
        guard isEnabled else { return }
        do {
            let entry = Entry(
                date: date.now,
                key: key.digests,
                newBundleID: info.newBundleID,
                entitlements: info.entitlements,
                mobileprovision: try info.mobileprovision.data()
            )
            try Self.lock.withLock {
                // Whatever can't be read is replaced.
                let others = ((try? savedEntries()) ?? []).filter { $0.key != entry.key }
                try storage.setData(PropertyListEncoder().encode(others + [entry]), forKey: Self.storageKey)
            }
        } catch {
            StepTimer.note("Couldn't save the profile of \(key.bundleID): \(error)")
        }
    }

    func removeAll() {
        Self.lock.withLock {
            guard storage[dataForKey: Self.storageKey] != nil else { return }
            storage[dataForKey: Self.storageKey] = nil
        }
    }

    /// Those of the last day, oldest first.
    private func savedEntries() throws -> [Entry] {
        guard let data = try storage.data(forKey: Self.storageKey) else { return [] }
        let now = date.now
        return try PropertyListDecoder().decode([Entry].self, from: data)
            .filter { (0..<Self.lifetime).contains(now.timeIntervalSince($0.date)) }
    }
}
