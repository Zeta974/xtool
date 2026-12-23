import Dependencies
import Foundation
import Security

/// A tiny wrapper over the iOS Keychain for the app's secrets (GitHub tokens).
struct Keychain: Sendable {
    var read: @Sendable (_ key: String) -> String?
    var write: @Sendable (_ key: String, _ value: String?) -> Void
}

extension Keychain: DependencyKey {
    private static let service = "sh.xtool.ios"

    static let liveValue = Keychain(
        read: { key in
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: key,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var result: AnyObject?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data
            else { return nil }
            return String(decoding: data, as: UTF8.self)
        },
        write: { key, value in
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: key,
            ]
            SecItemDelete(query as CFDictionary)
            guard let value else { return }
            var add = query
            add[kSecValueData as String] = Data(value.utf8)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    )

    static let testValue: Keychain = {
        let storage = LockIsolated<[String: String]>([:])
        return Keychain(
            read: { key in storage.value[key] },
            write: { key, value in storage.withValue { $0[key] = value } }
        )
    }()
}

extension DependencyValues {
    var keychain: Keychain {
        get { self[Keychain.self] }
        set { self[Keychain.self] = newValue }
    }
}
