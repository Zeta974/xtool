import Dependencies
import Foundation

/// What the paired devices are called, for when they can't be asked. Kept in the Keychain, which
/// outlives the app when it's reinstalled.
struct DeviceNames {
    private static let key = "devices.names"

    @Dependency(\.keychain) private var keychain
    private var names: [String: String]

    init() {
        @Dependency(\.keychain) var keychain
        if let saved = keychain.read(Self.key) {
            names = (try? JSONDecoder().decode([String: String].self, from: Data(saved.utf8))) ?? [:]
        } else {
            // Where they were before
            names = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: String] ?? [:]
            save()
        }
    }

    subscript(udid: String) -> String? {
        get { names[udid] }
        set {
            guard names[udid] != newValue else { return }
            names[udid] = newValue
            save()
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(names) else { return }
        keychain.write(Self.key, String(decoding: data, as: UTF8.self))
    }
}
