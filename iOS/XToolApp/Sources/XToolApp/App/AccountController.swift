import Dependencies
import Foundation
import Observation

/// The Apple IDs used for signing: sign-in, two-factor code, teams.
@MainActor
@Observable
final class AccountController {
    /// Everyone signed in, in the order they signed in.
    private(set) var accounts: [AppleAccount] = []
    /// Certificates that sign without an Apple ID
    private(set) var certificates: [ProfileCertificate] = []
    /// Of an account or a certificate
    private(set) var selectedID: String?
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

    private nonisolated struct Saved: Codable {
        var accounts: [AppleAccount]
        var certificates: [ProfileCertificate]?
        var selectedID: String?
    }

    private static let key = "apple.accounts"
    /// Where older versions kept their only account
    private static let oldKey = "apple.account"

    init() {
        if let saved: Saved = read(Self.key) {
            accounts = saved.accounts
            certificates = saved.certificates ?? []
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

    /// The imported certificates with their keys, as PEM
    static func savedCertificates() -> [Data] {
        @Dependency(\.keychain) var keychain
        let saved = keychain.read(key).flatMap { try? JSONDecoder().decode(Saved.self, from: Data($0.utf8)) }
        return saved?.certificates?.map(\.certificate) ?? []
    }

    /// Who signs
    var signer: AppSigner? {
        accounts.first { $0.id == selectedID }.map(AppSigner.account)
            ?? certificates.first { $0.id == selectedID }.map(AppSigner.certificate)
    }

    /// The account for everything that needs one, also while a certificate signs
    var account: AppleAccount? { accounts.first { $0.id == selectedID } ?? accounts.first }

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

    /// Someone who can sign for a team, set to that team
    func account(forTeam teamID: String) async -> AppleAccount? {
        func find() -> AppleAccount? {
            for var account in accounts {
                guard let team = teams(of: account).first(where: { $0.id == teamID }) else { continue }
                account.team = team
                return account
            }
            return nil
        }
        if let account = find() { return account }
        for account in accounts where teams[account.id] == nil {
            teams[account.id] = try? await client.teams(account)
        }
        return find()
    }

    /// Adds a certificate with its profiles, and signs with it from now on.
    func addCertificate(_ file: Data, password: String?, profiles: [Data]) throws {
        let certificate = try client.readCertificate(file, password, profiles)
        certificates.append(certificate)
        selectedID = certificate.id
        save()
    }

    func remove(_ certificate: ProfileCertificate) {
        certificates.removeAll { $0.id == certificate.id }
        if selectedID == certificate.id { selectFirst() }
        save()
    }

    private func selectFirst() {
        selectedID = accounts.first?.id ?? certificates.first?.id
    }

    func select(_ id: String) {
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
        if selectedID == account.id { selectFirst() }
        error = nil
        save()
    }

    /// Ends every sign-in: they all belong to the same device.
    func forgetDevice() async {
        signOutAll()
        await client.resetDevice()
    }

    private func signOutAll() {
        if accounts.contains(where: { $0.id == selectedID }) { selectedID = certificates.first?.id }
        accounts = []
        teams = [:]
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
        let saved = Saved(accounts: accounts, certificates: certificates, selectedID: selectedID)
        let data = accounts.isEmpty && certificates.isEmpty ? nil : try? JSONEncoder().encode(saved)
        keychain.write(Self.key, data.map { String(decoding: $0, as: UTF8.self) })
        keychain.write(Self.oldKey, nil)
    }
}
