import Foundation
import Network
import UIKit

/// Turns mobile data off and on through a shortcut, because iOS gives apps no way to do that.
///
/// The shortcut is optional: without it, the person does this in Control Center.
/// `iOS/MobileDataShortcut` makes it.
@MainActor
enum MobileData {
    static let shortcutName = "xtool-mobile-data"
    /// Opens the shortcut in Shortcuts, where the person adds it.
    static let addShortcut: URL? = {
        var components = URLComponents(string: "shortcuts://import-shortcut")
        components?.queryItems = [
            URLQueryItem(name: "url", value: """
            https://github.com/Zeta974/xtool/releases/download/mobile-data-shortcut-1/\(shortcutName).shortcut
            """),
            URLQueryItem(name: "name", value: shortcutName),
        ]
        return components?.url
    }()

    enum Failure: LocalizedError {
        case shortcut(String?)

        var errorDescription: String? {
            switch self {
            case .shortcut(let reason):
                String(localized: """
                The shortcut “\(shortcutName)” didn't run\(reason.map { ": \($0)" } ?? "."). Check it in \
                Settings › Devices › Install without Wi-Fi.
                """)
            }
        }
    }

    private enum Command: String {
        case check, off, on
    }

    /// What the shortcut answers. A new version of it would answer something else.
    private static let answer = "xtool-mobile-data-1"
    private static let readyKey = "mobileData.shortcutReady"
    private static let isOffKey = "mobileData.turnedOff"
    private static var reply: (id: String, continuation: CheckedContinuation<Result<Void, Failure>, Never>)?

    /// Whether to use the shortcut: it answered when it was checked.
    static var isShortcutReady: Bool {
        get { UserDefaults.standard.bool(forKey: readyKey) }
        set { UserDefaults.standard.set(newValue, forKey: readyKey) }
    }

    /// Runs the shortcut without changing anything.
    static func checkShortcut() async throws {
        isShortcutReady = false
        try await run(.check).get()
        isShortcutReady = true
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
        let value = { (name: String) in items.first { $0.name == name }?.value }
        if url.lastPathComponent == "success", value("result")?.contains(answer) == true {
            finish(.success(()))
        } else {
            finish(.failure(.shortcut(value("errorMessage"))))
        }
    }

    private static func finish(_ result: Result<Void, Failure>) {
        reply?.continuation.resume(returning: result)
        reply = nil
    }

    private static func run(_ command: Command) async -> Result<Void, Failure> {
        finish(.failure(.shortcut(nil)))
        let id = UUID().uuidString
        guard let url = runURL(command, id: id) else { return .failure(.shortcut(nil)) }
        return await withCheckedContinuation { continuation in
            reply = (id, continuation)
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
        if reply?.id == id { finish(.failure(.shortcut(nil))) }
    }

    private static func runURL(_ command: Command, id: String) -> URL? {
        var components = URLComponents(string: "shortcuts://x-callback-url/run-shortcut")
        components?.queryItems = [
            URLQueryItem(name: "name", value: shortcutName),
            URLQueryItem(name: "input", value: "text"),
            URLQueryItem(name: "text", value: command.rawValue),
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
