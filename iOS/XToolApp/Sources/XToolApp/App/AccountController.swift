import Dependencies
import Foundation
import Observation

/// The Apple IDs used for signing: sign-in, two-factor code, teams.
@MainActor
@Observable
final class AccountController {
    /// Everyone signed in, in the order they signed in.
    private(set) var accounts: [AppleAccount] = []
    private(set) var selectedID: AppleAccount.ID?
    /// Each account's teams, once Apple has sent them.
    private var teams: [AppleAccount.ID: [AppleTeam]] = [:]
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

    private struct Saved: Codable {
        var accounts: [AppleAccount]
        var selectedID: AppleAccount.ID?
    }

    private static let key = "apple.accounts"
    /// Where older versions kept their only account
    private static let oldKey = "apple.account"

    init() {
        if let saved: Saved = read(Self.key) {
            accounts = saved.accounts
            selectedID = saved.selectedID
        } else if let account: AppleAccount = read(Self.oldKey) {
            accounts = [account]
            selectedID = account.id
            save()
        }
    }

    private func read<Value: Decodable>(_ key: String) -> Value? {
        keychain.read(key).flatMap { try? JSONDecoder().decode(Value.self, from: Data($0.utf8)) }
    }

    /// The account that signs.
    var account: AppleAccount? { accounts.first { $0.id == selectedID } }

    func teams(of account: AppleAccount) -> [AppleTeam] {
        teams[account.id] ?? [account.team].compactMap { $0 }
    }

    /// Signs in one more account, or an expired one again, and signs with it from now on.
    func signIn(appleID: String, password: String) {
        guard signInTask == nil else { return }
        error = nil
        isSigningIn = true
        signInTask = Task {
            do {
                var account = try await client.signIn(appleID, password) {
                    await self.askForCode()
                }
                let teams = try await client.teams(account)
                let old = accounts.first { $0.id == account.id }?.team
                // One team: nothing to pick. Several: a paid one can do more.
                account.team = teams.first { $0.id == old?.id } ?? teams.first { !$0.isFree } ?? teams.first
                self.teams[account.id] = teams
                if let index = accounts.firstIndex(where: { $0.id == account.id }) {
                    accounts[index] = account
                } else {
                    accounts.append(account)
                }
                selectedID = account.id
                save()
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

    func loadTeams(of account: AppleAccount) async {
        guard teams[account.id] == nil else { return }
        do {
            teams[account.id] = try await client.teams(account)
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.userMessage }
        }
    }

    func select(_ id: AppleAccount.ID) {
        selectedID = id
        save()
    }

    func select(_ team: AppleTeam, for account: AppleAccount) {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        accounts[index].team = team
        save()
    }

    func signOut(_ account: AppleAccount) {
        accounts.removeAll { $0.id == account.id }
        teams[account.id] = nil
        if selectedID == account.id { selectedID = accounts.first?.id }
        error = nil
        save()
    }

    /// Ends every sign-in: they all belong to the same device.
    func forgetDevice() async {
        signOutAll()
        await client.resetDevice()
    }

    private func signOutAll() {
        accounts = []
        teams = [:]
        selectedID = nil
        error = nil
        save()
    }

    /// Apple sees another device with some sources; the sign-ins end then.
    func use(_ source: AnisetteChoice) {
        guard source != anisetteSource else { return }
        let keepsLogin = anisette.sharesLogin(anisetteSource, source)
        anisetteSource = source
        source.save()
        anisette.use(source)
        if !keepsLogin { signOutAll() }
    }

    private func save() {
        let saved = Saved(accounts: accounts, selectedID: selectedID)
        let data = accounts.isEmpty ? nil : try? JSONEncoder().encode(saved)
        keychain.write(Self.key, data.map { String(decoding: $0, as: UTF8.self) })
        keychain.write(Self.oldKey, nil)
    }
}
