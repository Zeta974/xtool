import Dependencies
import Foundation

/// The GitHub sign-in the app holds.
///
/// Two ways in:
/// - **Device flow** (recommended): the user types a short code on github.com. It needs only the
///   public client ID of a GitHub App (or OAuth app) with device flow turned on: no secret ships in
///   the app. A GitHub App with expiring tokens gives 8-hour tokens that renew by themselves with a
///   refresh token (no client secret needed for device-flow tokens).
/// - **Personal access token**: for anyone who prefers a fine-grained token, or for private repos
///   added by link without signing in.
struct StoredToken: Codable, Sendable, Equatable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date?
    var kind: Kind

    enum Kind: String, Codable, Sendable {
        case deviceFlow
        case personalAccessToken
    }
}

struct DeviceCode: Decodable, Sendable, Equatable {
    var deviceCode: String
    var userCode: String
    var verificationURI: URL
    var expiresIn: Int
    var interval: Int

    enum CodingKeys: String, CodingKey {
        case deviceCode = "device_code"
        case userCode = "user_code"
        case verificationURI = "verification_uri"
        case expiresIn = "expires_in"
        case interval
    }
}

struct SignInError: LocalizedError, Sendable {
    var code: String
    var errorDescription: String? {
        switch code {
        case "expired_token", "token_expired": "The code expired. Start again."
        case "access_denied": "Sign-in was cancelled on GitHub."
        case "device_flow_disabled": "Device sign-in is off for this GitHub app. Turn on \"Enable Device Flow\" in its settings."
        case "incorrect_client_credentials": "GitHub doesn't know this client ID. Check it in Settings › GitHub."
        case "no_client_id": "Add your GitHub app's client ID in Settings › GitHub first."
        case "bad_refresh_token": "GitHub sign-in has expired. Sign in again."
        default: "GitHub sign-in failed (\(code))."
        }
    }
}

/// Serializes token refreshes so two requests never spend the same refresh token.
actor TokenStore {
    static let key = "github.token"
    private var refreshing: Task<StoredToken?, any Error>?

    func current() -> StoredToken? {
        @Dependency(\.keychain) var keychain
        guard let json = keychain.read(Self.key) else { return nil }
        return try? JSONDecoder().decode(StoredToken.self, from: Data(json.utf8))
    }

    func save(_ token: StoredToken?) {
        @Dependency(\.keychain) var keychain
        let json = token.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }
        keychain.write(Self.key, json)
    }

    func validToken(clientID: String) async throws -> String? {
        guard let token = current() else { return nil }
        guard let expiresAt = token.expiresAt, let refresh = token.refreshToken,
              expiresAt.timeIntervalSinceNow < 120
        else { return token.accessToken }
        if let refreshing { return try await refreshing.value?.accessToken }
        let task = Task<StoredToken?, any Error> {
            let fresh = try await GitHubAuth.exchange([
                "client_id": clientID,
                "grant_type": "refresh_token",
                "refresh_token": refresh,
            ])
            save(fresh)
            return fresh
        }
        refreshing = task
        defer { refreshing = nil }
        do {
            return try await task.value?.accessToken
        } catch let error as SignInError where error.code == "bad_refresh_token" {
            save(nil)
            throw error
        }
    }
}

struct GitHubAuth: Sendable {
    let store = TokenStore()

    private static let clientIDKey = "github.clientID"

    /// The client ID typed in Settings. It isn't secret, but the sign-in can't renew without it, so
    /// it's kept next to the token: in the Keychain, which outlives the app when it's reinstalled.
    var savedClientID: String {
        get {
            @Dependency(\.keychain) var keychain
            if let saved = keychain.read(Self.clientIDKey) { return saved }
            // Earlier versions kept it in the app's preferences.
            guard let old = UserDefaults.standard.string(forKey: Self.clientIDKey), !old.isEmpty else { return "" }
            keychain.write(Self.clientIDKey, old)
            UserDefaults.standard.removeObject(forKey: Self.clientIDKey)
            return old
        }
        nonmutating set {
            @Dependency(\.keychain) var keychain
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            keychain.write(Self.clientIDKey, trimmed.isEmpty ? nil : trimmed)
            UserDefaults.standard.removeObject(forKey: Self.clientIDKey)
        }
    }

    /// The client ID saved in Settings, else the one in Info.plist (`XToolGitHubClientID`).
    var clientID: String {
        let saved = savedClientID
        if !saved.isEmpty { return saved }
        return Bundle.main.object(forInfoDictionaryKey: "XToolGitHubClientID") as? String ?? ""
    }

    func validToken() async throws -> String? {
        try await store.validToken(clientID: clientID)
    }

    func current() async -> StoredToken? {
        await store.current()
    }

    func signOut() async {
        await store.save(nil)
    }

    func usePersonalAccessToken(_ token: String) async {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        await store.save(StoredToken(accessToken: trimmed, kind: .personalAccessToken))
    }

    /// Step 1 of the device flow: get a code for the user to type on github.com.
    func startDeviceFlow() async throws -> DeviceCode {
        guard !clientID.isEmpty else { throw SignInError(code: "no_client_id") }
        var request = URLRequest(url: URL(string: "https://github.com/login/device/code")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.form(["client_id": clientID])
        let (data, _) = try await URLSession.shared.data(for: request)
        if let error = try? JSONDecoder().decode(ErrorAnswer.self, from: data) {
            throw SignInError(code: error.error)
        }
        return try JSONDecoder().decode(DeviceCode.self, from: data)
    }

    /// Step 2: wait until the user has typed the code, then keep the token.
    func finishDeviceFlow(_ code: DeviceCode) async throws {
        var interval = max(code.interval, 5)
        let deadline = Date().addingTimeInterval(TimeInterval(code.expiresIn))
        while Date() < deadline {
            try await Task.sleep(for: .seconds(interval))
            do {
                let token = try await Self.exchange([
                    "client_id": clientID,
                    "device_code": code.deviceCode,
                    "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
                ])
                await store.save(token)
                return
            } catch let error as SignInError where error.code == "authorization_pending" {
                continue
            } catch let error as SignInError where error.code == "slow_down" {
                interval += 5
            }
        }
        throw SignInError(code: "expired_token")
    }

    private struct ErrorAnswer: Decodable { var error: String }

    private struct TokenAnswer: Decodable {
        var accessToken: String
        var refreshToken: String?
        var expiresIn: Int?
        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
            case expiresIn = "expires_in"
        }
    }

    static func exchange(_ fields: [String: String]) async throws -> StoredToken {
        var request = URLRequest(url: URL(string: "https://github.com/login/oauth/access_token")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form(fields)
        let (data, _) = try await URLSession.shared.data(for: request)
        if let answer = try? JSONDecoder().decode(TokenAnswer.self, from: data) {
            return StoredToken(
                accessToken: answer.accessToken,
                refreshToken: answer.refreshToken,
                expiresAt: answer.expiresIn.map { Date().addingTimeInterval(TimeInterval($0)) },
                kind: .deviceFlow
            )
        }
        let error = (try? JSONDecoder().decode(ErrorAnswer.self, from: data))?.error ?? "unknown"
        throw SignInError(code: error)
    }

    private static func form(_ fields: [String: String]) -> Data {
        var components = URLComponents()
        components.queryItems = fields.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return Data((components.percentEncodedQuery ?? "").utf8)
    }
}

extension GitHubAuth: DependencyKey {
    static let liveValue = GitHubAuth()
}

extension DependencyValues {
    var gitHubAuth: GitHubAuth {
        get { self[GitHubAuth.self] }
        set { self[GitHubAuth.self] = newValue }
    }
}
