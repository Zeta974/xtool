#if canImport(XKit)
import Foundation
import XKit
import XWiFi

extension AnisetteChoice {
    var source: AnisetteSource {
        switch self {
        case .onDevice: .onDevice
        case .server(let url): .server(url)
        case .publicServers: .publicServers
        }
    }
}

extension AnisetteClient {
    /// XKit's anisette provider in this app; it follows the setting.
    static let provider = SelectableAnisetteProvider(source: AnisetteChoice.saved.source)

    static let xkit = AnisetteClient(
        use: { provider.select($0.source) },
        sharesLogin: { $0.source.sharesLogin(with: $1.source) },
        check: { try await AnisetteSource.checkServer(at: $0) },
        find: { await AnisetteServerDiscovery.find() }
    )
}
#endif
