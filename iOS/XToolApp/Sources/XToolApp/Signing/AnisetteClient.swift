import Dependencies
import Foundation

/// Where the device token ("anisette") of the Apple sign-in comes from.
enum AnisetteChoice: Codable, Hashable, Sendable {
    case onDevice
    case server(URL)
    case publicServers

    private static let key = "anisette.source"

    static var saved: AnisetteChoice {
        UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(AnisetteChoice.self, from: $0) } ?? .onDevice
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    var title: String {
        switch self {
        case .onDevice: String(localized: "This iPhone")
        case .server(let url): url.host() ?? url.absoluteString
        case .publicServers: String(localized: "Public servers")
        }
    }

    /// The address as people type it: `192.168.0.12`, `192.168.0.12:6969` or a full URL.
    /// Without a scheme it's an `xtool-adi serve`: plain HTTP on port 6969.
    static func serverURL(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let hasScheme = text.contains("://")
        guard var components = URLComponents(string: hasScheme ? text : "http://\(text)"),
              ["http", "https"].contains(components.scheme?.lowercased()),
              components.host?.isEmpty == false
        else { return nil }
        if !hasScheme, components.port == nil { components.port = 6969 }
        return components.url
    }
}

struct AnisetteClient: Sendable {
    /// Uses `source` from now on.
    var use: @Sendable (AnisetteChoice) -> Void
    /// Whether Apple sees the same device with both.
    var sharesLogin: @Sendable (AnisetteChoice, AnisetteChoice) -> Bool
    /// Throws unless an anisette server answers there.
    var check: @Sendable (URL) async throws -> Void
    /// The `xtool-adi serve`s on this Wi-Fi.
    var find: @Sendable () async -> [URL]
}

extension AnisetteClient: DependencyKey {
    static let liveValue: AnisetteClient = {
        #if canImport(XKit)
        .xkit
        #else
        AnisetteClient(
            use: { _ in },
            sharesLogin: { _, _ in true },
            check: { _ in throw SigningUnavailable() },
            find: { [] }
        )
        #endif
    }()
}

extension DependencyValues {
    var anisette: AnisetteClient {
        get { self[AnisetteClient.self] }
        set { self[AnisetteClient.self] = newValue }
    }
}
