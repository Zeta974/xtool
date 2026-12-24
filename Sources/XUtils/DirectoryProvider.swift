import Foundation
import Dependencies

private struct PersistentDirectoryProvider: DependencyKey, Sendable {
    var directory: URL

    static let liveValue: PersistentDirectoryProvider = {
        #if os(iOS)
        // An app can't write to the root of its container, which is its home directory.
        PersistentDirectoryProvider(directory: .applicationSupportDirectory.appendingPathComponent("xtool"))
        #else
        PersistentDirectoryProvider(
            directory: FileManager.default.xtoolHomeDirectory
                .appendingPathComponent(".config/xtool")
        )
        #endif
    }()
}

extension FileManager {
    /// The user's home directory, preferring `$HOME`.
    ///
    /// On Android, Foundation resolves the home directory from the passwd database, which
    /// gives `/data` for app users (not writable). Termux sets `$HOME` correctly, so prefer it.
    package var xtoolHomeDirectory: URL {
        if let home = ProcessInfo.processInfo.environment["HOME"], home.hasPrefix("/") {
            return URL(fileURLWithPath: home, isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }
}

extension DependencyValues {
    public var persistentDirectory: URL {
        get { self[PersistentDirectoryProvider.self].directory }
        set { self[PersistentDirectoryProvider.self].directory = newValue }
    }
}
