import Dependencies
import Foundation
import Observation

/// The Apple ID used for signing: sign-in, two-factor code, team.
@MainActor
@Observable
final class AccountController {
    private(set) var account: AppleAccount?
    private(set) var teams: [AppleTeam] = []
    private(set) var isSigningIn = false
    /// True while Apple waits for the code it sent to the account's devices.
    private(set) var needsCode = false
    /// Where the sign-in's device token comes from.
    private(set) var anisetteSource = AnisetteChoice.saved
    var error: String?

    @ObservationIgnored @Dependency(\.appleAccounts) private var client
    @ObservationIgnored @Dependency(\.anisette) private var anisette
    @ObservationIgnored @Dependency(\.keychain) private var keychain
    @ObservationIgnored private var codeReply: CheckedContinuation<String?, Never>?
    @ObservationIgnored private var signInTask: Task<Void, Never>?

    private static let key = "apple.account"

    init() {
        if let saved = keychain.read(Self.key) {
            account = try? JSONDecoder().decode(AppleAccount.self, from: Data(saved.utf8))
        }
    }

    var isExpired: Bool { account.map { $0.expiresAt < .now } ?? false }

    func signIn(appleID: String, password: String) {
        guard signInTask == nil else { return }
        error = nil
        isSigningIn = true
        signInTask = Task {
            do {
                var account = try await client.signIn(appleID, password) {
                    await self.askForCode()
                }
                teams = try await client.teams(account)
                // One team: nothing to pick. Several: a paid one can do more.
                account.team = teams.first { !$0.isFree } ?? teams.first
                save(account)
            } catch {
                if !Task.isCancelled { self.error = error.userMessage }
            }
            answer(code: nil)
            isSigningIn = false
            signInTask = nil
        }
    }

    func cancelSignIn() {
        answer(code: nil)
        signInTask?.cancel()
    }

    private func askForCode() async -> String? {
        await withCheckedContinuation { continuation in
            codeReply?.resume(returning: nil)
            codeReply = continuation
            needsCode = true
        }
    }

    /// Hands Apple's code to the sign-in that's waiting for it; nil cancels.
    func answer(code: String?) {
        needsCode = false
        codeReply?.resume(returning: code)
        codeReply = nil
    }

    func loadTeams() async {
        guard let account else { return }
        do {
            teams = try await client.teams(account)
            error = nil
        } catch {
            self.error = error.userMessage
        }
    }

    func select(_ team: AppleTeam) {
        guard var account else { return }
        account.team = team
        save(account)
    }

    func signOut(resetDevice: Bool = false) async {
        save(nil)
        teams = []
        error = nil
        if resetDevice { await client.resetDevice() }
    }

    /// Apple sees another device with some sources; the sign-in ends then.
    func use(_ source: AnisetteChoice) async {
        guard source != anisetteSource else { return }
        let keepsLogin = anisette.sharesLogin(anisetteSource, source)
        anisetteSource = source
        source.save()
        anisette.use(source)
        if !keepsLogin, account != nil { await signOut() }
    }

    private func save(_ account: AppleAccount?) {
        self.account = account
        let data = account.flatMap { try? JSONEncoder().encode($0) }
        keychain.write(Self.key, data.map { String(decoding: $0, as: UTF8.self) })
    }
}
