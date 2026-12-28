import Foundation
import Network
import UIKit

/// Turns mobile data off and on through a shortcut, because iOS gives apps no way to do that.
///
/// The shortcut is optional: without it, the person does this in Control Center. It comes from an iCloud
/// link, because iOS only imports shortcuts that are signed. Its one action switches mobile data to
/// the other state.
@MainActor
enum MobileData {
    enum State { case off, on }

    /// Adds the shortcut to the Shortcuts app
    static let shortcutLink = URL(string: "https://www.icloud.com/shortcuts/5ebfb6e0410c4d6294af662481163553")
    /// What that shortcut is called
    static let defaultName = "Xtool Mobile Data Switch"

    enum Failure: LocalizedError {
        case shortcut(name: String, State, String?)
        case staysOff(name: String)

        var errorDescription: String? {
            switch self {
            case .shortcut(let name, .off, let reason):
                String(localized: "The shortcut “\(name)” didn't run\(Self.suffix(reason))")
            case .shortcut(let name, .on, let reason):
                String(localized: """
                The shortcut “\(name)” didn't run\(Self.suffix(reason)) If mobile data is still off, turn it \
                on in Control Center.
                """)
            case .staysOff(let name):
                String(localized: """
                There's no internet after running “\(name)” twice. Set its action to Toggle, not to Off, and \
                turn mobile data on in Control Center.
                """)
            }
        }

        private static func suffix(_ reason: String?) -> String { reason.map { ": \($0)." } ?? "." }
    }

    private static let nameKey = "mobileData.shortcut"
    private static let readyKey = "mobileData.shortcutReady"
    private static let isOffKey = "mobileData.turnedOff"
    private static var reply: (id: String, state: State, continuation: CheckedContinuation<Result<Void, Failure>, Never>)?

    /// What the person called the shortcut
    static var shortcutName: String {
        get { UserDefaults.standard.string(forKey: nameKey) ?? defaultName }
        set {
            UserDefaults.standard.set(newValue, forKey: nameKey)
            isShortcutReady = false
        }
    }

    /// Whether to use the shortcut: it worked when it was checked.
    static var isShortcutReady: Bool {
        get { UserDefaults.standard.bool(forKey: readyKey) }
        set { UserDefaults.standard.set(newValue, forKey: readyKey) }
    }

    /// Turns mobile data off and back on.
    static func checkShortcut() async throws {
        isShortcutReady = false
        UserDefaults.standard.set(true, forKey: isOffKey)
        let off = await run(for: .off)
        // It didn't run, so there's nothing to turn back on.
        if case .failure = off { UserDefaults.standard.set(false, forKey: isOffKey) }
        try off.get()
        let on = await run(for: .on)
        // If that failed, the error asks the person to turn it on.
        UserDefaults.standard.set(false, forKey: isOffKey)
        try on.get()
        await waitUntilOnline(seconds: 15)
        guard await isOnline() else { throw Failure.staysOff(name: shortcutName) }
        isShortcutReady = true
    }

    /// False when the shortcut didn't run; the person has to do it then.
    static func turnOff() async -> Bool {
        // First, so that it's turned back on even if iOS ends the app before it can do that.
        UserDefaults.standard.set(true, forKey: isOffKey)
        if case .success = await run(for: .off) { return true }
        UserDefaults.standard.set(false, forKey: isOffKey)
        return false
    }

    /// Only after `turnOff`: the shortcut would turn it off otherwise.
    static func turnOn() async -> Bool {
        guard case .success = await run(for: .on) else { return false }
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
            fail(items.first { $0.name == "errorMessage" }?.value)
        }
    }

    private static func finish(_ result: Result<Void, Failure>) {
        reply?.continuation.resume(returning: result)
        reply = nil
    }

    private static func fail(_ reason: String? = nil) {
        if let reply { finish(.failure(.shortcut(name: shortcutName, reply.state, reason))) }
    }

    private static func run(for state: State) async -> Result<Void, Failure> {
        fail()
        let id = UUID().uuidString
        guard let url = runURL(id: id) else { return .failure(.shortcut(name: shortcutName, state, nil)) }
        return await withCheckedContinuation { continuation in
            reply = (id, state, continuation)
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
        if reply?.id == id { fail() }
    }

    private static func runURL(id: String) -> URL? {
        var components = URLComponents(string: "shortcuts://x-callback-url/run-shortcut")
        components?.queryItems = [
            URLQueryItem(name: "name", value: shortcutName),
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
