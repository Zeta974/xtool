import Foundation
import Network
import UIKit

/// Turns mobile data off and on through shortcuts, because iOS gives apps no way to do that.
///
/// The shortcuts are optional: without them, the person does this in Control Center. The person
/// makes them, because iOS only imports shortcuts that were signed on a Mac with an iCloud account.
@MainActor
enum MobileData {
    /// The names of the shortcuts.
    enum Shortcut: String {
        case off = "xtool data off"
        case on = "xtool data on"
    }

    static let shortcutsApp = URL(string: "shortcuts://create-shortcut")

    enum Failure: LocalizedError {
        case shortcut(Shortcut, String?)

        var errorDescription: String? {
            switch self {
            case .shortcut(.off, let reason):
                String(localized: "The shortcut “\(Shortcut.off.rawValue)” didn't run\(Self.suffix(reason))")
            case .shortcut(.on, let reason):
                String(localized: """
                The shortcut “\(Shortcut.on.rawValue)” didn't run\(Self.suffix(reason)) If mobile data is \
                still off, turn it on in Control Center.
                """)
            }
        }

        private static func suffix(_ reason: String?) -> String { reason.map { ": \($0)." } ?? "." }
    }

    private static let readyKey = "mobileData.shortcutsReady"
    private static let isOffKey = "mobileData.turnedOff"
    private static var reply: (id: String, shortcut: Shortcut, continuation: CheckedContinuation<Result<Void, Failure>, Never>)?

    /// Whether to use the shortcuts: both ran when they were checked.
    static var areShortcutsReady: Bool {
        get { UserDefaults.standard.bool(forKey: readyKey) }
        set { UserDefaults.standard.set(newValue, forKey: readyKey) }
    }

    /// Turns mobile data off and back on.
    static func checkShortcuts() async throws {
        areShortcutsReady = false
        UserDefaults.standard.set(true, forKey: isOffKey)
        let off = await run(.off)
        let on = await run(.on)
        // If the second one failed, the error asks the person to turn it on.
        UserDefaults.standard.set(false, forKey: isOffKey)
        try off.get()
        try on.get()
        areShortcutsReady = true
    }

    /// False when the shortcut didn't run; the person has to do it then.
    static func turnOff() async -> Bool {
        // First, so that it's turned back on even if iOS ends the app before it can do that.
        UserDefaults.standard.set(true, forKey: isOffKey)
        if case .success = await run(.off) { return true }
        UserDefaults.standard.set(false, forKey: isOffKey)
        return false
    }

    static func turnOn() async -> Bool {
        guard case .success = await run(.on) else { return false }
        UserDefaults.standard.set(false, forKey: isOffKey)
        return true
    }

    /// Turns mobile data back on if xtool stopped before it did.
    static func restoreIfNeeded() async {
        guard UserDefaults.standard.bool(forKey: isOffKey) else { return }
        if await isOnline() {
            UserDefaults.standard.set(false, forKey: isOffKey)
        } else {
            _ = await turnOn()
        }
    }

    // MARK: - Shortcuts

    /// Shortcuts opens `xtool://mobile-data/…` when the shortcut is done, which also brings xtool back.
    static func handle(_ url: URL) {
        guard url.scheme == "xtool", url.host() == "mobile-data",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let reply, items.first(where: { $0.name == "id" })?.value == reply.id
        else { return }
        if url.lastPathComponent == "success" {
            finish(.success(()))
        } else {
            finish(.failure(.shortcut(reply.shortcut, items.first { $0.name == "errorMessage" }?.value)))
        }
    }

    private static func finish(_ result: Result<Void, Failure>) {
        reply?.continuation.resume(returning: result)
        reply = nil
    }

    private static func run(_ shortcut: Shortcut) async -> Result<Void, Failure> {
        if let reply { finish(.failure(.shortcut(reply.shortcut, nil))) }
        let id = UUID().uuidString
        guard let url = runURL(shortcut, id: id) else { return .failure(.shortcut(shortcut, nil)) }
        return await withCheckedContinuation { continuation in
            reply = (id, shortcut, continuation)
            Task {
                guard await UIApplication.shared.open(url) else { return finish(id) }
                // Without the shortcut, Shortcuts shows an error and doesn't come back by itself.
                // The person does; the answer would arrive about then.
                try? await Task.sleep(for: .seconds(2))
                for _ in 0..<60 where reply?.id == id {
                    if UIApplication.shared.applicationState == .active {
                        try? await Task.sleep(for: .seconds(2))
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(500))
                }
                finish(id)
            }
        }
    }

    private static func finish(_ id: String) {
        if let reply, reply.id == id { finish(.failure(.shortcut(reply.shortcut, nil))) }
    }

    private static func runURL(_ shortcut: Shortcut, id: String) -> URL? {
        var components = URLComponents(string: "shortcuts://x-callback-url/run-shortcut")
        components?.queryItems = [
            URLQueryItem(name: "name", value: shortcut.rawValue),
        ] + ["success", "cancel", "error"].map {
            URLQueryItem(name: "x-\($0)", value: "xtool://mobile-data/\($0)?id=\(id)")
        }
        return components?.url
    }

    // MARK: - The network

    static func isOnline() async -> Bool {
        await firstStatus { _ in true } ?? false
    }

    /// Gives up after a while: whatever needs the internet then says so itself.
    static func waitUntilOnline(seconds: Int) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { _ = await firstStatus { $0 } }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)) }
            await group.next()
            group.cancelAll()
        }
    }

    /// Whether there's an internet connection, the first time `isWanted` likes the answer.
    nonisolated private static func firstStatus(_ isWanted: @Sendable (Bool) -> Bool) async -> Bool? {
        for await path in NWPathMonitor() {
            let isOnline = path.status == .satisfied
            if isWanted(isOnline) { return isOnline }
        }
        return nil
    }
}
